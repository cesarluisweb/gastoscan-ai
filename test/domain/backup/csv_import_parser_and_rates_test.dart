import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:gastoscan_ai/data/models/gasto_model.dart';
import 'package:gastoscan_ai/domain/backup/csv_import_models.dart';
import 'package:gastoscan_ai/domain/backup/csv_import_parser.dart';
import 'package:gastoscan_ai/domain/backup/historical_rate_book.dart';
import 'package:gastoscan_ai/services/export_service.dart';

void main() {
  final sampleBook = HistoricalRateBook.fromMaps(
    usdByDate: const {
      '2024-06-14': 36.45, // viernes
      '2026-12-15': 45.00,
      '2026-12-16': 45.20,
    },
    eurByDate: const {
      '2024-06-14': 39.10,
      '2026-12-15': 48.60,
      '2026-12-16': 48.80,
    },
    usdtByDate: const {
      '2024-06-14': 40.50,
      '2026-12-15': 51.00,
      '2026-12-16': 51.50,
    },
    todayIso: '2026-12-22',
    todayUsd: 46.00,
    todayEur: 49.50,
    todayUsdt: 52.00,
  );

  group('CsvImportParser regional y detección', () {
    test('decodifica UTF-8 con BOM y fallback Latin-1, delimitador ; y montos 1.234,56', () {
      final latinBytes = Uint8List.fromList(
        latin1.encode('fecha;comercio;monto;moneda;categoria\n15/12/2026;Panadería José;1.234,56;VES;Comida\n'),
      );
      final text = CsvImportParser.decodeCsvBytes(latinBytes);
      expect(CsvImportParser.detectDelimiter(text), equals(';'));

      final preview = CsvImportParser.parse(
        csvText: text,
        rateBook: sampleBook,
      );
      expect(preview.sourceType, equals(CsvImportSourceType.plantillaRindeMas));
      expect(preview.detectedDateOrder, equals(CsvDateOrder.dmy));
      expect(preview.rows, hasLength(1));
      final row = preview.rows.single;
      expect(row.fecha, equals('2026-12-15'));
      expect(row.comercio, equals('Panadería José'));
      expect(row.montoOriginalCentavos, equals(123456));
      expect(row.moneda, equals('VES'));
      expect(row.categoria, equals('Alimentación'));
      expect(row.status, equals(CsvRowStatus.ready));
    });

    test('plantilla oficial agrupa artículos por referencia y genera UUID válido <= 64 sin /', () {
      final template = CsvImportParser.generateOfficialTemplateCsv(
        referenceDate: DateTime(2026, 12, 16),
      );
      final preview = CsvImportParser.parse(
        csvText: template,
        rateBook: sampleBook,
      );

      expect(preview.sourceType, equals(CsvImportSourceType.plantillaRindeMas));
      // 2 filas FAC-001 agrupadas + 1 fila Panadería = 2 gastos
      expect(preview.rows, hasLength(2));
      final farmatodo = preview.rows.first;
      expect(farmatodo.comercio, equals('Farmatodo'));
      expect(farmatodo.montoOriginalCentavos, equals(2000)); // 15.50 + 4.50
      expect(farmatodo.items, hasLength(2));
      expect(farmatodo.deterministicUuid.length, lessThanOrEqualTo(64));
      expect(farmatodo.deterministicUuid.contains('/'), isFalse);
    });

    test('exportación CSV actual de ExportService es reimportable best-effort', () {
      final csv = ExportService.generateCsvData([
        GastoModel(
          id: 1,
          uuid: 'u-exp-1',
          fecha: '2026-12-15',
          comercio: 'Automercado Plaza',
          moneda: 'USD',
          totalOriginal: 2550,
          totalUsd: 2550,
          tasaCambio: 45.0,
          categoria: 'Alimentación',
          creadoEn: '2026-12-15T10:00:00Z',
        ),
      ]);

      final preview = CsvImportParser.parse(
        csvText: csv,
        rateBook: sampleBook,
      );
      expect(preview.sourceType, equals(CsvImportSourceType.exportacionRindeMas));
      expect(preview.readyCount, equals(1));
      expect(preview.rows.single.montoOriginalCentavos, equals(2550));
    });

    test('excluye ingresos/transferencias, acepta egresos negativos externos y respeta ocurrencias duplicadas', () {
      const csv = '''
Date,Payee,Amount,Currency,Category,Type
12/15/2026,Café Central,-3.50,USD,Alimentación,Gasto
12/15/2026,Café Central,-3.50,USD,Alimentación,Gasto
12/15/2026,Nómina,500.00,USD,Otros,Ingreso
12/15/2026,Banco,100.00,USD,Otros,Transferencia
''';

      // Dos compras idénticas en el mismo archivo -> 2 UUIDs distintos, ambas listas
      final preview = CsvImportParser.parse(
        csvText: csv,
        rateBook: sampleBook,
      );
      expect(preview.detectedDateOrder, equals(CsvDateOrder.mdy));
      expect(preview.readyCount, equals(2));
      expect(preview.nonExpenseCount, equals(2));
      expect(
        preview.rows[0].deterministicUuid,
        isNot(equals(preview.rows[1].deterministicUuid)),
      );

      // Si en BD ya existe 1 café igual ese día, solo se marca 1 como duplicado probable y el 2º queda ready
      final sig = CsvImportParser.buildProbableSignature(
        fecha: '2026-12-15',
        montoCentavos: 350,
        moneda: 'USD',
        comercio: 'Café Central',
      );
      final withOneLocal = CsvImportParser.parse(
        csvText: csv,
        rateBook: sampleBook,
        existingLocalSignatureCounts: {sig: 1},
      );
      expect(withOneLocal.probableDuplicateCount, equals(1));
      expect(withOneLocal.readyCount, equals(1));
    });
  });

  group('HistoricalRateBook', () {
    test('fin de semana exige confirmación explícita de tasa de referencia', () {
      // 2024-06-15 es sábado -> retrocede al viernes 2024-06-14
      final unconfirmed = sampleBook.resolveForDate('2024-06-15', confirmReferenceRates: false);
      expect(unconfirmed.hasAllThreeRates, isTrue);
      expect(unconfirmed.usesReferenceRate, isTrue);
      expect(unconfirmed.needsReferenceConfirmation, isTrue);
      expect(unconfirmed.isReadyForTuple, isFalse);

      final confirmed = sampleBook.resolveForDate('2024-06-15', confirmReferenceRates: true);
      expect(confirmed.isReadyForTuple, isTrue);
      expect(confirmed.usdQuote!.fechaEfectiva, equals('2024-06-14'));
    });

    test('fecha anterior a 2023-01-03 bloquea con missingMarkets y nunca usa tasa de hoy', () {
      final res = sampleBook.resolveForDate('2022-11-10');
      expect(res.hasAllThreeRates, isFalse);
      expect(res.missingMarkets, hasLength(3));

      // Con solo 1 tasa manual sigue bloqueado hasta completar las 3
      final partial = sampleBook.resolveForDate(
        '2022-11-10',
        manualRates: const ManualDateRates(usd: 9.5),
      );
      expect(partial.hasAllThreeRates, isFalse);
      expect(partial.missingMarkets, hasLength(2));

      // Con las 3 tasas manuales queda listo para ExpenseTuple
      final complete = sampleBook.resolveForDate(
        '2022-11-10',
        manualRates: const ManualDateRates(usd: 9.5, eur: 10.2, usdt: 11.0),
      );
      expect(complete.isReadyForTuple, isTrue);
    });

    test('hoy usa tasas en vivo exactas sin requerir confirmación de referencia', () {
      final today = sampleBook.resolveForDate('2026-12-22');
      expect(today.isReadyForTuple, isTrue);
      expect(today.usesReferenceRate, isFalse);
      expect(today.usdQuote!.valor, equals(46.00));
    });
  });
}
