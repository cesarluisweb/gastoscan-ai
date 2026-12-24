import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:gastoscan_ai/data/models/gasto_model.dart';
import 'package:gastoscan_ai/services/ai_insight_service.dart';
import 'package:gastoscan_ai/services/feature_discovery_service.dart';

void main() {
  group('FeatureDiscoveryService (AI-13 Fase 2)', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      AiInsightService.resetInFlightStateForTesting();
    });

    test('seedIfNeeded detecta escáner desde rutaFotoLocal, lista de compras y enfriamiento para veteranos', () async {
      final prefs = await SharedPreferences.getInstance();
      final gastos = List.generate(
        20,
        (i) => GastoModel(
          id: i + 1,
          uuid: 'g-$i',
          fecha: '2026-12-01',
          comercio: 'Unicasa',
          moneda: 'USD',
          totalOriginal: 1000,
          totalUsd: 1000,
          categoria: 'Alimentación',
          creadoEn: '2026-12-01T10:00:00',
          rutaFotoLocal: i == 0 ? '/tmp/recibo.jpg' : null,
        ),
      );

      await FeatureDiscoveryService.seedIfNeeded(
        gastos: gastos,
        shoppingItemsCount: 3,
        currentDate: DateTime(2026, 12, 24),
        prefsInstance: prefs,
      );

      final unused = await FeatureDiscoveryService.getUnusedFeatureIds(prefsInstance: prefs);
      expect(unused, [FeatureDiscoveryService.idVoice]);

      // Veterano (>= 20 gastos): enfriamiento de 7 días activo el día 1
      expect(
        await FeatureDiscoveryService.canShowDiscoveryToday(
          currentDate: DateTime(2026, 12, 24),
          prefsInstance: prefs,
        ),
        isFalse,
      );
      expect(
        await FeatureDiscoveryService.canShowDiscoveryToday(
          currentDate: DateTime(2026, 12, 31),
          prefsInstance: prefs,
        ),
        isTrue,
      );
    });

    test('markUsed actualiza buildFeatureMask e invalida firma compuesta de AiInsightService', () async {
      final prefs = await SharedPreferences.getInstance();
      final initialMask = await FeatureDiscoveryService.buildFeatureMask(prefsInstance: prefs);
      expect(initialMask, '');

      await FeatureDiscoveryService.markUsed(
        FeatureDiscoveryService.idScanner,
        prefsInstance: prefs,
      );
      final afterScannerMask = await FeatureDiscoveryService.buildFeatureMask(prefsInstance: prefs);
      expect(afterScannerMask, '100');

      final sigBase = AiInsightService.buildContextSignature(
        expenseSignature: '2026_12_3_6000_abcd',
        featureMask: initialMask,
      );
      final sigAfter = AiInsightService.buildContextSignature(
        expenseSignature: '2026_12_3_6000_abcd',
        featureMask: afterScannerMask,
      );
      expect(sigBase, '2026_12_3_6000_abcd');
      expect(sigAfter, '2026_12_3_6000_abcd_f100');
      expect(sigAfter, isNot(sigBase));
    });

    test('enfriamiento de 7 días bloquea descubrimiento tras mostrarlo y se libera al día 7', () async {
      final prefs = await SharedPreferences.getInstance();
      expect(
        await FeatureDiscoveryService.canShowDiscoveryToday(
          currentDate: DateTime(2026, 12, 10),
          prefsInstance: prefs,
        ),
        isTrue,
      );

      await FeatureDiscoveryService.markDiscoveryShown(
        currentDate: DateTime(2026, 12, 10),
        prefsInstance: prefs,
      );

      expect(
        await FeatureDiscoveryService.canShowDiscoveryToday(
          currentDate: DateTime(2026, 12, 16),
          prefsInstance: prefs,
        ),
        isFalse,
      );
      expect(
        await FeatureDiscoveryService.canShowDiscoveryToday(
          currentDate: DateTime(2026, 12, 17),
          prefsInstance: prefs,
        ),
        isTrue,
      );
    });
  });
}
