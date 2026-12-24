import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:csv/csv.dart';

import '../../core/constants/app_constants.dart';
import '../../data/datasources/local/database_helper.dart';
import '../../services/category_classifier_service.dart';
import '../monetary/rate_market.dart';
import 'backup_format.dart';
import 'csv_import_models.dart';
import 'historical_rate_book.dart';

/// Decodificador y normalizador regional de CSV para `BACKUP-02`.
///
/// Soporta:
/// - Plantilla oficial de Rinde Más (reimportable).
/// - Exportación CSV actual de `ExportService` (compatibilidad best-effort).
/// - CSV genéricos con mapeo automático y manual.
/// - UTF-8 (con o sin BOM) y fallback Latin-1 / Windows-1252.
/// - Delimitadores `,`, `;` y tabulador `\t`.
/// - Decimales `1.234,56` y `1,234.56`, fechas `DD/MM`, `MM/DD` y `YYYY-MM-DD`.
/// - Exclusión de ingresos/transferencias y detección de duplicados por ocurrencia.
class CsvImportParser {
  static const List<String> officialTemplateHeaders = [
    'fecha',
    'comercio',
    'monto',
    'moneda',
    'categoria',
    'articulo',
    'referencia',
    'tasa_usd',
    'tasa_eur',
    'tasa_usdt',
  ];

  static const Set<String> _nonExpenseTokens = {
    'ingreso',
    'ingresos',
    'income',
    'abono',
    'deposito',
    'depósito',
    'salario',
    'sueldo',
    'transferencia',
    'transfer',
    'traspaso',
    'entre cuentas',
  };

  /// Genera el contenido UTF-8 de la plantilla oficial CSV de Rinde Más usando
  /// fechas hábiles recientes del mes actual para que aparezcan de inmediato al probarla.
  static String generateOfficialTemplateCsv({DateTime? referenceDate}) {
    var base = referenceDate ?? DateTime.now();
    // Retroceder si cae en fin de semana para que tenga tasa BCV exacta
    while (base.weekday == DateTime.saturday || base.weekday == DateTime.sunday) {
      base = base.subtract(const Duration(days: 1));
    }
    var prevDay = base.subtract(const Duration(days: 1));
    while (prevDay.weekday == DateTime.saturday || prevDay.weekday == DateTime.sunday) {
      prevDay = prevDay.subtract(const Duration(days: 1));
    }
    String fmt(DateTime d) =>
        '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

    final date1 = fmt(prevDay);
    final date2 = fmt(base);

    final rows = <List<dynamic>>[
      officialTemplateHeaders,
      [
        date1,
        'Farmatodo',
        '15.50',
        'USD',
        'Salud',
        'Analgésico',
        'FAC-001',
        '',
        '',
        '',
      ],
      [
        date1,
        'Farmatodo',
        '4.50',
        'USD',
        'Higiene',
        'Jabón',
        'FAC-001',
        '',
        '',
        '',
      ],
      [
        date2,
        'Panadería Central',
        '450.00',
        'VES',
        'Alimentación',
        '',
        '',
        '',
        '',
        '',
      ],
    ];
    return const ListToCsvConverter().convert(rows);
  }

  /// Decodifica bytes CSV aceptando UTF-8 (con/sin BOM) y fallback Latin-1 (Excel ANSI).
  static String decodeCsvBytes(Uint8List bytes) {
    String text;
    try {
      text = utf8.decode(bytes, allowMalformed: false);
    } catch (_) {
      text = latin1.decode(bytes);
    }
    if (text.startsWith('\uFEFF')) {
      text = text.substring(1);
    }
    return text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  }

  /// Detecta el delimitador dominante en la primera línea no vacía (`,`, `;` o `\t`).
  static String detectDelimiter(String csvText) {
    final firstLine = csvText
        .split('\n')
        .firstWhere((line) => line.trim().isNotEmpty, orElse: () => '');
    final commas = ','.allMatches(firstLine).length;
    final semis = ';'.allMatches(firstLine).length;
    final tabs = '\t'.allMatches(firstLine).length;
    if (tabs >= semis && tabs > commas) return '\t';
    if (semis > commas) return ';';
    return ',';
  }

