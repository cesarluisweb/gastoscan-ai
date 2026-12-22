import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/utils/uuid_generator.dart';
import '../data/models/gasto_model.dart';
import '../data/models/item_gasto_model.dart';
import '../data/repositories/gasto_repository.dart';
import '../domain/backup/csv_import_models.dart';
import '../domain/backup/csv_import_parser.dart';
import '../domain/monetary/expense_tuple.dart';
import '../domain/monetary/metodo_liquidacion.dart';
import 'sync_coordinator.dart';

/// Orquestador de importación CSV por lotes (`BACKUP-02`) con tuplas multimoneda
/// deterministas (`buildNewExpenseTuple`) y deshacer atómico en archivo JSON.
class CsvImportService {
  static const int batchSize = 200;
  static const String undoFileName = 'last_csv_import_undo.json';

  final GastoRepository _repository;
  final SyncCoordinator _syncCoordinator;
  final Future<Directory> Function() _appDocsDirProvider;
  final DateTime Function() _nowProvider;

  CsvImportService({
    GastoRepository? repository,
    SyncCoordinator? syncCoordinator,
    Future<Directory> Function()? appDocsDirProvider,
    DateTime Function()? nowProvider,
  })  : _repository = repository ?? GastoRepository(),
        _syncCoordinator = syncCoordinator ?? SyncCoordinator.instance,
        _appDocsDirProvider = appDocsDirProvider ?? getApplicationDocumentsDirectory,
        _nowProvider = nowProvider ?? DateTime.now;

  /// Carga el conjunto de `uuid` y conteos de firmas probables actuales en SQLite
  /// para evaluar idempotencia y duplicados por ocurrencia antes de importar.
  Future<({Set<String> uuids, Map<String, int> signatureCounts})> loadLocalDuplicateIndex() async {
    final allGastos = await _repository.obtenerTodosLosGastosConBorrados();
    final uuids = <String>{};
    final sigCounts = <String, int>{};

    for (final g in allGastos) {
      uuids.add(g.uuid.trim());
      if (g.eliminadoEn == null) {
        final sig = CsvImportParser.buildProbableSignature(
          fecha: g.fecha,
          montoCentavos: g.totalOriginal,
          moneda: g.moneda,
          comercio: g.comercio,
        );
        sigCounts[sig] = (sigCounts[sig] ?? 0) + 1;
      }
    }
    return (uuids: uuids, signatureCounts: sigCounts);
  }

  /// Convierte un borrador importable en un [GastoModel] válido mediante [buildNewExpenseTuple].
  ///
  /// - `fecha`: fecha histórica del gasto.
  /// - `creadoEn` / `actualizadoEn`: [importTimestampIso] (nunca fabrica días de hábito pasados
  ///   ni altera `PeriodoObservado`).
  /// - `synced = 0`, `firestoreId = null`.
  static GastoModel? buildGastoModelFromDraft({
    required CsvExpenseDraft draft,
    required String importTimestampIso,
  }) {
    final resolution = draft.ratesResolution;
    if (!draft.isImportable || resolution == null || !resolution.isReadyForTuple) {
      return null;
    }

    final tupleResult = buildNewExpenseTuple(
      monedaOriginal: draft.moneda,
      metodo: MetodoLiquidacion.divisa,
      montoOriginalCentavos: draft.montoOriginalCentavos,
      fechaGasto: draft.fecha,
      cotizacionUsd: resolution.usdQuote!,
      cotizacionEur: resolution.eurQuote!,
      cotizacionUsdt: resolution.usdtQuote!,
    );

    if (tupleResult is! TupleBuildSuccess) {
      return null;
    }
    final tuple = tupleResult.tuple;

    final items = draft.items
        .map(
          (i) => ItemGastoModel(
            descripcion: i.descripcion,
            cantidad: i.cantidad,
            precioUnitario: i.precioUnitarioCentavos,
            total: i.totalCentavos,
            categoria: i.categoria,
          ),
        )
        .toList();

    return GastoModel(
      uuid: draft.deterministicUuid,
      fecha: draft.fecha,
      comercio: draft.comercio,
      moneda: tuple.monedaPersistida,
      totalOriginal: tuple.totalOriginalCentavos,
      totalUsd: tuple.totalUsdCentavos,
      totalUsdt: tuple.totalUsdtCentavos,
      totalEur: tuple.totalEurCentavos,
      tasaCambio: tuple.tasaCambio,
      tasaUsdt: tuple.tasaUsdt,
      tasaEur: tuple.tasaEur,
      fuenteTasaCambio: tuple.fuenteTasaCambio,
      fechaTasaCambio: tuple.fechaTasaCambio,
      categoria: draft.categoria,
      creadoEn: importTimestampIso,
      actualizadoEn: importTimestampIso,
      eliminadoEn: null,
      firestoreId: null,
      synced: 0,
      items: items,
    );
  }

