import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../data/repositories/gasto_repository.dart';
import '../domain/backup/backup_format.dart';
import '../domain/backup/backup_restore_plan.dart';
import 'receipt_photo_registry.dart';
import 'sync_coordinator.dart';

/// Límites duros de seguridad contra bombas ZIP y archivos corruptos.
class BackupZipLimits {
  static const int maxArchiveEntries = 10000;
  static const int maxManifestBytes = 1 * 1024 * 1024; // 1 MB
  static const int maxDatosJsonBytes = 32 * 1024 * 1024; // 32 MB
  static const int maxPhotoBytes = 15 * 1024 * 1024; // 15 MB por foto
  static const int maxTotalUncompressedBytes = 512 * 1024 * 1024; // 512 MB
}

class BackupExportResult {
  final File zipFile;
  final BackupManifest manifest;
  final int photosExported;
  final int photosMissing;
  final List<String> warnings;

  const BackupExportResult({
    required this.zipFile,
    required this.manifest,
    required this.photosExported,
    required this.photosMissing,
    required this.warnings,
  });
}

class BackupInspectionResult {
  final String zipPath;
  final BackupManifest manifest;
  final BackupDocument document;
  final BackupRestorePlan plan;

  const BackupInspectionResult({
    required this.zipPath,
    required this.manifest,
    required this.document,
    required this.plan,
  });
}

/// Servicio completo de empaquetado, validación hostil y restauración `.zip` (`BACKUP-01`).
///
/// Separa estrictamente las capas:
/// - Hilo principal: consultas/transacciones SQLite (`sqflite`) y bloqueo de `SyncCoordinator`.
/// - `Isolate`: serialización JSON, SHA-256 por flujo, escritura/lectura ZIP y validación.
class BackupZipService {
  final GastoRepository _repository;
  final SyncCoordinator _syncCoordinator;
  final Future<Directory> Function() _appDocsDirProvider;
  final Future<Directory> Function() _tempDirProvider;
  final Future<String> Function() _appVersionProvider;
  final DateTime Function() _nowProvider;
  final bool _useIsolate;

  BackupZipService({
    GastoRepository? repository,
    SyncCoordinator? syncCoordinator,
    Future<Directory> Function()? appDocsDirProvider,
    Future<Directory> Function()? tempDirProvider,
    Future<String> Function()? appVersionProvider,
    DateTime Function()? nowProvider,
    bool useIsolate = true,
  })  : _repository = repository ?? GastoRepository(),
        _syncCoordinator = syncCoordinator ?? SyncCoordinator.instance,
        _appDocsDirProvider = appDocsDirProvider ?? getApplicationDocumentsDirectory,
        _tempDirProvider = tempDirProvider ?? getTemporaryDirectory,
        _appVersionProvider = appVersionProvider ?? _defaultAppVersion,
        _nowProvider = nowProvider ?? DateTime.now,
        _useIsolate = useIsolate;

  static Future<String> _defaultAppVersion() async => '1.7.0';

  /// Lee una instantánea liviana de las tablas locales para mostrar conteos y tamaño estimado en UI.
  Future<BackupDocument> readLocalSnapshotForSummary() {
    return _repository.exportarSnapshotRespaldo(
      includeOcrText: false,
      includePhotos: true,
    );
  }

  /// Construye el nombre único de archivo local para una foto restaurada.
  /// Mantiene el prefijo `recibo_` (limpiado por `ImageService.limpiarArchivosApp`)
  /// pero queda fuera de la regex `^recibo_(\d+)\.ext$` del recuperador de huérfanos.
  static String restoredPhotoFileName(String validatedUuid, String ext) {
    return 'recibo_r_$validatedUuid.${ext.toLowerCase()}';
  }

  /// Genera el nombre de archivo de respaldo usando hora local para evitar colisiones.
  static String buildBackupFileName(DateTime localNow) {
    final y = localNow.year.toString().padLeft(4, '0');
    final m = localNow.month.toString().padLeft(2, '0');
    final d = localNow.day.toString().padLeft(2, '0');
    final hh = localNow.hour.toString().padLeft(2, '0');
    final mm = localNow.minute.toString().padLeft(2, '0');
    return 'RindeMas_respaldo_$y-$m-${d}_$hh$mm.zip';
  }