  /// Parsea un texto CSV completo, detecta origen, construye borradores y evalúa tasas/duplicados.
  static CsvParsePreview parse({
    required String csvText,
    String defaultCurrency = 'USD',
    CsvColumnMapping? mappingOverride,
    CsvDateOrder? dateOrderOverride,
    Map<String, String> categoryOverrides = const {},
    Set<String> existingLocalUuids = const {},
    Map<String, int> existingLocalSignatureCounts = const {},
    HistoricalRateBook? rateBook,
    Map<String, ManualDateRates> manualRatesByDate = const {},
    bool confirmReferenceRates = false,
    bool includeProbableDuplicates = false,
  }) {
    final normalizedCsv = (csvText.startsWith('\uFEFF') ? csvText.substring(1) : csvText)
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n');
    final delimiter = detectDelimiter(normalizedCsv);
    final rawRows = CsvToListConverter(
      fieldDelimiter: delimiter,
      eol: '\n',
      shouldParseNumbers: false,
    ).convert(normalizedCsv);

    final nonEmptyRows = rawRows
        .where((r) => r.any((cell) => cell.toString().trim().isNotEmpty))
        .toList();

    if (nonEmptyRows.length < 2) {
      return CsvParsePreview(
        sourceType: CsvImportSourceType.csvGenerico,
        delimiter: delimiter,
        detectedDateOrder: dateOrderOverride ?? CsvDateOrder.dmy,
        headers: nonEmptyRows.isEmpty
            ? const []
            : nonEmptyRows.first.map((e) => e.toString().trim()).toList(),
        mapping: mappingOverride ?? const CsvColumnMapping(),
        rows: const [],
        unmappedSourceCategories: const {},
      );
    }

    final headers = nonEmptyRows.first.map((e) => e.toString().trim()).toList();
    final dataRows = nonEmptyRows.sublist(1);

    final detectedSource = _detectSourceType(headers);
    final mapping = mappingOverride ?? _guessColumnMapping(headers, detectedSource);
    final dateOrder = dateOrderOverride ?? _detectDateOrder(dataRows, mapping.fechaCol);

    if (!mapping.hasRequiredColumns) {
      return CsvParsePreview(
        sourceType: detectedSource,
        delimiter: delimiter,
        detectedDateOrder: dateOrder,
        headers: headers,
        mapping: mapping,
        rows: const [],
        unmappedSourceCategories: const {},
      );
    }

    // 1. Extraer filas crudas y agrupar por `referencia` si aplica
    final unmappedCategories = <String>{};
    final groupedDrafts = <_RawParsedExpense>[];
    final groupIndexByRefKey = <String, int>{};

    for (var i = 0; i < dataRows.length; i++) {
      final row = dataRows[i];
      final rowNumber = i + 2; // 1-based con encabezado en fila 1

      final rawTipo = _cell(row, mapping.tipoCol);
      if (rawTipo.isNotEmpty && _isNonExpenseType(rawTipo)) {
        groupedDrafts.add(_RawParsedExpense.skipped(
          rowNumber: rowNumber,
          status: CsvRowStatus.skippedNonExpense,
          message: 'Omitido ($rawTipo): solo se importan egresos.',
        ));
        continue;
      }

      final rawFecha = _cell(row, mapping.fechaCol);
      final parsedFecha = parseDateToIso(rawFecha, dateOrder);
      if (parsedFecha == null) {
        groupedDrafts.add(_RawParsedExpense.skipped(
          rowNumber: rowNumber,
          status: CsvRowStatus.error,
          message: 'Fecha inválida: "$rawFecha".',
        ));
        continue;
      }

      final rawMonto = _cell(row, mapping.montoCol);
      final signedAmount = parseRegionalAmount(rawMonto);
      if (signedAmount == null || signedAmount == 0) {
        groupedDrafts.add(_RawParsedExpense.skipped(
          rowNumber: rowNumber,
          status: CsvRowStatus.error,
          message: 'Monto inválido: "$rawMonto".',
        ));
        continue;
      }

      // En CSV externos, egresos a veces vienen negativos (-15.50).
      // En plantilla oficial exigimos montos positivos.
      if (detectedSource == CsvImportSourceType.plantillaRindeMas && signedAmount < 0) {
        groupedDrafts.add(_RawParsedExpense.skipped(
          rowNumber: rowNumber,
          status: CsvRowStatus.error,
          message: 'Monto negativo no permitido en plantilla oficial.',
        ));
        continue;
      }

      final montoCentavos = (signedAmount.abs() * 100).round();
      if (montoCentavos <= 0 || montoCentavos > BackupLimits.maxCentsAmount) {
        groupedDrafts.add(_RawParsedExpense.skipped(
          rowNumber: rowNumber,
          status: CsvRowStatus.error,
          message: 'Monto fuera de rango permitido.',
        ));
        continue;
      }

      final rawComercio = _cell(row, mapping.comercioCol);
      final comercio = rawComercio.isEmpty ? 'Comercio sin nombre' : rawComercio;

      final rawMoneda = _cell(row, mapping.monedaCol);
      final moneda = _parseCurrency(rawMoneda) ??
          BackupLimits.normalizeMoneda(defaultCurrency) ??
          'USD';

      final rawCategoria = _cell(row, mapping.categoriaCol);
      final resolvedCategory = _resolveCategory(
        rawCategoria: rawCategoria,
        comercio: comercio,
        articulo: _cell(row, mapping.articuloCol),
        overrides: categoryOverrides,
        unmappedSink: unmappedCategories,
      );

      final rawArticulo = _cell(row, mapping.articuloCol);
      final rawRef = _cell(row, mapping.referenciaCol);
      final rawCantidad = parseRegionalAmount(_cell(row, mapping.cantidadCol));
      final rawPrecioUnit = parseRegionalAmount(_cell(row, mapping.precioUnitarioCol));

      final rowRateUsd = parseRegionalAmount(_cell(row, mapping.tasaUsdCol));
      final rowRateEur = parseRegionalAmount(_cell(row, mapping.tasaEurCol));
      final rowRateUsdt = parseRegionalAmount(_cell(row, mapping.tasaUsdtCol));
      final rowManual = ManualDateRates(
        usd: isValidMonetaryRate(rowRateUsd) ? rowRateUsd : null,
        eur: isValidMonetaryRate(rowRateEur) ? rowRateEur : null,
        usdt: isValidMonetaryRate(rowRateUsdt) ? rowRateUsdt : null,
      );

      final item = rawArticulo.isNotEmpty
          ? CsvDraftItem(
              descripcion: rawArticulo,
              cantidad: (rawCantidad != null && rawCantidad > 0) ? rawCantidad : 1.0,
              precioUnitarioCentavos: (rawPrecioUnit != null && rawPrecioUnit > 0)
                  ? (rawPrecioUnit * 100).round()
                  : montoCentavos,
              totalCentavos: montoCentavos,
              categoria: resolvedCategory,
            )
          : null;

      // Agrupar por `referencia` cuando coincide fecha + comercio + moneda
      if (rawRef.isNotEmpty) {
        final refKey = '${rawRef.toLowerCase()}|$parsedFecha|${DatabaseHelper.normalizeCommerce(comercio)}|$moneda';
        final existingIdx = groupIndexByRefKey[refKey];
        if (existingIdx != null) {
          final existing = groupedDrafts[existingIdx];
          existing.montoCentavos += montoCentavos;
          if (item != null) existing.items.add(item);
          existing.rowManualRates = existing.rowManualRates.mergeWith(rowManual);
          continue;
        }
        groupIndexByRefKey[refKey] = groupedDrafts.length;
      }

      groupedDrafts.add(_RawParsedExpense(
        rowNumber: rowNumber,
        fecha: parsedFecha,
        comercio: comercio,
        moneda: moneda,
        montoCentavos: montoCentavos,
        rawCategoria: rawCategoria,
        categoria: resolvedCategory,
        items: item != null ? [item] : [],
        rowManualRates: rowManual,
      ));
    }

    // 2. Generar UUID determinista por ocurrencia + evaluar duplicados y tasas
    final canonicalOccurrenceCounts = <String, int>{};
    final probableOccurrenceUsed = <String, int>{};
    final finalRows = <CsvExpenseDraft>[];

    for (final raw in groupedDrafts) {
      if (raw.terminalStatus != null) {
        finalRows.add(CsvExpenseDraft(
          sourceRowNumber: raw.rowNumber,
          deterministicUuid: '',
          fecha: '',
          comercio: '',
          moneda: defaultCurrency,
          montoOriginalCentavos: 0,
          rawCategoria: '',
          categoria: 'Otros',
          status: raw.terminalStatus!,
          statusMessage: raw.terminalMessage,
        ));
        continue;
      }

      final comercioNorm = DatabaseHelper.normalizeCommerce(raw.comercio);
      final canonicalKey =
          '${detectedSource.name}|${raw.fecha}|${raw.montoCentavos}|${raw.moneda}|$comercioNorm|${raw.categoria}|${raw.items.length}';
      final occIndex = (canonicalOccurrenceCounts[canonicalKey] ?? 0) + 1;
      canonicalOccurrenceCounts[canonicalKey] = occIndex;

      final uuid = buildDeterministicUuid(canonicalKey, occIndex);

      // Idempotencia exacta por UUID (reimportación del mismo archivo)
      if (existingLocalUuids.contains(uuid)) {
        finalRows.add(CsvExpenseDraft(
          sourceRowNumber: raw.rowNumber,
          deterministicUuid: uuid,
          fecha: raw.fecha,
          comercio: raw.comercio,
          moneda: raw.moneda,
          montoOriginalCentavos: raw.montoCentavos,
          rawCategoria: raw.rawCategoria,
          categoria: raw.categoria,
          items: raw.items,
          rowManualRates: raw.rowManualRates.isEmpty ? null : raw.rowManualRates,
          status: CsvRowStatus.skippedExactDuplicate,
          statusMessage: 'Ya fue importado previamente.',
        ));
        continue;
      }

      // Duplicado probable por ocurrencia (no descarta 2 compras legítimas iguales en el archivo)
      final probSig = buildProbableSignature(
        fecha: raw.fecha,
        montoCentavos: raw.montoCentavos,
        moneda: raw.moneda,
        comercio: raw.comercio,
      );
      final existingCount = existingLocalSignatureCounts[probSig] ?? 0;
      final alreadyFlagged = probableOccurrenceUsed[probSig] ?? 0;
      final isProbableDup = alreadyFlagged < existingCount;
      if (isProbableDup) {
        probableOccurrenceUsed[probSig] = alreadyFlagged + 1;
      }

      // Resolver tasas históricas para la fecha
      final mergedManual = (manualRatesByDate[raw.fecha] ?? const ManualDateRates())
          .mergeWith(raw.rowManualRates);
      DateRatesResolution? resolution;
      CsvRowStatus status = CsvRowStatus.ready;
      String? statusMessage;

      if (rateBook != null) {
        resolution = rateBook.resolveForDate(
          raw.fecha,
          manualRates: mergedManual.isEmpty ? null : mergedManual,
          confirmReferenceRates: confirmReferenceRates,
          confirmManualRates: true,
        );

        if (!resolution.hasAllThreeRates) {
          status = CsvRowStatus.blockedMissingRates;
          statusMessage = 'Faltan tasas para ${raw.fecha} (${resolution.missingMarkets.map((m) => m.name).join(', ')}).';
        } else if (resolution.needsReferenceConfirmation) {
          status = CsvRowStatus.needsReferenceConfirm;
          statusMessage = 'Fin de semana/feriado: requiere confirmar última tasa hábil.';
        }
      }

      if (status == CsvRowStatus.ready && isProbableDup && !includeProbableDuplicates) {
        status = CsvRowStatus.warningProbableDuplicate;
        statusMessage = 'Posible duplicado (misma fecha, monto y comercio en este teléfono).';
      }

      finalRows.add(CsvExpenseDraft(
        sourceRowNumber: raw.rowNumber,
        deterministicUuid: uuid,
        fecha: raw.fecha,
        comercio: raw.comercio,
        moneda: raw.moneda,
        montoOriginalCentavos: raw.montoCentavos,
        rawCategoria: raw.rawCategoria,
        categoria: raw.categoria,
        items: raw.items,
        rowManualRates: raw.rowManualRates.isEmpty ? null : raw.rowManualRates,
        status: status,
        statusMessage: statusMessage,
        ratesResolution: resolution,
      ));
    }

    return CsvParsePreview(
      sourceType: detectedSource,
      delimiter: delimiter,
      detectedDateOrder: dateOrder,
      headers: headers,
      mapping: mapping,
      rows: finalRows,
      unmappedSourceCategories: unmappedCategories,
    );
  }

