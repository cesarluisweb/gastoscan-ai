import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gastoscan_ai/data/models/gasto_model.dart';
import 'package:gastoscan_ai/data/models/item_gasto_model.dart';
import 'package:gastoscan_ai/services/chat_expense_action_service.dart';
import 'package:gastoscan_ai/ui/widgets/chat_expense_action_card.dart';

GastoModel _sampleGasto({
  int id = 1,
  String uuid = 'u-1',
  String comercio = 'Farmatodo',
  String fecha = '2026-12-21',
  int totalOriginal = 1500,
  String categoria = 'Higiene',
}) {
  return GastoModel(
    id: id,
    uuid: uuid,
    fecha: fecha,
    comercio: comercio,
    moneda: 'USD',
    totalOriginal: totalOriginal,
    totalUsd: totalOriginal,
    tasaCambio: 51.20,
    categoria: categoria,
    creadoEn: '2026-12-21T10:00:00.000',
    items: [
      ItemGastoModel(
        descripcion: 'Jabón',
        cantidad: 1,
        precioUnitario: totalOriginal,
        total: totalOriginal,
        categoria: categoria,
      ),
    ],
  );
}

Widget _wrapAt360(Widget child) {
  return MaterialApp(
    home: Scaffold(
      body: Center(
        child: SizedBox(
          width: 320,
          child: SingleChildScrollView(child: child),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('renderiza tarjeta de edición directa y dispara Aplicar / Abrir / Cancelar', (tester) async {
    final target = _sampleGasto();
    final proposal = ChatExpenseActionService.buildProposalForTarget(
      kind: ChatExpenseActionKind.edit,
      target: target,
      patch: const ChatExpensePatch(nuevoMonto: 18.50, nuevaCategoria: 'Salud'),
    );

    bool applied = false;
    bool opened = false;
    bool cancelled = false;

    await tester.pumpWidget(
      _wrapAt360(
        ChatExpenseActionCard(
          proposal: proposal,
          onApplyEdit: () => applied = true,
          onOpenExpense: () => opened = true,
          onCancel: () => cancelled = true,
        ),
      ),
    );

    expect(find.byKey(const Key('chat_ai12_edit_card')), findsOneWidget);
    expect(find.text('Confirmar edición'), findsOneWidget);
    expect(find.text('Aplicar'), findsOneWidget);
    expect(find.text('Abrir gasto'), findsOneWidget);

    await tester.tap(find.byKey(const Key('chat_ai12_apply_btn')));
    await tester.tap(find.byKey(const Key('chat_ai12_open_btn')));
    await tester.tap(find.byKey(const Key('chat_ai12_cancel_btn')));

    expect(applied, isTrue);
    expect(opened, isTrue);
    expect(cancelled, isTrue);
  });

  testWidgets('renderiza tarjeta de borrado y dispara Eliminar', (tester) async {
    final target = _sampleGasto(comercio: 'Panadería La Mansión', totalOriginal: 300);
    final proposal = ChatExpenseActionService.buildProposalForTarget(
      kind: ChatExpenseActionKind.delete,
      target: target,
    );

    bool deleted = false;
    await tester.pumpWidget(
      _wrapAt360(
        ChatExpenseActionCard(
          proposal: proposal,
          onConfirmDelete: () => deleted = true,
        ),
      ),
    );

    expect(find.byKey(const Key('chat_ai12_delete_card')), findsOneWidget);
    expect(find.text('Confirmar eliminación'), findsOneWidget);
    await tester.tap(find.byKey(const Key('chat_ai12_delete_btn')));
    expect(deleted, isTrue);
  });

  testWidgets('renderiza selector de ambigüedad y devuelve el gasto tocado', (tester) async {
    final g1 = _sampleGasto(id: 1, uuid: 'u-1', fecha: '2026-12-21');
    final g2 = _sampleGasto(id: 2, uuid: 'u-2', fecha: '2026-12-18', totalOriginal: 620);
    final proposal = ChatExpenseActionProposal(
      kind: ChatExpenseActionKind.delete,
      status: ChatExpenseActionStatus.selecting,
      candidates: [g1, g2],
    );

    GastoModel? picked;
    await tester.pumpWidget(
      _wrapAt360(
        ChatExpenseActionCard(
          proposal: proposal,
          onSelectCandidate: (g) => picked = g,
        ),
      ),
    );

    expect(find.byKey(const Key('chat_ai12_selector_card')), findsOneWidget);
    await tester.tap(find.byKey(const Key('chat_ai12_candidate_1')));
    expect(picked?.uuid, 'u-2');
  });

  testWidgets('renderiza derivación compleja sin botón Aplicar', (tester) async {
    final target = _sampleGasto().copyWith(
      items: [
        ItemGastoModel(descripcion: 'A', cantidad: 1, precioUnitario: 500, total: 500, categoria: 'Alimentación'),
        ItemGastoModel(descripcion: 'B', cantidad: 1, precioUnitario: 1000, total: 1000, categoria: 'Alimentación'),
      ],
    );
    final proposal = ChatExpenseActionService.buildProposalForTarget(
      kind: ChatExpenseActionKind.edit,
      target: target,
      patch: const ChatExpensePatch(nuevoMonto: 20.0),
    );

    await tester.pumpWidget(_wrapAt360(ChatExpenseActionCard(proposal: proposal)));

    expect(find.byKey(const Key('chat_ai12_complex_card')), findsOneWidget);
    expect(find.byKey(const Key('chat_ai12_apply_btn')), findsNothing);
    expect(find.byKey(const Key('chat_ai12_open_btn')), findsOneWidget);
  });

  testWidgets('renderiza aviso de tarjeta obsoleta sin botón Aplicar', (tester) async {
    final target = _sampleGasto();
    final proposal = ChatExpenseActionService.buildProposalForTarget(
      kind: ChatExpenseActionKind.edit,
      target: target,
      patch: const ChatExpensePatch(nuevoComercio: 'Locatel'),
    ).copyWith(status: ChatExpenseActionStatus.staleBlocked);

    await tester.pumpWidget(_wrapAt360(ChatExpenseActionCard(proposal: proposal)));

    expect(find.text('Gasto desactualizado'), findsOneWidget);
    expect(find.byKey(const Key('chat_ai12_apply_btn')), findsNothing);
    expect(find.byKey(const Key('chat_ai12_open_btn')), findsOneWidget);
  });
}