  /// Exporta todas las tablas activas (incluidos hábitos) y comprobantes locales a un `.zip`.
  Future<BackupExportResult> exportBackupToZip({
    bool includePhotos = true,
    bool includeOcrText = true,
    String? outputPathOverride,
  }) async {
    return _syncCoordinator.runWithSyncPaused(() async {
      final appDir = await _appDocsDirProvider();
      final tempDir = await _tempDirProvider();
      final appVersion = await _appVersionProvider();
      final nowLocal = _nowProvider();
      final nowUtcIso = nowLocal.toUtc().toIso8601String();

      // 1. Limpiar respaldos temporales previos en tempDir
      await _cleanOldTempBackups(tempDir);

      // 2. Snapshot SQLite en una sola transacción de lectura (hilo principal)
      final snapshot = await _repository.exportarSnapshotRespaldo(
        includeOcrText: includeOcrText,
        includePhotos: includePhotos,
      );

      final zipPath = outputPathOverride ??
          p.join(tempDir.path, buildBackupFileName(nowLocal));
      final stagingDir = await tempDir.createTemp('rm_backup_stage_');

      try {
        final payload = _ExportWorkerArgs(
          snapshot: snapshot,
          appDocsPath: appDir.path,
          stagingPath: stagingDir.path,
          zipPath: zipPath,
          appVersion: appVersion,
          exportadoEnUtc: nowUtcIso,
          includePhotos: includePhotos,
        );

        final workerResult = _useIsolate
            ? await _dispatchExportInIsolate(payload)
            : await _runExportWorker(payload);

        return BackupExportResult(
          zipFile: File(workerResult.zipPath),
          manifest: workerResult.manifest,
          photosExported: workerResult.photosExported,
          photosMissing: workerResult.photosMissing,
          warnings: workerResult.warnings,
        );
      } finally {
        await _safeDeleteDir(stagingDir);
      }
    });
  }

  /// Valida un archivo `.zip` (en `Isolate`) y calcula el plan de fusión contra SQLite.
  Future<BackupInspectionResult> inspectBackupZip(
    String zipPath, {
    bool reviveDeletedLocal = false,
  }) async {
    final parsed = _useIsolate
        ? await _dispatchInspectInIsolate(zipPath)
        : await _runInspectWorker(zipPath);

    final localState = await _repository.leerEstadoLocalParaRespaldo(
      photoExists: (path) => File(path).existsSync(),
    );

    final plan = BackupRestorePlan.compute(
      document: parsed.document,
      localState: localState,
      reviveDeletedLocal: reviveDeletedLocal,
    );

    return BackupInspectionResult(
      zipPath: zipPath,
      manifest: parsed.manifest,
      document: parsed.document,
      plan: plan,
    );
  }