  /// Construye un UUID determinista estable (`<= 64` caracteres, solo `[a-z0-9_]`, sin `/`).
  static String buildDeterministicUuid(String canonicalKey, int occurrenceIndex) {
    final digest = sha256.convert(utf8.encode('rm_csv_v1|$canonicalKey#$occurrenceIndex')).toString();
    return 'imp_${digest.substring(0, 32)}';
  }

  /// Firma de duplicado probable (fecha + monto + moneda + comercio normalizado).
  static String buildProbableSignature({
    required String fecha,
    required int montoCentavos,
    required String moneda,
    required String comercio,
  }) {
    return '$fecha|$montoCentavos|${moneda.toUpperCase()}|${DatabaseHelper.normalizeCommerce(comercio)}';
  }

  /// Parsea montos regionales (`1.234,56`, `1,234.56`, `-25,50`, `$12.30`, `Bs. 450,00`).
  static double? parseRegionalAmount(String raw) {
    final cleaned = raw
        .trim()
        .replaceAll(RegExp(r'(Bs\.?|USD|VES|EUR|USDT|\$|€|\s)', caseSensitive: false), '');
    if (cleaned.isEmpty) return null;

    final isNegative = cleaned.startsWith('-') || (cleaned.startsWith('(') && cleaned.endsWith(')'));
    var numPart = cleaned.replaceAll(RegExp(r'^[-+(]|[\)]$'), '');
    if (numPart.isEmpty) return null;

    final lastComma = numPart.lastIndexOf(',');
    final lastDot = numPart.lastIndexOf('.');

    if (lastComma >= 0 && lastDot >= 0) {
      if (lastComma > lastDot) {
        // Europeo / VE: 1.234,56
        numPart = numPart.replaceAll('.', '').replaceAll(',', '.');
      } else {
        // US: 1,234.56
        numPart = numPart.replaceAll(',', '');
      }
    } else if (lastComma >= 0) {
      final decimals = numPart.length - lastComma - 1;
      if (decimals <= 2) {
        numPart = numPart.replaceAll(',', '.');
      } else {
        numPart = numPart.replaceAll(',', '');
      }
    }

    final value = double.tryParse(numPart);
    if (value == null || !value.isFinite) return null;
    return isNegative ? -value : value;
  }

