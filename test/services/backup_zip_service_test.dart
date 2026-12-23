import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gastoscan_ai/data/repositories/gasto_repository.dart';
import 'package:gastoscan_ai/domain/backup/backup_format.dart';
import 'package:gastoscan_ai/domain/backup/backup_restore_plan.dart';
import 'package:gastoscan_ai/services/backup_zip_service.dart';
import 'package:gastoscan_ai/services/connectivity_service.dart';
import 'package:gastoscan_ai/services/receipt_photo_registry.dart';
import 'package:gastoscan_ai/services/sync_coordinator.dart';
import 'package:gastoscan_ai/services/sync_service.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/test_database_harness.dart';

class _ThrowingImportRepository extends GastoRepository {
  _ThrowingImportRepository({required super.dbHelper});

  @override
  Future<BackupRestoreResult> importarRespaldo(
    BackupDocument document, {
    bool reviveDeletedLocal = false,
    Map<String, String> restoredPhotoPathsByUuid = const {},
    bool Function(String path)? photoExists,
  }) async {
    throw Exception('Simulated SQLite transaction failure');
  }
}

class _NoopSyncService extends Fake implements SyncService {
  @override
  User? get currentUser => null;
}

class _FakeConnectivity extends Fake implements ConnectivityService {
  @override
  Future<bool> isConnected() async => true;
}

