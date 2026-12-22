import 'historical_rate_book.dart';

enum CsvImportSourceType {
  plantillaRindeMas,
  exportacionRindeMas,
  csvGenerico,
}

enum CsvDateOrder {
  dmy,
  mdy,
  ymd,
}

enum CsvRowStatus {
  ready,
  needsReferenceConfirm,
  blockedMissingRates,
  skippedExactDuplicate,
  warningProbableDuplicate,
  skippedNonExpense,
  error,
}

/// Mapeo de columnas (índices 0-based en la tabla CSV).
class CsvColumnMapping {
  final int? fechaCol;
  final int? comercioCol;
  final int? montoCol;
  final int? monedaCol;
  final int? categoriaCol;
  final int? articuloCol;
  final int? referenciaCol;
  final int? tipoCol;
  final int? tasaUsdCol;
  final int? tasaEurCol;
  final int? tasaUsdtCol;
  final int? cantidadCol;
  final int? precioUnitarioCol;

  const CsvColumnMapping({
    this.fechaCol,
    this.comercioCol,
    this.montoCol,
    this.monedaCol,
    this.categoriaCol,
    this.articuloCol,
    this.referenciaCol,
    this.tipoCol,
    this.tasaUsdCol,
    this.tasaEurCol,
    this.tasaUsdtCol,
    this.cantidadCol,
    this.precioUnitarioCol,
  });

  bool get hasRequiredColumns => fechaCol != null && montoCol != null;

  CsvColumnMapping copyWith({
    int? fechaCol,
    int? comercioCol,
    int? montoCol,
    int? monedaCol,
    int? categoriaCol,
    int? articuloCol,
    int? referenciaCol,
    int? tipoCol,
    int? tasaUsdCol,
    int? tasaEurCol,
    int? tasaUsdtCol,
    int? cantidadCol,
    int? precioUnitarioCol,
  }) {
    return CsvColumnMapping(
      fechaCol: fechaCol ?? this.fechaCol,
      comercioCol: comercioCol ?? this.comercioCol,
      montoCol: montoCol ?? this.montoCol,
      monedaCol: monedaCol ?? this.monedaCol,
      categoriaCol: categoriaCol ?? this.categoriaCol,
      articuloCol: articuloCol ?? this.articuloCol,
      referenciaCol: referenciaCol ?? this.referenciaCol,
      tipoCol: tipoCol ?? this.tipoCol,
      tasaUsdCol: tasaUsdCol ?? this.tasaUsdCol,
      tasaEurCol: tasaEurCol ?? this.tasaEurCol,
      tasaUsdtCol: tasaUsdtCol ?? this.tasaUsdtCol,
      cantidadCol: cantidadCol ?? this.cantidadCol,
      precioUnitarioCol: precioUnitarioCol ?? this.precioUnitarioCol,
    );
  }
}

class CsvDraftItem {
  final String descripcion;
  final double cantidad;
  final int precioUnitarioCentavos;
  final int totalCentavos;
  final String categoria;

  const CsvDraftItem({
    required this.descripcion,
    required this.cantidad,
    required this.precioUnitarioCentavos,
    required this.totalCentavos,
    required this.categoria,
  });
}

/// Borrador normalizado de un gasto listo para validación de tasas e inserción.
class CsvExpenseDraft {
  final int sourceRowNumber;
  final String deterministicUuid;
  final String fecha;
  final String comercio;
  final String moneda;
  final int montoOriginalCentavos;
  final String rawCategoria;
  final String categoria;
  final List<CsvDraftItem> items;
  final ManualDateRates? rowManualRates;
  final CsvRowStatus status;
  final String? statusMessage;
  final DateRatesResolution? ratesResolution;

  const CsvExpenseDraft({
    required this.sourceRowNumber,
    required this.deterministicUuid,
    required this.fecha,
    required this.comercio,
    required this.moneda,
    required this.montoOriginalCentavos,
    required this.rawCategoria,
    required this.categoria,
    this.items = const [],
    this.rowManualRates,
    required this.status,
    this.statusMessage,
    this.ratesResolution,
  });

  bool get isImportable => status == CsvRowStatus.ready;