  /// Parsea una fecha regional o timestamp a `YYYY-MM-DD` sin pasar por zonas horarias.
  static String? parseDateToIso(String raw, CsvDateOrder order) {
    var s = raw.trim();
    if (s.isEmpty) return null;

    // Eliminar porción de hora si es timestamp (ej. "2026-12-15T14:30:00Z" o "15/12/2026 09:45")
    final spaceIdx = s.indexOf(' ');
    if (spaceIdx > 0) s = s.substring(0, spaceIdx);
    final tIdx = s.indexOf('T');
    if (tIdx > 0) s = s.substring(0, tIdx);

    // Formato ISO directo YYYY-MM-DD o YYYY/MM/DD
    final ymdMatch = RegExp(r'^(\d{4})[-/](\d{1,2})[-/](\d{1,2})$').firstMatch(s);
    if (ymdMatch != null) {
      return _buildValidIso(
        int.parse(ymdMatch.group(1)!),
        int.parse(ymdMatch.group(2)!),
        int.parse(ymdMatch.group(3)!),
      );
    }

    // Formato DD/MM/YYYY, MM/DD/YYYY o con año de 2 dígitos
    final slashMatch = RegExp(r'^(\d{1,2})[-/](\d{1,2})[-/](\d{2,4})$').firstMatch(s);
    if (slashMatch != null) {
      final a = int.parse(slashMatch.group(1)!);
      final b = int.parse(slashMatch.group(2)!);
      var y = int.parse(slashMatch.group(3)!);
      if (y < 100) y += 2000;

      if (order == CsvDateOrder.mdy) {
        return _buildValidIso(y, a, b);
      }
      return _buildValidIso(y, b, a);
    }

    return null;
  }