  /// Restaura de forma atómica e idempotente el respaldo `.zip` previamente validado.
  /// Si falla SQLite, hace rollback y elimina únicamente las fotos creadas en esta ejecución.
  Future<BackupRestoreResult> restoreBackupFromZip(
    String zipPath, {
    bool reviveDeletedLocal = false,
  }) async {
    return _syncCoordinator.runWithSyncPaused(() async {
      final appDir = await _appDocsDirProvider();
      final inspection = await inspectBackupZip(
        zipPath,
        reviveDeletedLocal: reviveDeletedLocal,
      );

      final targetUuids = inspection.plan.targetPhotoUuids;
      final expectedPhotoMeta = <String, _ExpectedPhoto>{};
      for (final g in inspection.document.gastos) {
        if (!targetUuids.contains(g.uuid)) continue;
        final foto = g.foto;
        final hash = g.fotoSha256;
        if (foto == null || hash == null) continue;
        final ext = BackupLimits.extractSupportedExtension(foto);
        if (ext == null) continue;
        expectedPhotoMeta[g.uuid] = _ExpectedPhoto(
          uuid: g.uuid,
          archivePath: foto,
          expectedSha256: hash,
          extension: ext,
        );
      }

      // Extraer fotos objetivo a disco verificando tamaño real y SHA-256
      final extractArgs = _ExtractPhotosArgs(
        zipPath: zipPath,
        appDocsPath: appDir.path,
        expectedByUuid: expectedPhotoMeta,
      );
      final extracted = _useIsolate
          ? await _dispatchExtractPhotosInIsolate(extractArgs)
          : await _runExtractPhotosWorker(extractArgs);

      try {
        final result = await _repository.importarRespaldo(
          inspection.document,
          reviveDeletedLocal: reviveDeletedLocal,
          restoredPhotoPathsByUuid: extracted.restoredPathByUuid,
          photoExists: (path) => File(path).existsSync(),
        );

        // Registro best-effort en ReceiptPhotoRegistry tras commit exitoso
        if (result.registeredPhotoPathsByUuid.isNotEmpty) {
          try {
            await ReceiptPhotoRegistry.registerBatch(result.registeredPhotoPathsByUuid);
          } catch (e) {
            debugPrint('BackupZipService: Error registrando fotos en ReceiptPhotoRegistry: $e');
          }
        }

        return result;
      } catch (_) {
        // Rollback de archivos de foto creados únicamente en esta ejecución
        for (final createdPath in extracted.newlyCreatedPaths) {
          await _safeDeleteFile(File(createdPath));
        }
        rethrow;
      }
    });
  }

  /// Limpia archivos `recibo_r_*` huérfanos en `appDocsDir` no referenciados en SQLite.
  Future<int> cleanOrphanRestoredPhotos() async {
    int deleted = 0;
    try {
      final appDir = await _appDocsDirProvider();
      if (!await appDir.exists()) return 0;

      final gastos = await _repository.obtenerTodosLosGastosConBorrados();
      final referencedNames = <String>{};
      for (final g in gastos) {
        final ruta = g.rutaFotoLocal?.trim();
        if (ruta != null && ruta.isNotEmpty) {
          referencedNames.add(p.basename(ruta));
        }
      }

      for (final entity in appDir.listSync()) {
        if (entity is! File) continue;
        final name = p.basename(entity.path);
        if (name.startsWith('recibo_r_') && !referencedNames.contains(name)) {
          try {
            await entity.delete();
            deleted++;
          } catch (e) {
            debugPrint('BackupZipService: No se pudo limpiar foto huérfana $name: $e');
          }
        }
      }
    } catch (e) {
      debugPrint('BackupZipService: Error limpiando fotos restauradas huérfanas: $e');
    }
    return deleted;
  }

  static Future<void> _cleanOldTempBackups(Directory tempDir) async {
    try {
      if (!await tempDir.exists()) return;
      for (final entity in tempDir.listSync()) {
        if (entity is File) {
          final name = p.basename(entity.path);
          if (name.startsWith('RindeMas_respaldo_') && name.endsWith('.zip')) {
            await _safeDeleteFile(entity);
          }
        }
      }
    } catch (e) {
      debugPrint('BackupZipService: Error limpiando respaldos temporales previos: $e');
    }
  }

  static Future<void> _safeDeleteFile(File file) async {
    try {
      if (await file.exists()) {
        await file.delete();
      }
    } catch (e) {
      debugPrint('BackupZipService: No se pudo borrar archivo temporal: $e');
    }
  }

  static Future<void> _safeDeleteDir(Directory dir) async {
    try {
      if (await dir.exists()) {
        await dir.delete(recursive: true);
      }
    } catch (e) {
      debugPrint('BackupZipService: No se pudo borrar directorio temporal: $e');
    }
  }
}

Future<_ExportWorkerResult> _dispatchExportInIsolate(_ExportWorkerArgs payload) {
  return Isolate.run(() => _runExportWorker(payload));
}

Future<_InspectWorkerResult> _dispatchInspectInIsolate(String zipPath) {
  return Isolate.run(() => _runInspectWorker(zipPath));
}

Future<_ExtractPhotosResult> _dispatchExtractPhotosInIsolate(_ExtractPhotosArgs args) {
  return Isolate.run(() => _runExtractPhotosWorker(args));
}