Future<File> _buildCustomZip(
  Directory dir,
  String name,
  List<ArchiveFile> files,
) async {
  final archive = Archive();
  for (final f in files) {
    archive.addFile(f);
  }
  final encoded = ZipEncoder().encode(archive);
  final out = File(p.join(dir.path, name));
  await out.writeAsBytes(encoded, flush: true);
  return out;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('BackupZipService (ZIP, fotos SHA-256 y rollback)', () {
    test('ida y vuelta completa en .zip con foto válida, foto faltante y registro en ReceiptPhotoRegistry', () async {
      final tempRoot = await Directory.systemTemp.createTemp('rm_backup_zip_rt_');
      try {
        final srcDocs = await Directory(p.join(tempRoot.path, 'src_docs')).create();
        final dstDocs = await Directory(p.join(tempRoot.path, 'dst_docs')).create();
        final tmpDir = await Directory(p.join(tempRoot.path, 'tmp')).create();

        final originalPhotoBytes = List<int>.generate(256, (i) => (i * 7) & 0xff);
        final originalPhotoHash = sha256.convert(originalPhotoBytes).toString();
        final srcPhoto = File(p.join(srcDocs.path, 'recibo_1734800000000.jpg'));
        await srcPhoto.writeAsBytes(originalPhotoBytes, flush: true);

        late File exportedZip;

        // 1. Exportar desde BD origen
        await withIsolatedSqlite((srcHarness) async {
          await srcHarness.insertGastoFixture(
            uuid: 'u-zip-photo-1',
            comercio: 'Farmatodo',
            rutaFotoLocal: srcPhoto.path,
            synced: 1,
          );
          await srcHarness.insertGastoFixture(
            uuid: 'u-zip-missing-photo',
            comercio: 'Panadería',
            rutaFotoLocal: p.join(srcDocs.path, 'recibo_9999999999999.jpg'),
            synced: 1,
          );

          final coordinator = SyncCoordinator(
            syncService: _NoopSyncService(),
            repository: GastoRepository(dbHelper: srcHarness.dbHelper),
            connectivityService: _FakeConnectivity(),
          );
          final service = BackupZipService(
            repository: GastoRepository(dbHelper: srcHarness.dbHelper),
            syncCoordinator: coordinator,
            appDocsDirProvider: () async => srcDocs,
            tempDirProvider: () async => tmpDir,
            appVersionProvider: () async => '1.6.0+776',
            nowProvider: () => DateTime(2026, 12, 21, 23, 55),
            useIsolate: false,
          );

          final exportRes = await service.exportBackupToZip(
            includePhotos: true,
            includeOcrText: true,
          );
          exportedZip = exportRes.zipFile;
          expect(await exportedZip.exists(), isTrue);
          expect(exportRes.photosExported, equals(1));
          expect(exportRes.photosMissing, equals(1));
          expect(exportRes.warnings, isNotEmpty);
          expect(exportRes.manifest.conteos['gastos'], equals(2));
          expect(exportRes.manifest.conteos['fotos'], equals(1));
        });

        // 2. Inspeccionar y restaurar en BD destino limpia
        await withIsolatedSqlite((dstHarness) async {
          final repo = GastoRepository(dbHelper: dstHarness.dbHelper);
          final coordinator = SyncCoordinator(
            syncService: _NoopSyncService(),
            repository: repo,
            connectivityService: _FakeConnectivity(),
          );
          final service = BackupZipService(
            repository: repo,
            syncCoordinator: coordinator,
            appDocsDirProvider: () async => dstDocs,
            tempDirProvider: () async => tmpDir,
            useIsolate: false,
          );

          final inspection = await service.inspectBackupZip(exportedZip.path);
          expect(inspection.plan.gastosToInsert, hasLength(2));
          expect(inspection.plan.totalPhotosToExtract, equals(1));

          final restoreRes = await service.restoreBackupFromZip(exportedZip.path);
          expect(restoreRes.gastosInserted, equals(2));
          expect(restoreRes.photosAttached, equals(1));

          final expectedPhotoPath = p.join(dstDocs.path, 'recibo_r_u-zip-photo-1.jpg');
          final restoredFile = File(expectedPhotoPath);
          expect(await restoredFile.exists(), isTrue);
          final restoredHash = (await sha256.bind(restoredFile.openRead()).first).toString();
          expect(restoredHash, equals(originalPhotoHash));

          // Nombre restaurado NO coincide con regex de huérfanos ^recibo_(\d+)\.ext$
          expect(
            RegExp(r'^recibo_(\d+)\.[a-zA-Z0-9]+$').hasMatch(p.basename(expectedPhotoPath)),
            isFalse,
          );

          // Registrado en ReceiptPhotoRegistry
          final registryMap = await ReceiptPhotoRegistry.loadMap();
          expect(registryMap['u-zip-photo-1'], equals(expectedPhotoPath));

          // Segunda restauración idempotente
          final secondRestore = await service.restoreBackupFromZip(exportedZip.path);
          expect(secondRestore.gastosInserted, equals(0));
          expect(secondRestore.photosAttached, equals(0));
        });
      } finally {
        if (await tempRoot.exists()) {
          await tempRoot.delete(recursive: true);
        }
      }
    });

    test('rechaza ZIPs hostiles (zip-slip, entrada ajena, duplicado, foto no referenciada, checksum alterado)', () async {
      final tempRoot = await Directory.systemTemp.createTemp('rm_backup_hostile_');
      try {
        await withIsolatedSqlite((harness) async {
          final repo = GastoRepository(dbHelper: harness.dbHelper);
          final coordinator = SyncCoordinator(
            syncService: _NoopSyncService(),
            repository: repo,
            connectivityService: _FakeConnectivity(),
          );
          final service = BackupZipService(
            repository: repo,
            syncCoordinator: coordinator,
            appDocsDirProvider: () async => tempRoot,
            tempDirProvider: () async => tempRoot,
            useIsolate: false,
          );

          final validDatosBytes = utf8.encode(jsonEncode({
            'esquema_sqlite': 20,
            'gastos': const [],
            'categorias': const [],
            'presupuestos_mensuales': const [],
            'shopping_items': const [],
            'habito_dias': const [],
            'habito_meta': const [],
          }));
          final validDatosHash = sha256.convert(validDatosBytes).toString();
          final validManifestBytes = utf8.encode(jsonEncode({
            'formato': kBackupFormatId,
            'version_formato': 1,
            'esquema_sqlite': 20,
            'app_version': '1.6.0',
            'exportado_en': '2026-12-21T00:00:00Z',
            'conteos': {'gastos': 0, 'items': 0, 'fotos': 0},
            'datos_sha256': validDatosHash,
          }));

          // 1. Zip-slip
          final zipSlip = await _buildCustomZip(tempRoot, 'slip.zip', [
            ArchiveFile('manifest.json', validManifestBytes.length, validManifestBytes),
            ArchiveFile('datos.json', validDatosBytes.length, validDatosBytes),
            ArchiveFile('../evil.txt', 4, utf8.encode('evil')),
          ]);
          await expectLater(
            service.inspectBackupZip(zipSlip.path),
            throwsA(isA<BackupFormatException>().having((e) => e.code, 'code', equals('zip_slip_detected'))),
          );

          // 2. Entrada ajena
          final unexpected = await _buildCustomZip(tempRoot, 'extra.zip', [
            ArchiveFile('manifest.json', validManifestBytes.length, validManifestBytes),
            ArchiveFile('datos.json', validDatosBytes.length, validDatosBytes),
            ArchiveFile('notas.txt', 2, utf8.encode('hi')),
          ]);
          await expectLater(
            service.inspectBackupZip(unexpected.path),
            throwsA(isA<BackupFormatException>().having((e) => e.code, 'code', equals('unexpected_zip_entry'))),
          );

          // 3. Foto no referenciada
          final unrefPhoto = await _buildCustomZip(tempRoot, 'unref.zip', [
            ArchiveFile('manifest.json', validManifestBytes.length, validManifestBytes),
            ArchiveFile('datos.json', validDatosBytes.length, validDatosBytes),
            ArchiveFile('fotos/u-fantasma.jpg', 3, [1, 2, 3]),
          ]);
          await expectLater(
            service.inspectBackupZip(unrefPhoto.path),
            throwsA(isA<BackupFormatException>().having((e) => e.code, 'code', equals('unreferenced_photo_entry'))),
          );

          // 4. Entrada duplicada
          final dupEntry = await _buildCustomZip(tempRoot, 'dup.zip', [
            ArchiveFile('manifest.json', validManifestBytes.length, validManifestBytes),
            ArchiveFile('datos.json', validDatosBytes.length, validDatosBytes),
            ArchiveFile('DATOS.json', validDatosBytes.length, validDatosBytes),
          ]);
          await expectLater(
            service.inspectBackupZip(dupEntry.path),
            throwsA(isA<BackupFormatException>().having((e) => e.code, 'code', equals('duplicate_zip_entry'))),
          );

          // 5. SHA-256 de datos.json alterado
          final tamperedDatos = utf8.encode('{"esquema_sqlite":20,"gastos":[]}');
          final badChecksum = await _buildCustomZip(tempRoot, 'bad_hash.zip', [
            ArchiveFile('manifest.json', validManifestBytes.length, validManifestBytes),
            ArchiveFile('datos.json', tamperedDatos.length, tamperedDatos),
          ]);
          await expectLater(
            service.inspectBackupZip(badChecksum.path),
            throwsA(isA<BackupFormatException>().having((e) => e.code, 'code', equals('datos_checksum_mismatch'))),
          );

          // 6. SHA-256 de foto alterado dentro del ZIP
          final realPhoto = [1, 2, 3, 4];
          final tamperedPhoto = [9, 9, 9, 9];
          final photoDatosBytes = utf8.encode(jsonEncode({
            'esquema_sqlite': 20,
            'gastos': [
              {
                'uuid': 'u-bad-photo',
                'fecha': '2026-12-20',
                'comercio': 'Test',
                'moneda': 'USD',
                'total_original': 100,
                'total_usd': 100,
                'tasa_cambio': 45.0,
                'categoria': 'Otros',
                'creado_en': '2026-12-20T10:00:00Z',
                'foto': 'fotos/u-bad-photo.jpg',
                'foto_sha256': sha256.convert(realPhoto).toString(),
                'items': const [],
              },
            ],
            'categorias': const [],
            'presupuestos_mensuales': const [],
            'shopping_items': const [],
            'habito_dias': const [],
            'habito_meta': const [],
          }));
          final photoManifestBytes = utf8.encode(jsonEncode({
            'formato': kBackupFormatId,
            'version_formato': 1,
            'esquema_sqlite': 20,
            'app_version': '1.6.0',
            'exportado_en': '2026-12-21T00:00:00Z',
            'conteos': {'gastos': 1, 'items': 0, 'fotos': 1},
            'datos_sha256': sha256.convert(photoDatosBytes).toString(),
          }));
          final badPhotoZip = await _buildCustomZip(tempRoot, 'bad_photo.zip', [
            ArchiveFile('manifest.json', photoManifestBytes.length, photoManifestBytes),
            ArchiveFile('datos.json', photoDatosBytes.length, photoDatosBytes),
            ArchiveFile('fotos/u-bad-photo.jpg', tamperedPhoto.length, tamperedPhoto),
          ]);
          await expectLater(
            service.restoreBackupFromZip(badPhotoZip.path),
            throwsA(isA<BackupFormatException>().having((e) => e.code, 'code', equals('photo_checksum_mismatch'))),
          );
          expect(await File(p.join(tempRoot.path, 'recibo_r_u-bad-photo.jpg')).exists(), isFalse);
        });
      } finally {
        if (await tempRoot.exists()) {
          await tempRoot.delete(recursive: true);
        }
      }
    });

    test('rollback borra fotos recién extraídas si falla la transacción SQLite y limpia huérfanas', () async {
      final tempRoot = await Directory.systemTemp.createTemp('rm_backup_rollback_');
      try {
        final dstDocs = await Directory(p.join(tempRoot.path, 'dst_docs')).create();
        final photoBytes = [10, 20, 30, 40, 50];
        final photoHash = sha256.convert(photoBytes).toString();
        final datosBytes = utf8.encode(jsonEncode({
          'esquema_sqlite': 20,
          'gastos': [
            {
              'uuid': 'u-rb-1',
              'fecha': '2026-12-20',
              'comercio': 'Test',
              'moneda': 'USD',
              'total_original': 100,
              'total_usd': 100,
              'tasa_cambio': 45.0,
              'categoria': 'Otros',
              'creado_en': '2026-12-20T10:00:00Z',
              'foto': 'fotos/u-rb-1.jpg',
              'foto_sha256': photoHash,
              'items': const [],
            },
          ],
          'categorias': const [],
          'presupuestos_mensuales': const [],
          'shopping_items': const [],
          'habito_dias': const [],
          'habito_meta': const [],
        }));
        final manifestBytes = utf8.encode(jsonEncode({
          'formato': kBackupFormatId,
          'version_formato': 1,
          'esquema_sqlite': 20,
          'app_version': '1.6.0',
          'exportado_en': '2026-12-21T00:00:00Z',
          'conteos': {'gastos': 1, 'items': 0, 'fotos': 1},
          'datos_sha256': sha256.convert(datosBytes).toString(),
        }));
        final zipFile = await _buildCustomZip(tempRoot, 'rb.zip', [
          ArchiveFile('manifest.json', manifestBytes.length, manifestBytes),
          ArchiveFile('datos.json', datosBytes.length, datosBytes),
          ArchiveFile('fotos/u-rb-1.jpg', photoBytes.length, photoBytes),
        ]);

        await withIsolatedSqlite((harness) async {
          final throwingRepo = _ThrowingImportRepository(dbHelper: harness.dbHelper);
          final coordinator = SyncCoordinator(
            syncService: _NoopSyncService(),
            repository: throwingRepo,
            connectivityService: _FakeConnectivity(),
          );
          final service = BackupZipService(
            repository: throwingRepo,
            syncCoordinator: coordinator,
            appDocsDirProvider: () async => dstDocs,
            tempDirProvider: () async => tempRoot,
            useIsolate: false,
          );

          await expectLater(
            service.restoreBackupFromZip(zipFile.path),
            throwsException,
          );

          // La foto recién extraída debe haberse borrado en el rollback
          final extractedPhoto = File(p.join(dstDocs.path, 'recibo_r_u-rb-1.jpg'));
          expect(await extractedPhoto.exists(), isFalse);

          // Prueba de limpieza de huérfanas recibo_r_*
          final orphanFile = File(p.join(dstDocs.path, 'recibo_r_huerfana.jpg'));
          await orphanFile.writeAsBytes([1, 2, 3]);
          final cleaned = await service.cleanOrphanRestoredPhotos();
          expect(cleaned, equals(1));
          expect(await orphanFile.exists(), isFalse);
        });
      } finally {
        if (await tempRoot.exists()) {
          await tempRoot.delete(recursive: true);
        }
      }
    });

    test('SyncCoordinator.runWithSyncPaused suprime sincronizaciones durante la operación y libera en finally', () async {
      await withIsolatedSqlite((harness) async {
        final coordinator = SyncCoordinator(
          syncService: _NoopSyncService(),
          repository: GastoRepository(dbHelper: harness.dbHelper),
          connectivityService: _FakeConnectivity(),
        );

        expect(coordinator.isExternalOperationInProgress, isFalse);

        await coordinator.runWithSyncPaused(() async {
          expect(coordinator.isExternalOperationInProgress, isTrue);
          coordinator.requestDebounced(SyncTrigger.escritura);
          expect(coordinator.state.status, equals(SyncStatus.inactiva));
          await coordinator.request(SyncTrigger.manual, forzar: true);
          expect(coordinator.isSyncing, isFalse);
        });

        expect(coordinator.isExternalOperationInProgress, isFalse);
      });
    });

    test('exportar, inspeccionar y restaurar funcionan en Isolate real (useIsolate: true sin capturar this)', () async {
      final tempRoot = await Directory.systemTemp.createTemp('rm_backup_iso_');
      try {
        final srcDocs = await Directory(p.join(tempRoot.path, 'src_docs')).create();
        final dstDocs = await Directory(p.join(tempRoot.path, 'dst_docs')).create();
        final tmpDir = await Directory(p.join(tempRoot.path, 'tmp')).create();

        final photoFile = File(p.join(srcDocs.path, 'recibo_1734800000123.jpg'));
        await photoFile.writeAsBytes(const [1, 2, 3, 4, 5, 6, 7, 8], flush: true);

        late File exportedZip;

        await withIsolatedSqlite((srcHarness) async {
          await srcHarness.insertGastoFixture(
            uuid: 'u-iso-real-1',
            comercio: 'Automercado Isolate',
            rutaFotoLocal: photoFile.path,
          );
          final repo = GastoRepository(dbHelper: srcHarness.dbHelper);
          final coordinator = SyncCoordinator(
            syncService: _NoopSyncService(),
            repository: repo,
            connectivityService: _FakeConnectivity(),
          );
          final service = BackupZipService(
            repository: repo,
            syncCoordinator: coordinator,
            appDocsDirProvider: () async => srcDocs,
            tempDirProvider: () async => tmpDir,
            useIsolate: true,
          );

          final exportRes = await service.exportBackupToZip();
          exportedZip = exportRes.zipFile;
          expect(await exportedZip.exists(), isTrue);
          expect(exportRes.photosExported, equals(1));
        });

        await withIsolatedSqlite((dstHarness) async {
          final repo = GastoRepository(dbHelper: dstHarness.dbHelper);
          final coordinator = SyncCoordinator(
            syncService: _NoopSyncService(),
            repository: repo,
            connectivityService: _FakeConnectivity(),
          );
          final service = BackupZipService(
            repository: repo,
            syncCoordinator: coordinator,
            appDocsDirProvider: () async => dstDocs,
            tempDirProvider: () async => tmpDir,
            useIsolate: true,
          );

          final inspection = await service.inspectBackupZip(exportedZip.path);
          expect(inspection.plan.gastosToInsert, hasLength(1));

          final restoreRes = await service.restoreBackupFromZip(exportedZip.path);
          expect(restoreRes.gastosInserted, equals(1));
          expect(restoreRes.photosAttached, equals(1));
        });
      } finally {
        if (await tempRoot.exists()) {
          await tempRoot.delete(recursive: true);
        }
      }
    });
  });
}