  static String? _buildValidIso(int year, int month, int day) {
    if (year < 2000 || year > 2100 || month < 1 || month > 12 || day < 1 || day > 31) {
      return null;
    }
    final dt = DateTime.utc(year, month, day);
    if (dt.year != year || dt.month != month || dt.day != day) return null;
    return '${year.toString().padLeft(4, '0')}-${month.toString().padLeft(2, '0')}-${day.toString().padLeft(2, '0')}';
  }

  static CsvDateOrder _detectDateOrder(List<List<dynamic>> rows, int? fechaCol) {
    if (fechaCol == null) return CsvDateOrder.dmy;
    int firstOver12 = 0;
    int secondOver12 = 0;
    int isoMatches = 0;

    final limit = rows.length < 100 ? rows.length : 100;
    for (var i = 0; i < limit; i++) {
      final raw = _cell(rows[i], fechaCol);
      if (raw.isEmpty) continue;
      final token = raw.split(RegExp(r'[ T]')).first;
      if (RegExp(r'^\d{4}[-/]\d{1,2}[-/]\d{1,2}$').hasMatch(token)) {
        isoMatches++;
        continue;
      }
      final m = RegExp(r'^(\d{1,2})[-/](\d{1,2})[-/]\d{2,4}$').firstMatch(token);
      if (m != null) {
        final a = int.parse(m.group(1)!);
        final b = int.parse(m.group(2)!);
        if (a > 12) firstOver12++;
        if (b > 12) secondOver12++;
      }
    }

    if (isoMatches > 0 && firstOver12 == 0 && secondOver12 == 0) {
      return CsvDateOrder.ymd;
    }
    if (secondOver12 > firstOver12) return CsvDateOrder.mdy;
    return CsvDateOrder.dmy;
  }