class _ExportWorkerArgs {
  final BackupDocument snapshot;
  final String appDocsPath;
  final String stagingPath;
  final String zipPath;
  final String appVersion;
  final String exportadoEnUtc;
  final bool includePhotos;

  const _ExportWorkerArgs({
    required this.snapshot,
    required this.appDocsPath,
    required this.stagingPath,
    required this.zipPath,
    required this.appVersion,
    required this.exportadoEnUtc,
    required this.includePhotos,
  });
}

class _ExportWorkerResult {
  final String zipPath;
  final BackupManifest manifest;
  final int photosExported;
  final int photosMissing;
  final List<String> warnings;

  const _ExportWorkerResult({
    required this.zipPath,
    required this.manifest,
    required this.photosExported,
    required this.photosMissing,
    required this.warnings,
  });
}

Future<_ExportWorkerResult> _runExportWorker(_ExportWorkerArgs args) async {
  final warnings = <String>[];
  int photosExported = 0;
  int photosMissing = 0;

  final updatedGastos = <BackupGasto>[];
  final photosToPack = <MapEntry<String, File>>[];

  for (final g in args.snapshot.gastos) {
    final sourcePath = g.localSourcePhotoPath;
    if (!args.includePhotos || sourcePath == null || sourcePath.isEmpty) {
      updatedGastos.add(g.withArchivePhoto(foto: null, fotoSha256: null));
      continue;
    }

    final file = File(sourcePath);
    final baseName = p.basename(sourcePath);
    final isAllowedSource = p.isWithin(args.appDocsPath, sourcePath) ||
        baseName.startsWith('recibo_');
    final ext = BackupLimits.extractSupportedExtension(sourcePath);

    if (!isAllowedSource || ext == null || !await file.exists()) {
      photosMissing++;
      updatedGastos.add(g.withArchivePhoto(foto: null, fotoSha256: null));
      continue;
    }

    final length = await file.length();
    if (length <= 0 || length > BackupZipLimits.maxPhotoBytes) {
      photosMissing++;
      warnings.add('Se omitió un comprobante por tamaño fuera de rango.');
      updatedGastos.add(g.withArchivePhoto(foto: null, fotoSha256: null));
      continue;
    }

    try {
      final digest = await sha256.bind(file.openRead()).first;
      final archivePath = 'fotos/${g.uuid}.$ext';
      updatedGastos.add(
        g.withArchivePhoto(
          foto: archivePath,
          fotoSha256: digest.toString(),
        ),
      );
      photosToPack.add(MapEntry(archivePath, file));
      photosExported++;
    } catch (_) {
      photosMissing++;
      warnings.add('No se pudo leer un comprobante local y se omitió del respaldo.');
      updatedGastos.add(g.withArchivePhoto(foto: null, fotoSha256: null));
    }
  }

  if (photosMissing > 0) {
    warnings.add('No se encontraron $photosMissing comprobante(s) locales; sus gastos sí se respaldaron.');
  }

  final finalDoc = BackupDocument(
    esquemaSqlite: args.snapshot.esquemaSqlite,
    gastos: updatedGastos,
    categorias: args.snapshot.categorias,
    presupuestos: args.snapshot.presupuestos,
    shoppingItems: args.snapshot.shoppingItems,
    habitoDias: args.snapshot.habitoDias,
    habitoMeta: args.snapshot.habitoMeta,
  );

  final datosBytes = utf8.encode(jsonEncode(finalDoc.toJson()));
  final datosSha256 = sha256.convert(datosBytes).toString();

  final manifest = BackupManifest(
    formato: kBackupFormatId,
    versionFormato: kBackupFormatVersion,
    esquemaSqlite: finalDoc.esquemaSqlite,
    appVersion: args.appVersion,
    exportadoEn: args.exportadoEnUtc,
    conteos: finalDoc.buildConteos(),
    datosSha256: datosSha256,
  );

  final manifestBytes = utf8.encode(jsonEncode(manifest.toJson()));
  final datosFile = File(p.join(args.stagingPath, 'datos.json'));
  final manifestFile = File(p.join(args.stagingPath, 'manifest.json'));
  await datosFile.writeAsBytes(datosBytes, flush: true);
  await manifestFile.writeAsBytes(manifestBytes, flush: true);

  final outFile = File(args.zipPath);
  if (await outFile.exists()) {
    await outFile.delete();
  }
  await outFile.parent.create(recursive: true);

  final encoder = ZipFileEncoder();
  encoder.create(args.zipPath);
  try {
    await encoder.addFile(manifestFile, 'manifest.json');
    await encoder.addFile(datosFile, 'datos.json');
    for (final photoEntry in photosToPack) {
      await encoder.addFile(photoEntry.value, photoEntry.key);
    }
  } finally {
    await encoder.close();
  }

  return _ExportWorkerResult(
    zipPath: args.zipPath,
    manifest: manifest,
    photosExported: photosExported,
    photosMissing: photosMissing,
    warnings: warnings,
  );
}

