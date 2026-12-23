import 'package:flutter_test/flutter_test.dart';
import 'package:gastoscan_ai/domain/radar/price_radar_models.dart';
import 'package:gastoscan_ai/services/price_radar_override_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('PriceRadarOverrideStore', () {
    const store = PriceRadarOverrideStore();

    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('guarda, lee y elimina overrides versionados en SharedPreferences', () async {
      expect(await store.loadOverrides(), isEmpty);

      await store.saveOverride(
        'queso blanco',
        const RadarMeasureOverride.weighedKg(),
      );
      await store.saveOverride(
        'harina pan',
        const RadarMeasureOverride.package(rawQuantity: 900, rawUnit: 'g'),
      );

      final loaded = await store.loadOverrides();
      expect(loaded.length, 2);
      expect(loaded['queso blanco']?.mode, RadarMeasureOverrideMode.weighedKg);
      expect(loaded['harina pan']?.mode, RadarMeasureOverrideMode.package);
      expect(loaded['harina pan']?.rawQuantity, 900);
      expect(loaded['harina pan']?.rawUnit, 'g');

      // Quitar ajuste
      final afterClear = await store.saveOverride('queso blanco', null);
      expect(afterClear.containsKey('queso blanco'), isFalse);
      expect(afterClear.containsKey('harina pan'), isTrue);

      final reloaded = await store.loadOverrides();
      expect(reloaded.length, 1);
      expect(reloaded.containsKey('harina pan'), isTrue);
    });

    test('tolera JSON corrupto en SharedPreferences sin lanzar excepcion', () async {
      SharedPreferences.setMockInitialValues({
        PriceRadarOverrideStore.prefsKey: '{corrupto_json',
      });

      final loaded = await store.loadOverrides();
      expect(loaded, isEmpty);
    });
  });
}
