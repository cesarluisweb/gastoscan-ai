import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gastoscan_ai/domain/backup/csv_import_models.dart';
import 'package:gastoscan_ai/domain/backup/historical_rate_book.dart';
import 'package:gastoscan_ai/services/csv_import_service.dart';
import 'package:gastoscan_ai/services/historical_rate_book_loader.dart';
import 'package:gastoscan_ai/ui/screens/csv_import_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeRateBookLoader extends HistoricalRateBookLoader {
  final HistoricalRateBook book;
  const _FakeRateBookLoader(this.book);

  @override
  Future<HistoricalRateBook> load({bool needsTodayLiveRates = false}) async => book;
}

class _FakeCsvImportService extends Fake implements CsvImportService {
  CsvImportUndoRecord? undoRecord;
  int lastImportedCount = 0;
  bool undoCalled = false;

  @override
  Future<({Set<String> uuids, Map<String, int> signatureCounts})> loadLocalDuplicateIndex() async {
    return (uuids: const <String>{}, signatureCounts: const <String, int>{});
  }

  @override
  Future<CsvImportUndoRecord?> readUndoRecord() async => undoRecord;

  @override
  Future<CsvImportBatchResult> importDraftsInBatches({
    required List<CsvExpenseDraft> drafts,
    required String sourceName,
    bool Function()? shouldCancel,
    void Function(int processed, int total)? onProgress,
  }) async {
    final importables = drafts.where((d) => d.isImportable).toList();
    lastImportedCount = importables.length;
    undoRecord = CsvImportUndoRecord(
      batchId: 'batch-1',
      importedAtIso: '2026-12-22T15:00:00Z',
      sourceName: sourceName,
      uuids: importables.map((d) => d.deterministicUuid).toList(),
    );
    return CsvImportBatchResult(
      batchId: 'batch-1',
      insertedCount: importables.length,
      skippedExistingUuidCount: 0,
      skippedNonImportableCount: drafts.length - importables.length,
      cancelled: false,
    );
  }

  @override
  Future<CsvUndoResult> undoLastImport() async {
    undoCalled = true;
    final count = undoRecord?.uuids.length ?? 0;
    undoRecord = null;
    return CsvUndoResult(
      softDeletedCount: count,
      skippedEditedCount: 0,
      notFoundCount: 0,
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  final fakeBook = HistoricalRateBook.fromMaps(
    usdByDate: const {'2024-06-14': 36.45, '2026-12-15': 45.00},
    eurByDate: const {'2024-06-14': 39.10, '2026-12-15': 48.60},
    usdtByDate: const {'2024-06-14': 40.50, '2026-12-15': 51.00},
  );

  group('CsvImportScreen Widget Tests', () {
    testWidgets('renderiza en 360 dp, comparte plantilla, confirma fin de semana, importa y deshace', (tester) async {
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final fakeService = _FakeCsvImportService();
      String? sharedTemplate;
      bool reloaded = false;
      bool synced = false;

      // 1 fila día hábil (2026-12-15) + 1 fila sábado (2024-06-15 -> requiere confirmar tasa hábil)
      final sampleBytes = Uint8List.fromList(utf8.encode('''
fecha,comercio,monto,moneda,categoria
2026-12-15,Farmatodo,15.00,USD,Salud
2024-06-15,Panadería,450.00,VES,Alimentación
'''));

      await tester.pumpWidget(
        MaterialApp(
          home: CsvImportScreen(
            importService: fakeService,
            rateLoader: _FakeRateBookLoader(fakeBook),
            isGoogleUserOverride: true,
            shareTemplate: (content, _) async {
              sharedTemplate = content;
            },
            pickCsvFile: () async => (name: 'gastos.csv', bytes: sampleBytes),
            onImportCompleted: () async {
              reloaded = true;
            },
            onSyncNow: () async {
              synced = true;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Descargar plantilla oficial
      await tester.tap(find.byKey(const Key('csv_template_btn')));
      await tester.pumpAndSettle();
      expect(sharedTemplate, isNotNull);
      expect(sharedTemplate!, contains('fecha,comercio,monto'));

      // 2. Seleccionar CSV -> abre vista previa con 1 lista y 1 fin de semana por confirmar
      await tester.tap(find.byKey(const Key('csv_pick_btn')));
      await tester.pumpAndSettle();

      expect(find.text('Vista previa CSV'), findsOneWidget);
      expect(find.byKey(const Key('csv_confirm_ref_btn')), findsOneWidget);

      // Confirmar tasa hábil anterior -> ahora las 2 filas están listas
      await tester.ensureVisible(find.byKey(const Key('csv_confirm_ref_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('csv_confirm_ref_btn')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('csv_confirm_ref_btn')), findsNothing);
      expect(find.text('Importar 2 gastos'), findsOneWidget);

      // 3. Importar
      await tester.ensureVisible(find.byKey(const Key('csv_confirm_import_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('csv_confirm_import_btn')));
      await tester.pumpAndSettle();

      expect(reloaded, isTrue);
      expect(fakeService.lastImportedCount, equals(2));
      expect(find.text('2 gastos importados'), findsOneWidget);

      // 4. Sincronizar ahora vuelve al inicio donde ya aparece Deshacer última importación
      await tester.tap(find.byKey(const Key('csv_sync_now_btn')));
      await tester.pumpAndSettle();
      expect(synced, isTrue);
      expect(find.byKey(const Key('csv_undo_btn')), findsOneWidget);

      // Esperar a que desaparezca el SnackBar inferior antes de pulsar el botón inferior
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();

      // 5. Deshacer última importación
      await tester.ensureVisible(find.byKey(const Key('csv_undo_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('csv_undo_btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Deshacer'));
      await tester.pumpAndSettle();

      expect(fakeService.undoCalled, isTrue);
    });
  });
}