  CsvExpenseDraft copyWith({
    String? categoria,
    CsvRowStatus? status,
    String? statusMessage,
    DateRatesResolution? ratesResolution,
  }) {
    return CsvExpenseDraft(
      sourceRowNumber: sourceRowNumber,
      deterministicUuid: deterministicUuid,
      fecha: fecha,
      comercio: comercio,
      moneda: moneda,
      montoOriginalCentavos: montoOriginalCentavos,
      rawCategoria: rawCategoria,
      categoria: categoria ?? this.categoria,
      items: items,
      rowManualRates: rowManualRates,
      status: status ?? this.status,
      statusMessage: statusMessage ?? this.statusMessage,
      ratesResolution: ratesResolution ?? this.ratesResolution,
    );
  }
}

/// Resultado de parsear un archivo CSV antes o después de resolver tasas.
class CsvParsePreview {
  final CsvImportSourceType sourceType;
  final String delimiter;
  final CsvDateOrder detectedDateOrder;
  final List<String> headers;
  final CsvColumnMapping mapping;
  final List<CsvExpenseDraft> rows;
  final Set<String> unmappedSourceCategories;

  const CsvParsePreview({
    required this.sourceType,
    required this.delimiter,
    required this.detectedDateOrder,
    required this.headers,
    required this.mapping,
    required this.rows,
    required this.unmappedSourceCategories,
  });

  int get readyCount => rows.where((r) => r.status == CsvRowStatus.ready).length;
  int get needsReferenceConfirmCount =>
      rows.where((r) => r.status == CsvRowStatus.needsReferenceConfirm).length;
  int get blockedMissingRatesCount =>
      rows.where((r) => r.status == CsvRowStatus.blockedMissingRates).length;
  int get probableDuplicateCount =>
      rows.where((r) => r.status == CsvRowStatus.warningProbableDuplicate).length;
  int get exactDuplicateCount =>
      rows.where((r) => r.status == CsvRowStatus.skippedExactDuplicate).length;
  int get nonExpenseCount =>
      rows.where((r) => r.status == CsvRowStatus.skippedNonExpense).length;
  int get errorCount => rows.where((r) => r.status == CsvRowStatus.error).length;

  /// Fechas únicas que necesitan tasas manuales (`blockedMissingRates`).
  List<String> get datesMissingRates {
    final dates = rows
        .where((r) => r.status == CsvRowStatus.blockedMissingRates && r.fecha.isNotEmpty)
        .map((r) => r.fecha)
        .toSet()
        .toList();
    dates.sort();
    return dates;
  }
}

/// Registro atómico persistido en archivo JSON para deshacer la última importación.
class CsvImportUndoRecord {
  final String batchId;
  final String importedAtIso;
  final String sourceName;
  final List<String> uuids;

  const CsvImportUndoRecord({
    required this.batchId,
    required this.importedAtIso,
    required this.sourceName,
    required this.uuids,
  });

  Map<String, dynamic> toJson() => {
        'batch_id': batchId,
        'imported_at': importedAtIso,
        'source_name': sourceName,
        'uuids': uuids,
      };

  factory CsvImportUndoRecord.fromJson(Map<String, dynamic> json) {
    final rawUuids = json['uuids'];
    return CsvImportUndoRecord(
      batchId: json['batch_id']?.toString() ?? '',
      importedAtIso: json['imported_at']?.toString() ?? '',
      sourceName: json['source_name']?.toString() ?? '',
      uuids: rawUuids is List ? rawUuids.map((e) => e.toString()).toList() : const [],
    );
  }
}

class CsvImportBatchResult {
  final String batchId;
  final int insertedCount;
  final int skippedExistingUuidCount;
  final int skippedNonImportableCount;
  final bool cancelled;

  const CsvImportBatchResult({
    required this.batchId,
    required this.insertedCount,
    required this.skippedExistingUuidCount,
    required this.skippedNonImportableCount,
    required this.cancelled,
  });
}

class CsvUndoResult {
  final int softDeletedCount;
  final int skippedEditedCount;
  final int notFoundCount;

  const CsvUndoResult({
    required this.softDeletedCount,
    required this.skippedEditedCount,
    required this.notFoundCount,
  });
}
