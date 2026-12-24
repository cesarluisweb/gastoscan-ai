import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gastoscan_ai/domain/backup/backup_format.dart';
import 'package:gastoscan_ai/domain/backup/backup_restore_plan.dart';
import 'package:gastoscan_ai/services/backup_zip_service.dart';
import 'package:gastoscan_ai/ui/screens/backup_restore_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeBackupZipService extends Fake implements BackupZipService {
  final File exportedFile;
  bool lastExportIncludePhotos = true;
  bool lastExportIncludeOcr = true;
  bool lastRestoreReviveDeleted = false;

  _FakeBackupZipService({required this.exportedFile});

  static const BackupGasto _sampleGasto1 = BackupGasto(
    uuid: 'u-ui-1',
    fecha: '2026-12-20',
    comercio: 'Farmatodo',
    moneda: 'USD',
    totalOriginal: 1500,
    totalUsd: 1500,
    tasaCambio: 45.0,
    categoria: 'Salud',
    creadoEn: '2026-12-20T10:00:00Z',
  );

  static const BackupGasto _sampleGasto2 = BackupGasto(
    uuid: 'u-ui-2',
    fecha: '2026-12-21',
    comercio: 'Excelsior',
    moneda: 'USD',
    totalOriginal: 2500,
    totalUsd: 2500,
    tasaCambio: 45.0,
    categoria: 'Alimentación',
    creadoEn: '2026-12-21T10:00:00Z',
  );

  static const BackupGasto _deletedGasto = BackupGasto(
    uuid: 'u-ui-del',
    fecha: '2026-12-19',
    comercio: 'Panadería',
    moneda: 'USD',
    totalOriginal: 400,
    totalUsd: 400,
    tasaCambio: 45.0,
    categoria: 'Alimentación',
    creadoEn: '2026-12-19T10:00:00Z',
  );

  static const BackupDocument _doc = BackupDocument(
    esquemaSqlite: 20,
    gastos: [_sampleGasto1, _sampleGasto2, _deletedGasto],
    categorias: [],
    presupuestos: [],
    shoppingItems: [],
    habitoDias: [],
    habitoMeta: [],
  );

  static final BackupManifest _manifest = BackupManifest(
    formato: kBackupFormatId,
    versionFormato: 1,
    esquemaSqlite: 20,
    appVersion: '1.7.0+5',
    exportadoEn: '2026-12-21T23:55:00Z',
    conteos: const {'gastos': 3, 'items': 0, 'fotos': 0},
    datosSha256: 'a' * 64,
  );

  @override
  Future<BackupDocument> readLocalSnapshotForSummary() async => _doc;

  @override
  Future<BackupExportResult> exportBackupToZip({
    bool includePhotos = true,
    bool includeOcrText = true,
    String? outputPathOverride,
  }) async {
    lastExportIncludePhotos = includePhotos;
    lastExportIncludeOcr = includeOcrText;
    return BackupExportResult(
      zipFile: exportedFile,
      manifest: _manifest,
      photosExported: 0,
      photosMissing: 0,
      warnings: const [],
    );
  }

  @override
  Future<BackupInspectionResult> inspectBackupZip(
    String zipPath, {
    bool reviveDeletedLocal = false,
  }) async {
    final plan = BackupRestorePlan(
      gastosToInsert: const [_sampleGasto1, _sampleGasto2],
      gastosAlreadyActive: const [],
      gastosDeletedLocal: const [_deletedGasto],
      gastosToRevive: reviveDeletedLocal ? const [_deletedGasto] : const [],
      photoBackfillsForActiveGastos: const [],
      presupuestosToInsert: const [],
      presupuestosSkippedExistingMonth: const [],
      categoriasToInsert: const [],
      shoppingItemsToInsert: const [],
      habitoDiasToInsert: const [],
      habitoMetaToInsert: const [],
      remappedCategoriesCount: 0,
      warnings: const [],
    );
    return BackupInspectionResult(
      zipPath: zipPath,
      manifest: _manifest,
      document: _doc,
      plan: plan,
    );
  }

  @override
  Future<BackupRestoreResult> restoreBackupFromZip(
    String zipPath, {
    bool reviveDeletedLocal = false,
  }) async {
    lastRestoreReviveDeleted = reviveDeletedLocal;
    return BackupRestoreResult(
      gastosInserted: 2,
      gastosRevived: reviveDeletedLocal ? 1 : 0,
      gastosSkippedActive: 0,
      gastosSkippedDeleted: reviveDeletedLocal ? 0 : 1,
      photosAttached: 0,
      presupuestosInserted: 0,
      presupuestosSkipped: 0,
      categoriasInserted: 0,
      shoppingItemsInserted: 0,
      habitoDiasInserted: 0,
      habitoMetaInserted: 0,
      registeredPhotoPathsByUuid: const {},
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('BackupRestoreScreen Widget Tests', () {
    testWidgets('renderiza en 360 dp sin overflow, exporta .zip y muestra aviso de archivo sin cifrar', (tester) async {
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final fakeZip = File('RindeMas_respaldo_test.zip');
      final fakeService = _FakeBackupZipService(exportedFile: fakeZip);
      File? savedFile;
      File? sharedFile;

      await tester.pumpWidget(
        MaterialApp(
          home: BackupRestoreScreen(
            backupService: fakeService,
            isGoogleUserOverride: false,
            saveZipToDevice: (file) async {
              savedFile = file;
              return true;
            },
            shareZipFile: (file) async {
              sharedFile = file;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Crear respaldo completo'), findsOneWidget);
      expect(find.textContaining('3 gastos'), findsOneWidget);
      expect(find.textContaining('.zip no va cifrado'), findsOneWidget);
      expect(find.textContaining('Modo sin cuenta'), findsOneWidget);

      await tester.tap(find.byKey(const Key('backup_switch_ocr')));
      await tester.pumpAndSettle();

      // Guardar en el teléfono (.zip)
      await tester.tap(find.byKey(const Key('backup_save_device_btn')));
      await tester.pumpAndSettle();
      expect(savedFile, equals(fakeZip));

      // Compartir (.zip)
      await tester.tap(find.byKey(const Key('backup_export_btn')));
      await tester.pumpAndSettle();

      expect(sharedFile, equals(fakeZip));
      expect(fakeService.lastExportIncludeOcr, isFalse);
      expect(fakeService.lastExportIncludePhotos, isTrue);
    });

    testWidgets('flujo completo de vista previa, revivir borrados, restauración y CTA Sincronizar ahora', (tester) async {
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final fakeService = _FakeBackupZipService(
        exportedFile: File('RindeMas_respaldo_test.zip'),
      );
      bool providersReloaded = false;
      bool syncTriggered = false;

      await tester.pumpWidget(
        MaterialApp(
          home: BackupRestoreScreen(
            backupService: fakeService,
            isGoogleUserOverride: true,
            pickZipPath: () async => '/tmp/RindeMas_respaldo_2026-12-21.zip',
            onRestoreCompleted: () async {
              providersReloaded = true;
            },
            onSyncNow: () async {
              syncTriggered = true;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const Key('backup_pick_zip_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('backup_pick_zip_btn')));
      await tester.pumpAndSettle();

      expect(find.text('Vista previa del respaldo'), findsOneWidget);
      expect(find.text('2'), findsOneWidget);
      expect(find.text('Revivir 1 gastos borrados'), findsOneWidget);

      // Activar interruptor de revivir borrados -> conteo pasa de 2 a 3
      await tester.ensureVisible(find.byKey(const Key('backup_switch_revive_deleted')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('backup_switch_revive_deleted')));
      await tester.pumpAndSettle();
      expect(find.text('3'), findsOneWidget);

      await tester.ensureVisible(find.byKey(const Key('backup_confirm_restore_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('backup_confirm_restore_btn')));
      await tester.pumpAndSettle();

      expect(providersReloaded, isTrue);
      expect(fakeService.lastRestoreReviveDeleted, isTrue);
      expect(find.byKey(const Key('backup_done_title')), findsOneWidget);
      expect(find.text('3 gastos restaurados'), findsOneWidget);

      await tester.tap(find.byKey(const Key('backup_sync_now_btn')));
      await tester.pumpAndSettle();

      expect(syncTriggered, isTrue);
    });
  });
}