class _InspectWorkerResult {
  final BackupManifest manifest;
  final BackupDocument document;

  const _InspectWorkerResult({
    required this.manifest,
    required this.document,
  });
}

Future<_InspectWorkerResult> _runInspectWorker(String zipPath) async {
  final zipFile = File(zipPath);
  if (!await zipFile.exists()) {
    throw const BackupFormatException(
      'zip_not_found',
      'No se encontró el archivo de respaldo seleccionado.',
    );
  }

  final inputStream = InputFileStream(zipPath);
  try {
    final Archive archive;
    try {
      archive = ZipDecoder().decodeStream(inputStream, verify: true);
    } catch (_) {
      throw const BackupFormatException(
        'corrupt_zip',
        'El archivo .zip está dañado, cifrado o no es un respaldo válido.',
      );
    }

    if (archive.length > BackupZipLimits.maxArchiveEntries) {
      throw const BackupFormatException(
        'too_many_entries',
        'El archivo de respaldo contiene demasiadas entradas.',
      );
    }

    final seenNames = <String>{};
    ArchiveFile? manifestEntry;
    ArchiveFile? datosEntry;
    final photoEntriesByLowerName = <String, ArchiveFile>{};
    int totalDeclaredSize = 0;

    for (final entry in archive) {
      final rawName = entry.name;

      // Bloquear enlaces simbólicos, directorios, zip-slip y caracteres peligrosos
      if (entry.isSymbolicLink || !entry.isFile) {
        throw const BackupFormatException(
          'unsafe_zip_entry',
          'El archivo .zip contiene entradas no permitidas.',
        );
      }
      if (rawName.contains('..') ||
          rawName.contains('\\') ||
          rawName.startsWith('/') ||
          rawName.contains('\x00')) {
        throw const BackupFormatException(
          'zip_slip_detected',
          'El archivo .zip contiene rutas inseguras y fue rechazado.',
        );
      }

      // Rechazar duplicados (case-insensitive)
      final lowerName = rawName.toLowerCase();
      if (!seenNames.add(lowerName)) {
        throw const BackupFormatException(
          'duplicate_zip_entry',
          'El archivo .zip contiene entradas duplicadas.',
        );
      }

      if (entry.size < 0) {
        throw const BackupFormatException(
          'invalid_entry_size',
          'El archivo .zip declara un tamaño inválido.',
        );
      }
      totalDeclaredSize += entry.size;
      if (totalDeclaredSize > BackupZipLimits.maxTotalUncompressedBytes) {
        throw const BackupFormatException(
          'zip_bomb_detected',
          'El tamaño descomprimido del respaldo supera el límite permitido.',
        );
      }

      if (rawName == 'manifest.json') {
        manifestEntry = entry;
      } else if (rawName == 'datos.json') {
        datosEntry = entry;
      } else if (BackupLimits.validArchivePhotoPattern.hasMatch(rawName)) {
        if (entry.size > BackupZipLimits.maxPhotoBytes) {
          throw const BackupFormatException(
            'photo_too_large',
            'Un comprobante del respaldo supera el tamaño máximo permitido.',
          );
        }
        photoEntriesByLowerName[lowerName] = entry;
      } else {
        throw const BackupFormatException(
          'unexpected_zip_entry',
          'El archivo .zip contiene archivos ajenos al formato de Rinde Más.',
        );
      }
    }

    if (manifestEntry == null || datosEntry == null) {
      throw const BackupFormatException(
        'missing_core_files',
        'Al respaldo le falta manifest.json o datos.json.',
      );
    }

    // Leer manifest.json validando tamaño real descomprimido
    final manifestBytes = _readEntryBytesCapped(
      manifestEntry,
      BackupZipLimits.maxManifestBytes,
      'manifest_too_large',
    );
    final dynamic manifestJson;
    try {
      manifestJson = jsonDecode(utf8.decode(manifestBytes));
    } catch (_) {
      throw const BackupFormatException(
        'corrupt_manifest',
        'El manifiesto del respaldo está dañado.',
      );
    }
    if (manifestJson is! Map<String, dynamic>) {
      throw const BackupFormatException(
        'corrupt_manifest',
        'El manifiesto del respaldo tiene formato inválido.',
      );
    }
    final manifest = BackupManifest.fromJson(manifestJson);

    // Leer datos.json y verificar SHA-256 ANTES de parsear JSON
    final datosBytes = _readEntryBytesCapped(
      datosEntry,
      BackupZipLimits.maxDatosJsonBytes,
      'datos_too_large',
    );
    final actualDatosSha256 = sha256.convert(datosBytes).toString();
    if (actualDatosSha256 != manifest.datosSha256) {
      throw const BackupFormatException(
        'datos_checksum_mismatch',
        'La verificación de integridad de datos.json falló. El archivo puede estar dañado.',
      );
    }

    final dynamic datosJson;
    try {
      datosJson = jsonDecode(utf8.decode(datosBytes));
    } catch (_) {
      throw const BackupFormatException(
        'corrupt_datos',
        'Los datos del respaldo no se pudieron leer.',
      );
    }
    if (datosJson is! Map<String, dynamic>) {
      throw const BackupFormatException(
        'corrupt_datos',
        'Los datos del respaldo tienen formato inválido.',
      );
    }

    final document = BackupDocument.fromJson(
      datosJson,
      manifestEsquemaSqlite: manifest.esquemaSqlite,
    );

    // Verificar conteos del manifiesto contra el contenido real
    final actualConteos = document.buildConteos();
    for (final key in const ['gastos', 'items', 'fotos']) {
      final declared = manifest.conteos[key];
      if (declared != null && declared != actualConteos[key]) {
        throw const BackupFormatException(
          'manifest_count_mismatch',
          'Los conteos del manifiesto no coinciden con los datos del respaldo.',
        );
      }
    }

    // Verificar que no haya fotos huérfanas/no referenciadas en el ZIP
    final referencedPhotos = <String>{};
    for (final g in document.gastos) {
      final foto = g.foto;
      if (foto != null && foto.isNotEmpty) {
        final lower = foto.toLowerCase();
        if (!photoEntriesByLowerName.containsKey(lower)) {
          throw const BackupFormatException(
            'missing_referenced_photo',
            'Falta uno o más comprobantes declarados en el respaldo.',
          );
        }
        referencedPhotos.add(lower);
      }
    }
    if (photoEntriesByLowerName.length != referencedPhotos.length) {
      throw const BackupFormatException(
        'unreferenced_photo_entry',
        'El respaldo contiene archivos de imagen no referenciados.',
      );
    }

    return _InspectWorkerResult(manifest: manifest, document: document);
  } finally {
    inputStream.closeSync();
  }
}