  /// Inserta los borradores aprobados en lotes de [batchSize] dentro de `runWithSyncPaused`.
  /// Persiste el archivo de deshacer atómicamente tras cada lote confirmado.
  /// Nunca invoca `ReviewPromptService.recordNewExpenseSaved`.
  Future<CsvImportBatchResult> importDraftsInBatches({
    required List<CsvExpenseDraft> drafts,
    required String sourceName,
    bool Function()? shouldCancel,
    void Function(int processed, int total)? onProgress,
  }) async {
    return _syncCoordinator.runWithSyncPaused(() async {
      final importTimestampIso = _nowProvider().toUtc().toIso8601String();
      final batchId = UuidGenerator.generate();

      final modelos = <GastoModel>[];
      int skippedNonImportable = 0;

      for (final d in drafts) {
        final model = buildGastoModelFromDraft(
          draft: d,
          importTimestampIso: importTimestampIso,
        );
        if (model == null) {
          skippedNonImportable++;
        } else {
          modelos.add(model);
        }
      }

      if (modelos.isEmpty) {
        return CsvImportBatchResult(
          batchId: batchId,
          insertedCount: 0,
          skippedExistingUuidCount: 0,
          skippedNonImportableCount: skippedNonImportable,
          cancelled: false,
        );
      }

      final committedUuids = <String>[];
      int skippedExisting = 0;
      bool cancelled = false;

      for (var offset = 0; offset < modelos.length; offset += batchSize) {
        if (shouldCancel != null && shouldCancel()) {
          cancelled = true;
          break;
        }
        final end = (offset + batchSize < modelos.length) ? offset + batchSize : modelos.length;
        final chunk = modelos.sublist(offset, end);

        final insertedInChunk = await _repository.insertarLoteGastosImportados(chunk);
        committedUuids.addAll(insertedInChunk);
        skippedExisting += (chunk.length - insertedInChunk.length);

        if (committedUuids.isNotEmpty) {
          await _writeUndoRecordAtomic(
            CsvImportUndoRecord(
              batchId: batchId,
              importedAtIso: importTimestampIso,
              sourceName: sourceName,
              uuids: List.unmodifiable(committedUuids),
            ),
          );
        }
        onProgress?.call(end, modelos.length);
      }

      return CsvImportBatchResult(
        batchId: batchId,
        insertedCount: committedUuids.length,
        skippedExistingUuidCount: skippedExisting,
        skippedNonImportableCount: skippedNonImportable,
        cancelled: cancelled,
      );
    });
  }

  /// Lee el registro de la última importación si existe en disco.
  Future<CsvImportUndoRecord?> readUndoRecord() async {
    try {
      final appDir = await _appDocsDirProvider();
      final file = File(p.join(appDir.path, undoFileName));
      if (!await file.exists()) return null;
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map<String, dynamic>) return null;
      final record = CsvImportUndoRecord.fromJson(decoded);
      if (record.uuids.isEmpty || record.importedAtIso.isEmpty) return null;
      return record;
    } catch (e) {
      debugPrint('CsvImportService: Error leyendo archivo de deshacer: $e');
      return null;
    }
  }

  /// Deshace la última importación aplicando borrado lógico SOLO a filas no editadas después.
  Future<CsvUndoResult> undoLastImport() async {
    return _syncCoordinator.runWithSyncPaused(() async {
      final record = await readUndoRecord();
      if (record == null) {
        return const CsvUndoResult(
          softDeletedCount: 0,
          skippedEditedCount: 0,
          notFoundCount: 0,
        );
      }

      final deletedAtIso = _nowProvider().toUtc().toIso8601String();
      final res = await _repository.deshacerGastosImportadosSinEditar(
        uuids: record.uuids,
        expectedActualizadoEn: record.importedAtIso,
        deletedAtIso: deletedAtIso,
      );

      await clearUndoRecord(appDocsDirProvider: _appDocsDirProvider);

      return CsvUndoResult(
        softDeletedCount: res.softDeleted,
        skippedEditedCount: res.skippedEdited,
        notFoundCount: res.notFound,
      );
    });
  }

  Future<void> _writeUndoRecordAtomic(CsvImportUndoRecord record) async {
    final appDir = await _appDocsDirProvider();
    if (!await appDir.exists()) {
      await appDir.create(recursive: true);
    }
    final targetPath = p.join(appDir.path, undoFileName);
    final tempPath = '$targetPath.tmp_${DateTime.now().microsecondsSinceEpoch}';
    final tempFile = File(tempPath);
    await tempFile.writeAsString(jsonEncode(record.toJson()), flush: true);

    final targetFile = File(targetPath);
    if (await targetFile.exists()) {
      await targetFile.delete();
    }
    await tempFile.rename(targetPath);
  }

  /// Limpia el registro de deshacer (llamar al cerrar sesión, eliminar cuenta o reemplazar datos).
  static Future<void> clearUndoRecord({
    Future<Directory> Function()? appDocsDirProvider,
  }) async {
    try {
      final dir = await (appDocsDirProvider ?? getApplicationDocumentsDirectory)();
      final file = File(p.join(dir.path, undoFileName));
      if (await file.exists()) {
        await file.delete();
      }
    } catch (e) {
      debugPrint('CsvImportService: Error limpiando registro de deshacer: $e');
    }
  }
}
