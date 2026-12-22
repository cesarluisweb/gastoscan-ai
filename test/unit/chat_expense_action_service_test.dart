import 'package:flutter_test/flutter_test.dart';
import 'package:gastoscan_ai/data/models/gasto_model.dart';
import 'package:gastoscan_ai/data/models/item_gasto_model.dart';
import 'package:gastoscan_ai/services/chat_expense_action_service.dart';
import 'package:gastoscan_ai/services/chat_signal_selector.dart';

GastoModel _makeGasto({
  int id = 1,
  String uuid = 'u-1',
  String fecha = '2026-12-21',
  String comercio = 'Farmatodo',
  String moneda = 'USD',
  int totalOriginal = 1500,
  int totalUsd = 1500,
  int? totalUsdt = 1200,
  int? totalEur = 1380,
  double tasaCambio = 51.20,
  double? tasaUsdt = 64.0,
  double? tasaEur = 55.65,
  String categoria = 'Higiene',
  String creadoEn = '2026-12-21T10:00:00.000',
  String? actualizadoEn,
  String? eliminadoEn,
  List<ItemGastoModel>? items,
}) {
  return GastoModel(
    id: id,
    uuid: uuid,
    fecha: fecha,
    comercio: comercio,
    moneda: moneda,
    totalOriginal: totalOriginal,
    totalUsd: totalUsd,
    totalUsdt: totalUsdt,
    totalEur: totalEur,
    tasaCambio: tasaCambio,
    tasaUsdt: tasaUsdt,
    tasaEur: tasaEur,
    fuenteTasaCambio: 'BCV',
    fechaTasaCambio: fecha,
    categoria: categoria,
    creadoEn: creadoEn,
    actualizadoEn: actualizadoEn,
    eliminadoEn: eliminadoEn,
    items: items ??
        [
          ItemGastoModel(
            id: 10,
            gastoId: id,
            descripcion: 'Jabón',
            cantidad: 1.0,
            precioUnitario: totalOriginal,
            total: totalOriginal,
            categoria: categoria,
          ),
        ],
  );
}

