import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gastoscan_ai/core/constants/app_colors.dart';
import 'package:gastoscan_ai/core/constants/app_constants.dart';
import 'package:gastoscan_ai/data/models/gasto_model.dart';
import 'package:gastoscan_ai/domain/commitments/commitment_models.dart';
import 'package:gastoscan_ai/domain/monetary/metodo_liquidacion.dart';
import 'package:gastoscan_ai/services/notification_service.dart';
import 'package:gastoscan_ai/ui/widgets/commitment_template_sheet.dart';
import 'package:gastoscan_ai/ui/widgets/commitment_urgent_banner.dart';
import 'package:gastoscan_ai/ui/widgets/expense_card.dart';
import 'package:gastoscan_ai/ui/widgets/summary_card.dart';

void main() {
  group('SummaryCard Modelo B (FIN-16)', () {
    testWidgets('muestra disponible descontando compromisos, banda rayada y linea plana', (tester) async {
      bool tapped = false;
      final now = DateTime.now();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SummaryCard(
              totalUsd: 200.0,
              totalVes: 10360.0,
              periodo: 'Mes actual',
              monedaPrincipal: 'USD',
              tasaCambio: 51.80,
              presupuestoGeneral: 1000.0,
              metaAhorro: 0.0,
              monedaPresupuesto: 'USD',
              mes: now.month,
              anio: now.year,
              compromisosPorPagar: 300.0,
              compromisosPendientesCount: 3,
              onOpenCommitments: () => tapped = true,
            ),
          ),
        ),
      );

      expect(find.textContaining('500,00'), findsOneWidget);
      expect(find.byKey(const Key('summary_card_commitments_band')), findsOneWidget);
      expect(find.byKey(const Key('summary_card_commitments_line')), findsOneWidget);
      expect(find.text('Por pagar este mes ·'), findsOneWidget);

      await tester.tap(find.byKey(const Key('summary_card_commitments_line')));
      await tester.pump();
      expect(tapped, isTrue);
    });

    testWidgets('muestra estado preventivo \$0 sin rojo real cuando compromisos exceden limite', (tester) async {
      final now = DateTime.now();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SummaryCard(
              totalUsd: 200.0,
              totalVes: 10360.0,
              periodo: 'Mes actual',
              monedaPrincipal: 'USD',
              tasaCambio: 51.80,
              presupuestoGeneral: 600.0,
              metaAhorro: 150.0,
              monedaPresupuesto: 'USD',
              mes: now.month,
              anio: now.year,
              compromisosPorPagar: 300.0,
              compromisosPendientesCount: 2,
            ),
          ),
        ),
      );

      expect(find.byKey(const Key('summary_card_commitments_preventive_badge')), findsOneWidget);
      expect(find.text('Compromisos tocan tu ahorro'), findsOneWidget);
      expect(find.text('Excedido del límite'), findsNothing);
    });

    testWidgets('no muestra linea de compromisos cuando pendientes es 0 (cero regresion)', (tester) async {
      final now = DateTime.now();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SummaryCard(
              totalUsd: 200.0,
              totalVes: 10360.0,
              periodo: 'Mes actual',
              monedaPrincipal: 'USD',
              tasaCambio: 51.80,
              presupuestoGeneral: 1000.0,
              mes: now.month,
              anio: now.year,
            ),
          ),
        ),
      );

      expect(find.byKey(const Key('summary_card_commitments_line')), findsNothing);
      expect(find.byKey(const Key('summary_card_commitments_band')), findsNothing);
    });
  });

  group('CommitmentUrgentBanner', () {
    testWidgets('se muestra solo cuando hay urgentes y dispara onTap', (tester) async {
      bool tapped = false;
      const urgent = CompromisoPendiente(
        clave: 'tpl_1_2027-01-02',
        origen: OrigenCompromiso.gastoFijo,
        plantillaUuid: 'tpl_1',
        comercio: 'Lavandería',
        categoria: 'Hogar',
        montoCentavos: 1500,
        moneda: 'USD',
        metodoLiquidacion: MetodoLiquidacion.bsBcv,
        fechaProgramada: '2027-01-02',
        esVencido: false,
        diasRestantes: 0,
        permiteOmitir: true,
        subtituloOrigen: 'Semanal · Sábado',
        frecuencia: FrecuenciaCompromiso.semanal,
        montoUsd: 15.0,
        montoVes: 777.0,
        montoUsdt: 12.0,
        montoEur: 14.28,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CommitmentUrgentBanner(
              resumen: const ResumenCompromisosMes(
                anio: 2027,
                mes: 1,
                esMesActual: true,
                esMesPasado: false,
                pendientes: [urgent],
                urgentes: [urgent],
                totalPendienteUsd: 15.0,
              ),
              monedaLente: 'USD',
              onTap: () => tapped = true,
            ),
          ),
        ),
      );

      expect(find.byKey(const Key('commitment_urgent_top_banner')), findsOneWidget);
      expect(find.text('Pago pendiente para hoy'), findsOneWidget);
      await tester.tap(find.byKey(const Key('commitment_urgent_top_banner')));
      await tester.pump();
      expect(tapped, isTrue);
    });

    testWidgets('agrupa varios pagos urgentes e informa otros pendientes del mes', (tester) async {
      const u1 = CompromisoPendiente(
        clave: 'tpl_1_2027-01-05',
        origen: OrigenCompromiso.gastoFijo,
        plantillaUuid: 'tpl_1',
        comercio: 'Internet Fibex',
        categoria: 'Servicios',
        montoCentavos: 3500,
        moneda: 'USD',
        metodoLiquidacion: MetodoLiquidacion.bsBcv,
        fechaProgramada: '2027-01-05',
        esVencido: false,
        diasRestantes: 0,
        permiteOmitir: true,
        subtituloOrigen: 'Mensual · Día 5',
        frecuencia: FrecuenciaCompromiso.mensual,
        montoUsd: 35.0,
        montoVes: 1813.0,
        montoUsdt: 28.0,
        montoEur: 33.33,
      );
      const u2 = CompromisoPendiente(
        clave: 'tpl_2_2027-01-05',
        origen: OrigenCompromiso.gastoFijo,
        plantillaUuid: 'tpl_2',
        comercio: 'Condominio',
        categoria: 'Hogar',
        montoCentavos: 2500,
        moneda: 'USD',
        metodoLiquidacion: MetodoLiquidacion.bsBcv,
        fechaProgramada: '2027-01-05',
        esVencido: false,
        diasRestantes: 0,
        permiteOmitir: true,
        subtituloOrigen: 'Mensual · Día 5',
        frecuencia: FrecuenciaCompromiso.mensual,
        montoUsd: 25.0,
        montoVes: 1295.0,
        montoUsdt: 20.0,
        montoEur: 23.80,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CommitmentUrgentBanner(
              resumen: const ResumenCompromisosMes(
                anio: 2027,
                mes: 1,
                esMesActual: true,
                esMesPasado: false,
                pendientes: [u1, u2],
                urgentes: [u1, u2],
                totalPendienteUsd: 60.0,
              ),
              monedaLente: 'USD',
              onTap: () {},
            ),
          ),
        ),
      );

      expect(find.text('Tienes 2 pagos pendientes para hoy'), findsOneWidget);
      expect(find.textContaining('Internet Fibex y Condominio'), findsOneWidget);
    });
  });

  group('NotificationService.buildGroupedCommitmentAlerts', () {
    test('consolida varios compromisos de la misma manana en una sola notificacion', () {
      const p1 = GastoFijoModel(
        uuid: 'tpl_a',
        comercio: 'Internet Fibex',
        categoria: 'Servicios',
        moneda: 'USD',
        metodoLiquidacion: MetodoLiquidacion.bsBcv,
        montoEstimado: 3500,
        frecuencia: FrecuenciaCompromiso.mensual,
        diaMes: 10,
        fechaInicio: '2027-01-01',
        vigenteDesde: '2027-01-01',
        creadoEn: '2027-01-01T00:00:00.000Z',
        actualizadoEn: '2027-01-01T00:00:00.000Z',
      );
      const p2 = GastoFijoModel(
        uuid: 'tpl_b',
        comercio: 'Condominio',
        categoria: 'Hogar',
        moneda: 'USD',
        metodoLiquidacion: MetodoLiquidacion.bsBcv,
        montoEstimado: 2500,
        frecuencia: FrecuenciaCompromiso.mensual,
        diaMes: 10,
        fechaInicio: '2027-01-01',
        vigenteDesde: '2027-01-01',
        creadoEn: '2027-01-01T00:00:00.000Z',
        actualizadoEn: '2027-01-01T00:00:00.000Z',
      );

      final alerts = NotificationService.buildGroupedCommitmentAlerts(
        plantillas: const [p1, p2],
        ocurrencias: const [],
        now: DateTime(2027, 1, 8, 10, 0),
      );

      // 2027-01-09 09:00 (aviso 24h antes agrupado) + 2027-01-10 09:00 (mismo día agrupado)
      expect(alerts.length, 2);
      expect(alerts[0].title, 'Mañana vencen 2 pagos pendientes');
      expect(alerts[0].body, contains('Internet Fibex y Condominio'));
      expect(alerts[1].title, 'Tienes 2 pagos pendientes para hoy');
      expect(alerts[1].body, contains('Internet Fibex y Condominio'));
    });
  });

  group('CommitmentTemplateSheet.extractFromExpense', () {
    test('detecta gastos VES indexados en orden estricto EUR -> USDT -> USD', () {
      final gastoUsdBcv = GastoModel(
        uuid: 'u1',
        fecha: '2027-01-05',
        comercio: 'Internet Fibex',
        moneda: 'VES',
        totalOriginal: 181300,
        totalUsd: 3500,
        tasaCambio: 51.80,
        fuenteTasaCambio: 'BCV Oficial (indexado a USD)',
        categoria: 'Servicios',
        creadoEn: '2027-01-05T10:00:00.000Z',
      );
      final rUsd = CommitmentTemplateSheet.extractFromExpense(gastoUsdBcv);
      expect(rUsd.moneda, 'USD');
      expect(rUsd.metodo, MetodoLiquidacion.bsBcv);
      expect(rUsd.montoCentavos, 3500);

      final gastoEurBcv = GastoModel(
        uuid: 'u2',
        fecha: '2027-01-05',
        comercio: 'Colegio',
        moneda: 'VES',
        totalOriginal: 544000,
        totalUsd: 10502,
        totalEur: 10000,
        tasaCambio: 54.40,
        fuenteTasaCambio: 'BCV Oficial (indexado a EUR)',
        categoria: 'Educación',
        creadoEn: '2027-01-05T10:00:00.000Z',
      );
      final rEur = CommitmentTemplateSheet.extractFromExpense(gastoEurBcv);
      expect(rEur.moneda, 'EUR');
      expect(rEur.metodo, MetodoLiquidacion.bsBcv);
      expect(rEur.montoCentavos, 10000);
    });
  });

  group('ExpenseCard insignia Fijo (Corte 1.1)', () {
    testWidgets('muestra insignia Fijo y oculta Hacer fijo cuando isFixedExpense es true', (tester) async {
      final gasto = GastoModel(
        uuid: 'u-fixed-1',
        fecha: '2027-01-05',
        comercio: 'Internet Fibex',
        moneda: 'USD',
        totalOriginal: 3500,
        totalUsd: 3500,
        tasaCambio: 51.80,
        categoria: 'Servicios',
        creadoEn: '2027-01-05T10:00:00.000Z',
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ExpenseCard(
              gasto: gasto,
              onEdit: () {},
              onDelete: () {},
              onMakeFixed: () {},
              isFixedExpense: true,
            ),
          ),
        ),
      );

      expect(find.byKey(const Key('expense_card_fixed_badge')), findsOneWidget);
      expect(find.text('Fijo'), findsOneWidget);

      await tester.tap(find.byType(PopupMenuButton<String>));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('expense_card_menu_make_fixed')), findsNothing);
    });
  });

  group('CommitmentTemplateSheet desplegable de categorías con íconos', () {
    testWidgets('muestra ícono y color oficial junto a la categoría en 360dp', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CommitmentTemplateSheet(currentDate: DateTime(2027, 1, 10)),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final dropdownFinder = find.byKey(const Key('commitment_categoria_dropdown'));
      expect(dropdownFinder, findsOneWidget);

      final serviciosIconFinder = find.descendant(
        of: dropdownFinder,
        matching: find.byIcon(AppConstants.getCategoryIcon('Servicios')),
      );
      expect(serviciosIconFinder, findsOneWidget);
      final serviciosIcon = tester.widget<Icon>(serviciosIconFinder);
      expect(serviciosIcon.color, AppColors.categoryColors['Servicios']);

      await tester.tap(dropdownFinder);
      await tester.pumpAndSettle();

      final saludIconFinder = find.byIcon(AppConstants.getCategoryIcon('Salud'));
      expect(saludIconFinder, findsWidgets);
      final saludIcon = tester.widget<Icon>(saludIconFinder.last);
      expect(saludIcon.color, AppColors.categoryColors['Salud']);
    });
  });
}