  static CsvImportSourceType _detectSourceType(List<String> headers) {
    final norm = headers.map(_normHeader).toList();
    if (norm.length >= 5 &&
        norm[0] == 'fecha' &&
        norm[1] == 'comercio' &&
        norm[2] == 'monto' &&
        norm[3] == 'moneda' &&
        norm[4] == 'categoria') {
      return CsvImportSourceType.plantillaRindeMas;
    }
    if (norm.contains('comercio / beneficiario') &&
        norm.contains('moneda original') &&
        norm.contains('total original')) {
      return CsvImportSourceType.exportacionRindeMas;
    }
    return CsvImportSourceType.csvGenerico;
  }

  static CsvColumnMapping _guessColumnMapping(
    List<String> headers,
    CsvImportSourceType source,
  ) {
    final norm = headers.map(_normHeader).toList();

    int? findFirst(List<String> candidates) {
      for (final c in candidates) {
        final idx = norm.indexOf(c);
        if (idx >= 0) return idx;
      }
      for (final c in candidates) {
        final idx = norm.indexWhere((h) => h.contains(c));
        if (idx >= 0) return idx;
      }
      return null;
    }

    if (source == CsvImportSourceType.exportacionRindeMas) {
      return CsvColumnMapping(
        fechaCol: findFirst(['fecha']),
        comercioCol: findFirst(['comercio / beneficiario', 'comercio']),
        montoCol: findFirst(['total original', 'monto']),
        monedaCol: findFirst(['moneda original', 'moneda']),
        categoriaCol: findFirst(['categoria']),
      );
    }

    return CsvColumnMapping(
      fechaCol: findFirst(['fecha', 'date', 'dia', 'time']),
      comercioCol: findFirst(['comercio', 'payee', 'merchant', 'beneficiario', 'descripcion', 'description', 'nota', 'memo']),
      montoCol: findFirst(['monto', 'total original', 'amount', 'total', 'valor', 'importe']),
      monedaCol: findFirst(['moneda', 'currency', 'divisa', 'moneda original']),
      categoriaCol: findFirst(['categoria', 'category']),
      articuloCol: findFirst(['articulo', 'item', 'producto']),
      referenciaCol: findFirst(['referencia', 'ref', 'factura', 'recibo']),
      tipoCol: findFirst(['tipo', 'type', 'clase', 'class']),
      tasaUsdCol: findFirst(['tasa_usd', 'tasa usd', 'tasa bcv', 'tasa']),
      tasaEurCol: findFirst(['tasa_eur', 'tasa eur']),
      tasaUsdtCol: findFirst(['tasa_usdt', 'tasa usdt', 'tasa paralelo']),
      cantidadCol: findFirst(['cantidad', 'qty', 'quantity']),
      precioUnitarioCol: findFirst(['precio_unitario', 'precio unitario', 'unit_price']),
    );
  }

