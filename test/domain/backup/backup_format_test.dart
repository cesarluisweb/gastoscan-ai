import 'package:flutter_test/flutter_test.dart';
import 'package:gastoscan_ai/domain/backup/backup_format.dart';

void main() {
  group('BackupManifest', () {
    test('parsea manifiesto v1 válido', () {
      final manifest = BackupManifest.fromJson({
        'formato': kBackupFormatId,
        'version_formato': 1,
        'esquema_sqlite': 20,
        'app_version': '1.6.0+774',
        'exportado_en': '2026-12-21T23:55:00Z',
        'conteos': {'gastos': 5, 'items': 12, 'fotos': 2},
        'datos_sha256': 'a' * 64,
      });

      expect(manifest.versionFormato, equals(1));
      expect(manifest.esquemaSqlite, equals(20));
      expect(manifest.conteos['gastos'], equals(5));
    });

    test('rechaza versión futura con mensaje seguro', () {
      expect(
        () => BackupManifest.fromJson({
          'formato': kBackupFormatId,
          'version_formato': 99,
          'esquema_sqlite': 25,
          'app_version': '9.0.0+999',
          'exportado_en': '2030-01-01T00:00:00Z',
          'conteos': {'gastos': 1},
          'datos_sha256': 'a' * 64,
        }),
        throwsA(
          isA<BackupFormatException>().having(
            (e) => e.code,
            'code',
            equals('unsupported_future_version'),
          ),
        ),
      );
    });
  });

  group('BackupDocument.fromJson', () {
    Map<String, dynamic> validGasto({
      String uuid = 'gasto-1',
      double tasaCambio = 45.5,
      String categoria = 'Alimentación',
      String? eliminadoEn,
      String? foto,
      String? fotoSha256,
    }) {
      return {
        'uuid': uuid,
        'fecha': '2026-12-20',
        'comercio': 'Farmatodo',
        'moneda': 'USD',
        'total_original': 1500,
        'total_usd': 1500,
        'tasa_cambio': tasaCambio,
        'categoria': categoria,
        'creado_en': '2026-12-20T12:00:00Z',
        if (eliminadoEn != null) 'eliminado_en': eliminadoEn,
        if (foto != null) 'foto': foto,
        if (fotoSha256 != null) 'foto_sha256': fotoSha256,
        'items': const [],
      };
    }

    test('acepta tasa_cambio=1.0 heredada y normaliza categorías', () {
      final doc = BackupDocument.fromJson({
        'esquema_sqlite': 20,
        'gastos': [validGasto(tasaCambio: 1.0, categoria: 'Comida')],
        'presupuestos_mensuales': [
          {
            'anio': 2026,
            'mes': 12,
            'presupuesto_general': 300.0,
            'meta_ahorro': 50.0,
            'moneda': 'USD',
            'categorias': {
              'Comida': 100.0,
              'Alimentación': 50.0,
            },
          },
        ],
      });

      expect(doc.gastos.single.tasaCambio, equals(1.0));
      expect(doc.gastos.single.categoria, equals('Alimentación'));
      expect(doc.presupuestos.single.categorias['Alimentación'], equals(150.0));
      expect(doc.remappedCategoriesCount, equals(2));
    });

    test('ignora filas con eliminado_en inyectado y registra advertencia', () {
      final doc = BackupDocument.fromJson({
        'esquema_sqlite': 20,
        'gastos': [
          validGasto(uuid: 'activo-1'),
          validGasto(uuid: 'borrado-1', eliminadoEn: '2026-12-20T15:00:00Z'),
        ],
      });

      expect(doc.gastos.map((g) => g.uuid), equals(['activo-1']));
      expect(doc.warnings, isNotEmpty);
    });

    test('rechaza uuids duplicados, rutas con ../ y hashes de foto inválidos', () {
      expect(
        () => BackupDocument.fromJson({
          'esquema_sqlite': 20,
          'gastos': [validGasto(uuid: 'dup-1'), validGasto(uuid: 'dup-1')],
        }),
        throwsA(isA<BackupFormatException>().having((e) => e.code, 'code', equals('duplicate_uuid'))),
      );

      expect(
        () => BackupDocument.fromJson({
          'esquema_sqlite': 20,
          'gastos': [validGasto(uuid: '../evil')],
        }),
        throwsA(isA<BackupFormatException>().having((e) => e.code, 'code', equals('invalid_uuid'))),
      );

      expect(
        () => BackupDocument.fromJson({
          'esquema_sqlite': 20,
          'gastos': [
            validGasto(
              uuid: 'gasto-1',
              foto: 'fotos/otro-uuid.jpg',
              fotoSha256: 'a' * 64,
            ),
          ],
        }),
        throwsA(isA<BackupFormatException>().having((e) => e.code, 'code', equals('invalid_photo_ref'))),
      );

      expect(
        () => BackupDocument.fromJson({
          'esquema_sqlite': 20,
          'gastos': [
            validGasto(
              uuid: 'gasto-1',
              foto: 'fotos/gasto-1.jpg',
              fotoSha256: 'not-a-sha256',
            ),
          ],
        }),
        throwsA(isA<BackupFormatException>().having((e) => e.code, 'code', equals('invalid_photo_hash'))),
      );
    });

    test('valida fechas de habito_dias y claves de habito_meta', () {
      expect(
        () => BackupDocument.fromJson({
          'esquema_sqlite': 20,
          'gastos': const [],
          'habito_dias': [
            {
              'fecha': '2026-02-30',
              'sin_gasto': 1,
              'creado_en': '2026-02-28T10:00:00Z',
              'actualizado_en': '2026-02-28T10:00:00Z',
            },
          ],
        }),
        throwsA(isA<BackupFormatException>().having((e) => e.code, 'code', equals('invalid_habito_date'))),
      );

      final doc = BackupDocument.fromJson({
        'esquema_sqlite': 20,
        'gastos': const [],
        'habito_meta': [
          {
            'clave': 'freeze_activo_desde',
            'valor': '2026-12-10',
            'actualizado_en': '2026-12-10T08:00:00Z',
          },
          {
            'clave': 'clave_desconocida',
            'valor': 'x',
            'actualizado_en': '2026-12-10T08:00:00Z',
          },
        ],
      });
      expect(doc.habitoMeta, hasLength(1));
      expect(doc.habitoMeta.single.clave, equals('freeze_activo_desde'));
      expect(doc.warnings, isNotEmpty);
    });

    test('acepta ítems de descuento con precio_unitario y total negativos acotados', () {
      final gastoConDescuento = validGasto(uuid: 'gasto-desc-1');
      gastoConDescuento['items'] = [
        {
          'descripcion': 'Producto A',
          'cantidad': 1.0,
          'precio_unitario': 1700,
          'total': 1700,
          'categoria': 'Alimentación',
        },
        {
          'descripcion': 'Descuento promocional',
          'cantidad': 1.0,
          'precio_unitario': -200,
          'total': -200,
          'categoria': 'Alimentación',
        },
      ];

      final doc = BackupDocument.fromJson({
        'esquema_sqlite': 20,
        'gastos': [gastoConDescuento],
      });

      expect(doc.gastos.single.items, hasLength(2));
      expect(doc.gastos.single.items.last.precioUnitario, equals(-200));
      expect(doc.gastos.single.items.last.total, equals(-200));
    });

    test('tolera gastos heredados propios con total_original fuera de rango de nube, comercio vacío o fecha_tasa_cambio ISO y rechaza tipos corruptos', () {
      final doc = BackupDocument.fromJson({
        'esquema_sqlite': 20,
        'gastos': [
          {
            'uuid': 'legacy-high-1',
            'fecha': '2026-10-15T14:30:00.000Z',
            'comercio': '',
            'moneda': 'VES',
            'total_original': 312456789000,
            'total_usd': 5000,
            'tasa_cambio': 40.0,
            'fecha_tasa_cambio': '2026-10-15T14:30:00.000Z',
            'categoria': 'Otros',
            'creado_en': '',
            'items': [
              {
                'descripcion': '',
                'cantidad': -1.0,
                'precio_unitario': -500,
                'total': -500,
                'categoria': 'Otros',
              },
            ],
          },
          {
            'uuid': 'legacy-neg-1',
            'fecha': '2026-10-16',
            'comercio': 'Ajuste',
            'moneda': 'USD',
            'total_original': -150,
            'total_usd': -150,
            'tasa_cambio': -1.0,
            'categoria': 'Otros',
            'creado_en': '2026-10-16T10:00:00Z',
            'items': const [],
          },
        ],
      });

      expect(doc.gastos, hasLength(2));
      expect(doc.gastos.first.fecha, equals('2026-10-15'));
      expect(doc.gastos.first.comercio, equals('Comercio sin nombre'));
      expect(doc.gastos.first.totalOriginal, equals(312456789000));
      expect(doc.gastos.first.items.single.descripcion, equals('Artículo'));
      expect(doc.gastos.last.totalOriginal, equals(-150));
      expect(doc.gastos.last.tasaCambio, equals(0.0));
      expect(doc.warnings, isNotEmpty);

      // Tipos realmente corruptos (string o decimal en centavos) sí se rechazan
      expect(
        () => BackupDocument.fromJson({
          'esquema_sqlite': 20,
          'gastos': [
            {
              ...validGasto(uuid: 'corrupt-cents'),
              'total_original': 'no-es-numero',
            },
          ],
        }),
        throwsA(isA<BackupFormatException>().having((e) => e.code, 'code', equals('invalid_total_original'))),
      );
    });
  });
}