Uint8List _readEntryBytesCapped(ArchiveFile entry, int maxBytes, String code) {
  if (entry.size > maxBytes) {
    throw BackupFormatException(
      code,
      'Un archivo interno del respaldo supera el tamaño máximo permitido.',
    );
  }
  final out = OutputMemoryStream();
  entry.writeContent(out);
  final bytes = out.getBytes();
  if (bytes.length > maxBytes) {
    throw BackupFormatException(
      code,
      'El tamaño real descomprimido supera el límite permitido.',
    );
  }
  return bytes;
}

class _ExpectedPhoto {
  final String uuid;
  final String archivePath;
  final String expectedSha256;
  final String extension;

  const _ExpectedPhoto({
    required this.uuid,
    required this.archivePath,
    required this.expectedSha256,
    required this.extension,
  });
}

class _ExtractPhotosArgs {
  final String zipPath;
  final String appDocsPath;
  final Map<String, _ExpectedPhoto> expectedByUuid;

  const _ExtractPhotosArgs({
    required this.zipPath,
    required this.appDocsPath,
    required this.expectedByUuid,
  });
}

class _ExtractPhotosResult {
  final Map<String, String> restoredPathByUuid;
  final List<String> newlyCreatedPaths;

  const _ExtractPhotosResult({
    required this.restoredPathByUuid,
    required this.newlyCreatedPaths,
  });
}