  static String _normHeader(String h) {
    return h
        .trim()
        .toLowerCase()
        .replaceAll('á', 'a')
        .replaceAll('é', 'e')
        .replaceAll('í', 'i')
        .replaceAll('ó', 'o')
        .replaceAll('ú', 'u');
  }

  static bool _isNonExpenseType(String rawTipo) {
    final lower = rawTipo.trim().toLowerCase();
    for (final token in _nonExpenseTokens) {
      if (lower.contains(token)) return true;
    }
    return false;
  }

  static String? _parseCurrency(String raw) {
    final clean = raw.trim().toUpperCase();
    if (clean.isEmpty) return null;
    if (clean == 'BS' || clean == 'BS.' || clean == 'VEF' || clean == 'BOLIVARES') {
      return 'VES';
    }
    if (clean == r'$' || clean == r'US$' || clean == 'DOLARES') {
      return 'USD';
    }
    if (clean == '€' || clean == 'EURO' || clean == 'EUROS') {
      return 'EUR';
    }
    return BackupLimits.normalizeMoneda(clean);
  }

  static String _resolveCategory({
    required String rawCategoria,
    required String comercio,
    required String articulo,
    required Map<String, String> overrides,
    required Set<String> unmappedSink,
  }) {
    if (rawCategoria.isNotEmpty) {
      final override = overrides[rawCategoria];
      if (override != null) {
        return AppConstants.normalizarCategoria(override);
      }
      final norm = AppConstants.normalizarCategoria(rawCategoria);
      final isExplicitOtros = rawCategoria.trim().toLowerCase() == 'otros' ||
          rawCategoria.trim().toLowerCase() == 'other';
      if (norm != 'Otros' || isExplicitOtros) {
        return norm;
      }
      unmappedSink.add(rawCategoria);
    }

    // Fallback: clasificador local determinista sobre artículo o comercio
    final byItem = articulo.isNotEmpty ? CategoryClassifierService.clasificar(articulo) : null;
    if (byItem != null) return AppConstants.normalizarCategoria(byItem);
    final byCommerce = CategoryClassifierService.clasificar(comercio);
    if (byCommerce != null) return AppConstants.normalizarCategoria(byCommerce);
    return 'Otros';
  }

  static String _cell(List<dynamic> row, int? index) {
    if (index == null || index < 0 || index >= row.length) return '';
    return row[index].toString().trim();
  }
}

class _RawParsedExpense {
  final int rowNumber;
  final String fecha;
  final String comercio;
  final String moneda;
  int montoCentavos;
  final String rawCategoria;
  final String categoria;
  final List<CsvDraftItem> items;
  ManualDateRates rowManualRates;
  final CsvRowStatus? terminalStatus;
  final String? terminalMessage;

  _RawParsedExpense({
    required this.rowNumber,
    required this.fecha,
    required this.comercio,
    required this.moneda,
    required this.montoCentavos,
    required this.rawCategoria,
    required this.categoria,
    required this.items,
    required this.rowManualRates,
    this.terminalStatus,
    this.terminalMessage,
  });

  factory _RawParsedExpense.skipped({
    required int rowNumber,
    required CsvRowStatus status,
    required String message,
  }) {
    return _RawParsedExpense(
      rowNumber: rowNumber,
      fecha: '',
      comercio: '',
      moneda: 'USD',
      montoCentavos: 0,
      rawCategoria: '',
      categoria: 'Otros',
      items: const [],
      rowManualRates: const ManualDateRates(),
      terminalStatus: status,
      terminalMessage: message,
    );
  }
}