void main() {
  group('ChatSignalSelector AI-12 intent detection', () {
    test('detecta edición y borrado de gastos existentes', () {
      expect(
        ChatSignalSelector.detectsExpenseEditOrDeleteIntent(
          'Cambia el gasto de Farmatodo de ayer a \$18,50',
        ),
        isTrue,
      );
      expect(
        ChatSignalSelector.detectsExpenseEditOrDeleteIntent(
          'Borra el café de \$3 que anoté hoy',
        ),
        isTrue,
      );
      expect(
        ChatSignalSelector.detectsExpenseEditOrDeleteIntent(
          'Pásalo a Salud porque me equivoqué',
        ),
        isTrue,
      );

      final sel = ChatSignalSelector.select(
        currentMessage: 'Elimina la compra de Farmatodo de noviembre',
        referenceYear: 2026,
        referenceMonth: 12,
      );
      expect(sel.includeExpenseCandidates, isTrue);
      expect(sel.historyRequest, isNotNull);
    });

    test('NO confunde lista de compras ni preguntas analíticas con AI-12', () {
      expect(
        ChatSignalSelector.detectsExpenseEditOrDeleteIntent(
          'Borra leche de mi lista de compras',
        ),
        isFalse,
      );
      expect(
        ChatSignalSelector.detectsExpenseEditOrDeleteIntent(
          '¿Cuánto gasté este mes en Alimentación?',
        ),
        isFalse,
      );
    });
  });

  group('ChatExpenseActionService.evaluateComplexity', () {
    test('permite edición directa en gasto simple de 1 ítem sin IVA', () {
      final g = _makeGasto();
      final res = ChatExpenseActionService.evaluateComplexity(
        g,
        const ChatExpensePatch(nuevoMonto: 18.50, nuevaCategoria: 'Salud'),
      );
      expect(res.requiresFullReview, isFalse);
    });

    test('deriva a formulario cuando se edita monto en gasto con múltiples ítems', () {
      final g = _makeGasto(
        items: [
          ItemGastoModel(
            descripcion: 'Harina',
            cantidad: 1,
            precioUnitario: 500,
            total: 500,
            categoria: 'Alimentación',
          ),
          ItemGastoModel(
            descripcion: 'Queso',
            cantidad: 1,
            precioUnitario: 1000,
            total: 1000,
            categoria: 'Alimentación',
          ),
        ],
      );
      final res = ChatExpenseActionService.evaluateComplexity(
        g,
        const ChatExpensePatch(nuevoMonto: 12.0),
      );
      expect(res.requiresFullReview, isTrue);
    });

    test('deriva a formulario cuando el gasto tiene IVA desglosado y se edita monto', () {
      final g = _makeGasto(
        items: [
          ItemGastoModel(
            descripcion: 'Producto A',
            cantidad: 1,
            precioUnitario: 1293,
            total: 1293,
            categoria: 'Hogar',
          ),
          ItemGastoModel(
            descripcion: 'IVA 16%',
            cantidad: 1,
            precioUnitario: 207,
            total: 207,
            categoria: 'Hogar',
          ),
        ],
      );
      final res = ChatExpenseActionService.evaluateComplexity(
        g,
        const ChatExpensePatch(nuevoMonto: 20.0),
      );
      expect(res.requiresFullReview, isTrue);
    });

    test('deriva a formulario cuando se recategoriza un gasto con categorías mixtas', () {
      final g = _makeGasto(
        categoria: 'Alimentación',
        items: [
          ItemGastoModel(
            descripcion: 'Arroz',
            cantidad: 1,
            precioUnitario: 500,
            total: 500,
            categoria: 'Alimentación',
          ),
          ItemGastoModel(
            descripcion: 'Champú',
            cantidad: 1,
            precioUnitario: 1000,
            total: 1000,
            categoria: 'Higiene',
          ),
        ],
      );
      final res = ChatExpenseActionService.evaluateComplexity(
        g,
        const ChatExpensePatch(nuevaCategoria: 'Salud'),
      );
      expect(res.requiresFullReview, isTrue);
    });

    test('deriva a formulario cuando se solicita cambio de moneda', () {
      final g = _makeGasto(moneda: 'USD');
      final res = ChatExpenseActionService.evaluateComplexity(
        g,
        const ChatExpensePatch(nuevaMoneda: 'VES'),
      );
      expect(res.requiresFullReview, isTrue);
    });
  });

  group('ChatExpenseActionService.buildUpdatedGasto (tasas históricas)', () {
    test('conserva tasas originales y recalcula equivalentes + categoría de ítems', () {
      final g = _makeGasto(
        moneda: 'USD',
        totalOriginal: 1500,
        totalUsd: 1500,
        tasaCambio: 51.20,
        tasaUsdt: 64.0,
        tasaEur: 55.65,
        categoria: 'Higiene',
      );

      final updated = ChatExpenseActionService.buildUpdatedGasto(
        g,
        const ChatExpensePatch(
          nuevoMonto: 18.50,
          nuevaCategoria: 'Salud',
          nuevaFecha: '2026-12-20',
        ),
      );

      expect(updated.gasto.totalOriginal, 1850);
      expect(updated.gasto.totalUsd, 1850);
      expect(updated.gasto.totalUsdt, (1850 * 51.20 / 64.0).round());
      expect(updated.gasto.tasaCambio, 51.20);
      expect(updated.gasto.tasaUsdt, 64.0);
      expect(updated.gasto.tasaEur, 55.65);
      expect(updated.gasto.categoria, 'Salud');
      expect(updated.gasto.fecha, '2026-12-20');
      expect(updated.items.single.categoria, 'Salud');
      expect(updated.items.single.total, 1850);
    });

    test('recalcula VES usando tasaCambio original', () {
      final g = _makeGasto(
        moneda: 'VES',
        totalOriginal: 50000, // 500 Bs
        totalUsd: 1000, // $10
        totalUsdt: 800,
        tasaCambio: 50.0,
        tasaUsdt: 62.5,
      );

      final updated = ChatExpenseActionService.buildUpdatedGasto(
        g,
        const ChatExpensePatch(nuevoMonto: 1000.0), // 1000 Bs
      );

      expect(updated.gasto.totalOriginal, 100000);
      expect(updated.gasto.totalUsd, 2000);
      expect(updated.gasto.totalUsdt, 1600);
      expect(updated.gasto.tasaCambio, 50.0);
    });
  });

  group('ChatExpenseActionService resolución y vigencia', () {
    test('rechaza gasto_id alucinado fuera del pool de candidatos', () {
      final pool = [_makeGasto(uuid: 'real-1')];
      final proposal = ChatExpenseActionService.buildProposalFromFunctionCall(
        callName: 'proponer_borrado_gasto',
        args: {'gasto_id': 'fake-999'},
        candidatesPool: pool,
        rawUserText: 'borra el gasto',
      );
      expect(proposal, isNull);
    });

    test('construye tarjeta selectora cuando hay 2+ candidatos ambiguos', () {
      final pool = [
        _makeGasto(id: 1, uuid: 'u-1', fecha: '2026-12-21', comercio: 'Farmatodo'),
        _makeGasto(id: 2, uuid: 'u-2', fecha: '2026-12-18', comercio: 'Farmatodo'),
      ];
      final proposal = ChatExpenseActionService.buildProposalFromFunctionCall(
        callName: 'proponer_borrado_gasto',
        args: {
          'gasto_ids_candidatos': ['u-1', 'u-2', 'no-existe'],
        },
        candidatesPool: pool,
        rawUserText: 'borra el gasto de Farmatodo',
      );

      expect(proposal, isNotNull);
      expect(proposal!.status, ChatExpenseActionStatus.selecting);
      expect(proposal.candidates.length, 2);
    });

    test('isStillFresh detecta modificación concurrente y borrado lógico', () {
      final original = _makeGasto(actualizadoEn: '2026-12-21T10:00:00.000');
      final token = ChatExpenseActionService.versionTokenFor(original);

      expect(ChatExpenseActionService.isStillFresh(original, token), isTrue);

      final modified = original.copyWith(actualizadoEn: '2026-12-21T11:30:00.000');
      expect(ChatExpenseActionService.isStillFresh(modified, token), isFalse);

      final deleted = original.copyWith(eliminadoEn: '2026-12-21T12:00:00.000');
      expect(ChatExpenseActionService.isStillFresh(deleted, token), isFalse);

      expect(ChatExpenseActionService.isStillFresh(null, token), isFalse);
    });
  });
}
