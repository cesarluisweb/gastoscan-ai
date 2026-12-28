import 'package:flutter_test/flutter_test.dart';
import 'package:gastoscan_ai/domain/radar/price_radar_engine.dart';
import 'package:gastoscan_ai/domain/radar/price_radar_models.dart';

PriceRadarEntry _entry({
  int gastoId = 1,
  required String descripcion,
  String comercio = 'Automercado Plaza',
  String comercioNorm = 'automercadoplaza',
  required int ageDays,
  double cantidad = 1.0,
  required double unitPriceUsd,
}) {
  return PriceRadarEntry(
    gastoId: gastoId,
    descripcion: descripcion,
    descripcionNorm: PriceRadarEngine.normalizeSearchText(descripcion),
    baseKey: PriceRadarEngine.extractBaseProductKey(descripcion),
    comercio: comercio,
    comercioNorm: comercioNorm,
    fecha: '2026-12-20',
    ageDays: ageDays,
    cantidad: cantidad,
    unitPriceUsd: unitPriceUsd,
    measure: PriceRadarEngine.parsePackageMeasure(descripcion),
  );
}

void main() {
  group('PriceRadarEngine.parsePackageMeasure', () {
    test('extrae masa en kg y g con punto y coma decimal', () {
      final mKg = PriceRadarEngine.parsePackageMeasure('Harina PAN 1kg');
      expect(mKg, isNotNull);
      expect(mKg!.kind, RadarUnitKind.mass);
      expect(mKg.normalizedQuantity, closeTo(1.0, 0.0001));
      expect(mKg.unitSuffix, '/kg');

      final mGr = PriceRadarEngine.parsePackageMeasure('Arroz Mary 900g');
      expect(mGr, isNotNull);
      expect(mGr!.kind, RadarUnitKind.mass);
      expect(mGr.normalizedQuantity, closeTo(0.9, 0.0001));

      final mDec = PriceRadarEngine.parsePackageMeasure('Azucar Montalban 1,5 kg');
      expect(mDec, isNotNull);
      expect(mDec!.normalizedQuantity, closeTo(1.5, 0.0001));
    });

    test('extrae volumen en L, lt, ml y cc incluyendo multipacks', () {
      final mL = PriceRadarEngine.parsePackageMeasure('Aceite Mazeite 1L');
      expect(mL, isNotNull);
      expect(mL!.kind, RadarUnitKind.volume);
      expect(mL.normalizedQuantity, closeTo(1.0, 0.0001));
      expect(mL.unitSuffix, '/L');

      final mMl = PriceRadarEngine.parsePackageMeasure('Aceite Mazeite 500ml');
      expect(mMl, isNotNull);
      expect(mMl!.normalizedQuantity, closeTo(0.5, 0.0001));

      final mCc = PriceRadarEngine.parsePackageMeasure('Jugo Yukery 750cc');
      expect(mCc, isNotNull);
      expect(mCc!.normalizedQuantity, closeTo(0.75, 0.0001));

      final mMulti = PriceRadarEngine.parsePackageMeasure('Refresco 6x355ml');
      expect(mMulti, isNotNull);
      expect(mMulti!.kind, RadarUnitKind.volume);
      expect(mMulti.normalizedQuantity, closeTo(2.13, 0.001));
      expect(mMulti.displayLabel, '6×355 ml');
    });

    test('detecta prefijo POS de balanza KG sin adivinar en items sin unidad', () {
      final weighed = PriceRadarEngine.parsePackageMeasure('IUM: KG TOMATE (E)');
      expect(weighed, isNotNull);
      expect(weighed!.kind, RadarUnitKind.mass);
      expect(weighed.normalizedQuantity, 1.0);
      expect(weighed.isWeighedPos, isTrue);

      final plain = PriceRadarEngine.parsePackageMeasure('Huevos carton');
      expect(plain, isNull);
    });
  });

  group('PriceRadarEngine agrupacion, mejor precio y orden', () {
    test('agrupa envases distintos por nombre base y activa Por kg por defecto', () {
      final entries = [
        _entry(
          gastoId: 10,
          descripcion: 'Harina PAN 1kg',
          comercio: 'Excelsior Gama',
          comercioNorm: 'excelsiorgama',
          ageDays: 2,
          unitPriceUsd: 1.35,
        ),
        _entry(
          gastoId: 9,
          descripcion: 'Harina PAN 500g',
          comercio: 'Farmatodo',
          comercioNorm: 'farmatodo',
          ageDays: 6,
          unitPriceUsd: 0.85, // $1.70/kg
        ),
        _entry(
          gastoId: 8,
          descripcion: 'Harina PAN 1kg',
          comercio: 'Automercado Plaza',
          comercioNorm: 'automercadoplaza',
          ageDays: 14,
          unitPriceUsd: 1.25, // $1.25/kg -> mejor por kg en 0..30d
        ),
        _entry(
          gastoId: 5,
          descripcion: 'Harina PAN 1kg',
          comercio: 'Unicasa',
          comercioNorm: 'unicasa',
          ageDays: 45,
          unitPriceUsd: 1.10, // > 30 dias: no desplaza al mejor de 0..30d
        ),
      ];

      final groups = PriceRadarEngine.buildProductGroups(entries, windowDays: 60);
      expect(groups.length, 1);
      final harina = groups.first;

      expect(harina.baseKey, 'harina pan');
      expect(harina.unitKind, RadarUnitKind.mass);
      expect(harina.hasMixedSizes, isTrue);
      expect(harina.defaultSortMode, RadarSortMode.perUnit);

      // Mejor por unidad de envase en 0..30d: 500g ($0.85)
      expect(harina.bestByUnitPrice.gastoId, 9);
      // Mejor normalizado por kg en 0..30d: Automercado Plaza ($1.25/kg)
      expect(harina.bestByNormalizedPrice.gastoId, 8);
      expect(harina.bestByNormalizedPrice.normalizedPriceUsd, closeTo(1.25, 0.001));

      // Variacion temporal: ultima ($1.35/kg) vs anterior ($1.70/kg) => bajo -$0.35/kg
      expect(harina.temporalVariation, isNotNull);
      expect(harina.temporalVariation!.isIncrease, isFalse);
      expect(harina.temporalVariation!.absDiffUsd, closeTo(0.35, 0.001));

      final sortedByKg = PriceRadarEngine.sortEntries(
        harina.entries,
        RadarSortMode.perUnit,
        harina.unitKind,
      );
      expect(sortedByKg.first.gastoId, 5); // $1.10/kg
      expect(sortedByKg.last.gastoId, 9); // $1.70/kg
    });

    test('usa referencia 31..60 dias si no existen compras en 0..30 dias', () {
      final entries = [
        _entry(
          gastoId: 2,
          descripcion: 'Aceite Mazeite 1L',
          comercio: 'Unicasa',
          comercioNorm: 'unicasa',
          ageDays: 42,
          unitPriceUsd: 2.90,
        ),
      ];

      final groups60 = PriceRadarEngine.buildProductGroups(entries, windowDays: 60);
      expect(groups60.length, 1);
      expect(groups60.first.bestByNormalizedPrice.ageDays, 42);

      final groups30 = PriceRadarEngine.buildProductGroups(entries, windowDays: 30);
      expect(groups30, isEmpty);
    });

    test('filtra por consulta insensible a tildes y mayusculas', () {
      final entries = [
        _entry(
          gastoId: 1,
          descripcion: 'Café Fama de América 500g',
          comercio: 'Farmatodo',
          comercioNorm: 'farmatodo',
          ageDays: 3,
          unitPriceUsd: 5.40,
        ),
        _entry(
          gastoId: 2,
          descripcion: 'Huevos cartón',
          comercio: 'Unicasa',
          comercioNorm: 'unicasa',
          ageDays: 4,
          unitPriceUsd: 4.50,
        ),
      ];

      final res = PriceRadarEngine.buildProductGroups(
        entries,
        windowDays: 60,
        query: 'cafe america',
      );
      expect(res.length, 1);
      expect(res.first.baseKey, contains('cafe'));
    });
  });

  group('RADAR-02: overrides manuales, precedencia y fix pesados', () {
    test('Pesado (/kg) usa normalizedQuantity=1.0 sobre cantidades decimales', () {
      final entries = [
        _entry(
          gastoId: 1,
          descripcion: 'Queso blanco',
          comercio: 'Automercado Plaza',
          comercioNorm: 'automercadoplaza',
          ageDays: 3,
          cantidad: 0.45,
          unitPriceUsd: 7.50,
        ),
        _entry(
          gastoId: 2,
          descripcion: 'Queso blanco',
          comercio: 'Excelsior Gama',
          comercioNorm: 'excelsiorgama',
          ageDays: 9,
          cantidad: 0.62,
          unitPriceUsd: 8.20,
        ),
      ];

      final groups = PriceRadarEngine.buildProductGroups(
        entries,
        windowDays: 60,
        measureOverrides: const {
          'queso blanco': RadarMeasureOverride.weighedKg(),
        },
      );
      expect(groups.length, 1);
      final queso = groups.first;
      expect(queso.unitKind, RadarUnitKind.mass);
      expect(queso.allWeighed, isTrue);
      expect(queso.hasFractionalQuantity, isTrue);
      expect(queso.defaultSortMode, RadarSortMode.perUnit);
      expect(queso.usesNormalizedDisplay(RadarSortMode.lowestPrice), isTrue);
      expect(queso.bestValueForSort(RadarSortMode.lowestPrice), closeTo(7.50, 0.001));
      expect(queso.entries.every((e) => e.measureFromOverride), isTrue);
    });

    test('precedencia: lo explicito en la descripcion siempre gana sobre el override', () {
      final entries = [
        _entry(
          gastoId: 11,
          descripcion: 'Harina PAN',
          comercio: 'Farmatodo',
          comercioNorm: 'farmatodo',
          ageDays: 2,
          unitPriceUsd: 1.20,
        ),
        _entry(
          gastoId: 12,
          descripcion: 'Harina PAN 1kg',
          comercio: 'Automercado Plaza',
          comercioNorm: 'automercadoplaza',
          ageDays: 8,
          unitPriceUsd: 1.25,
        ),
      ];

      final groups = PriceRadarEngine.buildProductGroups(
        entries,
        windowDays: 60,
        measureOverrides: const {
          'harina pan': RadarMeasureOverride.package(rawQuantity: 900, rawUnit: 'g'),
        },
      );
      expect(groups.length, 1);
      final harina = groups.first;
      expect(harina.entriesWithoutExplicitMeasure, 1);
      expect(harina.hasMixedSizes, isTrue);

      final sinMedida = harina.entries.firstWhere((e) => e.gastoId == 11);
      final explicita = harina.entries.firstWhere((e) => e.gastoId == 12);

      // Sin medida adopta 900 g ($1.20 / 0.9 = $1.333/kg)
      expect(sinMedida.measureFromOverride, isTrue);
      expect(sinMedida.measure!.normalizedQuantity, closeTo(0.9, 0.0001));
      expect(sinMedida.normalizedPriceUsd, closeTo(1.333, 0.01));

      // Explicita conserva 1 kg intacto ($1.25/kg)
      expect(explicita.measureFromOverride, isFalse);
      expect(explicita.measure!.normalizedQuantity, closeTo(1.0, 0.0001));
      expect(explicita.normalizedPriceUsd, closeTo(1.25, 0.001));
    });

    test('producto 100% pesado por prefijo POS KG abre en Por kg sin /ud', () {
      final entries = [
        _entry(
          gastoId: 21,
          descripcion: 'KG Tomate',
          comercio: 'Automercado Plaza',
          comercioNorm: 'automercadoplaza',
          ageDays: 1,
          cantidad: 0.85,
          unitPriceUsd: 1.80,
        ),
        _entry(
          gastoId: 22,
          descripcion: 'KG Tomate',
          comercio: 'Unicasa',
          comercioNorm: 'unicasa',
          ageDays: 10,
          cantidad: 1.10,
          unitPriceUsd: 2.20,
        ),
      ];

      final groups = PriceRadarEngine.buildProductGroups(entries, windowDays: 60);
      expect(groups.length, 1);
      final tomate = groups.first;
      expect(tomate.allWeighed, isTrue);
      expect(tomate.defaultSortMode, RadarSortMode.perUnit);
      expect(tomate.usesNormalizedDisplay(RadarSortMode.lowestPrice), isTrue);
      expect(tomate.canEditManualMeasure, isFalse);
    });
  });

  group('RADAR-03: findBestMatchForShoppingItem', () {
    test('encuentra coincidencia exacta y parcial por tokens sin falsos positivos', () {
      final entries = [
        _entry(
          gastoId: 1,
          descripcion: 'Harina PAN 1kg',
          comercio: 'Automercado Plaza',
          comercioNorm: 'automercadoplaza',
          ageDays: 4,
          unitPriceUsd: 1.25,
        ),
        _entry(
          gastoId: 2,
          descripcion: 'Aceite Mazeite 1L',
          comercio: 'Farmatodo',
          comercioNorm: 'farmatodo',
          ageDays: 6,
          unitPriceUsd: 3.10,
        ),
      ];
      final groups = PriceRadarEngine.buildProductGroups(entries, windowDays: 60);

      // Coincidencia exacta sin medida
      final exact = PriceRadarEngine.findBestMatchForShoppingItem('Harina Pan', groups);
      expect(exact?.baseKey, 'harina pan');

      // Coincidencia parcial por token
      final partial = PriceRadarEngine.findBestMatchForShoppingItem('Aceite', groups);
      expect(partial?.baseKey, 'aceite mazeite');

      // Sin coincidencia -> null
      final miss = PriceRadarEngine.findBestMatchForShoppingItem('Detergente liquido', groups);
      expect(miss, isNull);
    });
  });

  group('Ventana Todo: escalera 3 pasos, Ultima referencia y variacion', () {
    test('escalera 3 pasos: compra de 45 d vence a compra barata de 250 d', () {
      final entries = [
        _entry(
          gastoId: 301,
          descripcion: 'Cafe Molido 500g',
          comercio: 'Excelsior Gama',
          comercioNorm: 'excelsiorgama',
          ageDays: 45,
          unitPriceUsd: 4.20,
        ),
        _entry(
          gastoId: 302,
          descripcion: 'Cafe Molido 500g',
          comercio: 'Bodegon Express',
          comercioNorm: 'bodegonexpress',
          ageDays: 250,
          unitPriceUsd: 2.50,
        ),
      ];

      final groups = PriceRadarEngine.buildProductGroups(
        entries,
        windowDays: PriceRadarEngine.allTimeWindowDays,
      );
      expect(groups.length, 1);
      final cafe = groups.first;
      expect(cafe.hasRecentBestPrice, isTrue);
      expect(cafe.bestByUnitPrice.gastoId, 301);
      expect(cafe.bestByNormalizedPrice.gastoId, 301);
      // Brecha > 60 d entre compras: sin variacion reciente
      expect(cafe.temporalVariation, isNull);
    });

    test('solo compras > 60 d: hasRecentBestPrice=false, usa la mas reciente y abre en Recientes', () {
      final entries = [
        _entry(
          gastoId: 501,
          descripcion: 'Detergente Liquido 2L',
          comercio: 'Farmatodo',
          comercioNorm: 'farmatodo',
          ageDays: 240,
          unitPriceUsd: 8.90,
        ),
        _entry(
          gastoId: 502,
          descripcion: 'Detergente Liquido 2L',
          comercio: 'Gama Plus',
          comercioNorm: 'gamaplus',
          ageDays: 410,
          unitPriceUsd: 7.20,
        ),
      ];

      final groups = PriceRadarEngine.buildProductGroups(
        entries,
        windowDays: PriceRadarEngine.allTimeWindowDays,
      );
      expect(groups.length, 1);
      final det = groups.first;
      expect(det.hasRecentBestPrice, isFalse);
      expect(det.latestEntry.gastoId, 501);
      expect(det.bestByUnitPrice.gastoId, 501);
      expect(det.bestByNormalizedPrice.gastoId, 501);
      expect(det.defaultSortMode, RadarSortMode.recent);
      expect(det.temporalVariation, isNull);
      expect(PriceRadarEngine.recentChanges(groups), isEmpty);
    });

    test('brecha temporal (5 d vs 280 d) no contamina Cambios recientes', () {
      final entries = [
        _entry(
          gastoId: 401,
          descripcion: 'Filtro de agua',
          comercio: 'EPA',
          comercioNorm: 'epa',
          ageDays: 5,
          unitPriceUsd: 14.50,
        ),
        _entry(
          gastoId: 402,
          descripcion: 'Filtro de agua',
          comercio: 'EPA',
          comercioNorm: 'epa',
          ageDays: 280,
          unitPriceUsd: 9.00,
        ),
      ];

      final groups = PriceRadarEngine.buildProductGroups(
        entries,
        windowDays: PriceRadarEngine.allTimeWindowDays,
      );
      expect(groups.length, 1);
      expect(groups.first.hasRecentBestPrice, isTrue);
      expect(groups.first.bestByUnitPrice.gastoId, 401);
      expect(groups.first.temporalVariation, isNull);
      expect(PriceRadarEngine.recentChanges(groups), isEmpty);
    });

    test('en ventana Todo ordena por compra mas reciente y no por frecuencia', () {
      final entries = [
        _entry(
          gastoId: 1,
          descripcion: 'Harina PAN 1kg',
          ageDays: 20,
          unitPriceUsd: 1.20,
        ),
        _entry(
          gastoId: 2,
          descripcion: 'Harina PAN 1kg',
          ageDays: 30,
          unitPriceUsd: 1.15,
        ),
        _entry(
          gastoId: 3,
          descripcion: 'Harina PAN 1kg',
          ageDays: 40,
          unitPriceUsd: 1.10,
        ),
        _entry(
          gastoId: 4,
          descripcion: 'Filtro de agua',
          ageDays: 2,
          unitPriceUsd: 14.00,
        ),
      ];

      final groups60 = PriceRadarEngine.buildProductGroups(entries, windowDays: 60);
      expect(groups60.first.baseKey, 'harina pan');

      final groupsAll = PriceRadarEngine.buildProductGroups(
        entries,
        windowDays: PriceRadarEngine.allTimeWindowDays,
      );
      expect(groupsAll.first.baseKey, 'filtro de agua');
    });
  });
}