Future<_ExtractPhotosResult> _runExtractPhotosWorker(_ExtractPhotosArgs args) async {
  if (args.expectedByUuid.isEmpty) {
    return const _ExtractPhotosResult(
      restoredPathByUuid: {},
      newlyCreatedPaths: [],
    );
  }

  final restoredPathByUuid = <String, String>{};
  final newlyCreatedPaths = <String>[];
  final expectedByLowerArchivePath = <String, _ExpectedPhoto>{
    for (final item in args.expectedByUuid.values)
      item.archivePath.toLowerCase(): item,
  };

  final inputStream = InputFileStream(args.zipPath);
  int totalExtractedBytes = 0;

  try {
    final archive = ZipDecoder().decodeStream(inputStream, verify: true);
    final appDir = Directory(args.appDocsPath);
    if (!await appDir.exists()) {
      await appDir.create(recursive: true);
    }

    for (final entry in archive) {
      final expected = expectedByLowerArchivePath[entry.name.toLowerCase()];
      if (expected == null) continue;

      if (entry.isSymbolicLink || !entry.isFile) {
        throw const BackupFormatException(
          'unsafe_zip_entry',
          'El comprobante en el archivo .zip no es válido.',
        );
      }

      // Construir ruta destino exclusivamente desde el uuid validado (nunca desde entry.name)
      final safeName = BackupZipService.restoredPhotoFileName(
        expected.uuid,
        expected.extension,
      );
      final finalPath = p.join(args.appDocsPath, safeName);
      final tempPath = '$finalPath.tmp_${DateTime.now().microsecondsSinceEpoch}';

      final outputStream = OutputFileStream(tempPath);
      try {
        entry.writeContent(outputStream);
      } finally {
        await outputStream.close();
      }

      final tempFile = File(tempPath);
      try {
        final actualLen = await tempFile.length();
        totalExtractedBytes += actualLen;
        if (actualLen <= 0 ||
            actualLen > BackupZipLimits.maxPhotoBytes ||
            totalExtractedBytes > BackupZipLimits.maxTotalUncompressedBytes) {
          throw const BackupFormatException(
            'photo_size_exceeded',
            'Un comprobante descomprimido supera el tamaño permitido.',
          );
        }

        final actualHash = (await sha256.bind(tempFile.openRead()).first).toString();
        if (actualHash != expected.expectedSha256) {
          throw const BackupFormatException(
            'photo_checksum_mismatch',
            'Un comprobante del respaldo no pasó la verificación de integridad.',
          );
        }

        final finalFile = File(finalPath);
        final alreadyExisted = await finalFile.exists();
        if (alreadyExisted) {
          await finalFile.delete();
        }
        await tempFile.rename(finalPath);
        if (!alreadyExisted) {
          newlyCreatedPaths.add(finalPath);
        }
        restoredPathByUuid[expected.uuid] = finalPath;
      } catch (_) {
        if (await tempFile.exists()) {
          await tempFile.delete();
        }
        rethrow;
      }
    }

    return _ExtractPhotosResult(
      restoredPathByUuid: restoredPathByUuid,
      newlyCreatedPaths: newlyCreatedPaths,
    );
  } catch (_) {
    for (final created in newlyCreatedPaths) {
      final f = File(created);
      if (await f.exists()) {
        await f.delete();
      }
    }
    rethrow;
  } finally {
    inputStream.closeSync();
  }
}
