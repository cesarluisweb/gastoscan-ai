import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:gastoscan_ai/data/repositories/habito_repository.dart';
import 'package:gastoscan_ai/domain/habitos/habito_models.dart';
import 'package:gastoscan_ai/providers/habitos_provider.dart';
import 'package:gastoscan_ai/ui/widgets/habit_streak_card.dart';
import 'package:gastoscan_ai/ui/widgets/habits_detail_sheet.dart';

class _InMemoryHabitoRepository extends HabitoRepository {
  final List<HabitoGastoInput> gastos = [];
  final Map<String, HabitoDiaRecord> dias = {};
  String? freezeDesde;

  @override
  Future<List<HabitoGastoInput>> obtenerInputsGastos() async => List.of(gastos);

  @override
  Future<List<HabitoDiaRecord>> obtenerRegistrosHabito({bool includeDeleted = false}) async {
    return dias.values
        .where((r) => includeDeleted || !r.isDeleted)
        .toList();
  }

  @override
  Future<HabitoDiaRecord?> obtenerRegistroPorFecha(String fechaIso) async => dias[fechaIso];

  @override
  Future<String?> obtenerFreezeActivoDesde() async => freezeDesde;

  @override
  Future<String> obtenerOInicializarFreezeActivoDesde({DateTime? currentDate}) async {
    if (freezeDesde != null) return freezeDesde!;
    final now = currentDate ?? DateTime.now();
    freezeDesde = HabitoSnapshot.formatIsoDate(DateTime(now.year, now.month, now.day));
    return freezeDesde!;
  }

  @override
  Future<void> guardarFreezeActivoDesde(
    String fechaIso, {
    required String actualizadoEn,
    int synced = 0,
  }) async {
    freezeDesde = fechaIso;
  }

  @override
  Future<HabitoDiaRecord> confirmarSinGasto(String fechaIso, {DateTime? now}) async {
    final ts = (now ?? DateTime.now()).toIso8601String();
    final existing = dias[fechaIso];
    final rec = HabitoDiaRecord(
      fecha: fechaIso,
      sinGasto: true,
      recuperadoModo: existing != null && !existing.isDeleted ? existing.recuperadoModo : null,
      recuperadoEn: existing != null && !existing.isDeleted ? existing.recuperadoEn : null,
      gastoUuid: existing != null && !existing.isDeleted ? existing.gastoUuid : null,
      creadoEn: existing?.creadoEn ?? ts,
      actualizadoEn: ts,
      eliminadoEn: null,
      synced: 0,
    );
    dias[fechaIso] = rec;
    return rec;
  }

  @override
  Future<bool> revocarSinGastoSiExiste(String fechaIso, {DateTime? now}) async {
    final existing = dias[fechaIso];
    if (existing == null || existing.isDeleted || !existing.sinGasto) return false;
    final ts = (now ?? DateTime.now()).toIso8601String();
    dias[fechaIso] = existing.copyWith(
      sinGasto: false,
      actualizadoEn: ts,
      eliminadoEn: ts,
      synced: 0,
    );
    return true;
  }

  @override
  Future<HabitoDiaRecord> registrarRecuperacion({
    required String fechaTarget,
    required String modo,
    required String recuperadoEnIso,
    String? gastoUuid,
    DateTime? now,
  }) async {
    final ts = (now ?? DateTime.now()).toIso8601String();
    final isSinGasto = modo == HabitoDiaRecord.modoSinGasto;
    final rec = HabitoDiaRecord(
      fecha: fechaTarget,
      sinGasto: isSinGasto,
      recuperadoModo: modo,
      recuperadoEn: recuperadoEnIso,
      gastoUuid: isSinGasto ? null : gastoUuid,
      creadoEn: ts,
      actualizadoEn: ts,
      eliminadoEn: null,
      synced: 0,
    );
    dias[fechaTarget] = rec;
    return rec;
  }
}

void main() {
  group('HabitStreakCard y HabitsDetailSheet (RET-01 UI 360dp)', () {
    late _InMemoryHabitoRepository repo;
    late HabitosProvider provider;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      repo = _InMemoryHabitoRepository();
      provider = HabitosProvider(
        repository: repo,
        syncCoordinator: null,
        clock: () => DateTime(2026, 12, 19, 14, 0),
        autoLoad: false,
        enableMidnightTimer: false,
      );
    });

    tearDown(() {
      provider.dispose();
    });

    testWidgets('1. Renderiza en 360dp sin overflow, confirma "Hoy no gaste nada" y permite Deshacer', (tester) async {
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      repo.freezeDesde = '2026-12-14';
      await provider.cargarDatos(currentDate: DateTime(2026, 12, 19, 14, 0));

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: AnimatedBuilder(
              animation: provider,
              builder: (context, _) {
                return SingleChildScrollView(
                  padding: const EdgeInsets.all(16),
                  child: HabitStreakCard(
                    snapshot: provider.snapshot!,
                    onOpenDetails: () {},
                    onConfirmSinGastoHoy: () => provider.confirmarSinGastoHoy(),
                    onRevocarSinGastoHoy: () => provider.revocarSinGastoHoy(),
                  ),
                );
              },
            ),
          ),
        ),
      );

      expect(find.byKey(const Key('habit_streak_card')), findsOneWidget);
      expect(find.text('Empieza hoy tu racha'), findsOneWidget);
      expect(find.byKey(const Key('btn_hoy_no_gaste_nada')), findsOneWidget);

      // Altura tactil >= 48 dp
      final btnSize = tester.getSize(find.byKey(const Key('btn_hoy_no_gaste_nada')));
      expect(btnSize.height, greaterThanOrEqualTo(48.0));

      // Tocar boton -> abre dialogo de confirmacion
      await tester.tap(find.byKey(const Key('btn_hoy_no_gaste_nada')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('dialog_confirm_sin_gasto')), findsOneWidget);

      // Confirmar -> actualiza a 1 dia seguido y muestra SnackBar con Deshacer
      await tester.tap(find.byKey(const Key('btn_confirmar_sin_gasto_dialog')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('Día sin gastos confirmado'), findsWidgets);
      expect(find.text('1 día seguido'), findsOneWidget);
      expect(find.byKey(const Key('btn_hoy_no_gaste_nada')), findsNothing);
      expect(find.byKey(const Key('btn_deshacer_sin_gasto_snackbar')), findsOneWidget);

      // Tocar Deshacer -> vuelve a estado abierto
      await tester.tap(find.byKey(const Key('btn_deshacer_sin_gasto_snackbar')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('btn_hoy_no_gaste_nada')), findsOneWidget);
    });

    testWidgets('2. Hoja "Mis habitos" muestra Freeze, banner doble hecho y etiqueta Recuperado solo en la hoja', (tester) async {
      tester.view.physicalSize = const Size(360, 780);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      // Sembrar gasto con fecha de ayer guardado hoy (doble hecho) + sin gasto hoy + recuperacion del miercoles
      repo.freezeDesde = '2026-12-14';
      repo.gastos.add(
        const HabitoGastoInput(
          fecha: '2026-12-18',
          creadoEn: '2026-12-19T09:00:00.000',
        ),
      );
      await repo.registrarRecuperacion(
        fechaTarget: '2026-12-16',
        modo: HabitoDiaRecord.modoSinGasto,
        recuperadoEnIso: '2026-12-19',
        now: DateTime(2026, 12, 19, 10, 0),
      );
      await repo.confirmarSinGasto('2026-12-19', now: DateTime(2026, 12, 19, 11, 0));
      await provider.cargarDatos(currentDate: DateTime(2026, 12, 19, 14, 0));

      final snap = provider.snapshot!;
      expect(snap.estadoHoy.estado, equals(EstadoDiaHabito.registrado));
      expect(snap.estadoHoy.sinGastoConfirmado, isTrue);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => HabitStreakCard(
                snapshot: snap,
                onOpenDetails: () {
                  HabitsDetailSheet.show(
                    context,
                    habitosProvider: provider,
                    onRecoverWithExpense: (_) async {},
                  );
                },
                onConfirmSinGastoHoy: () => provider.confirmarSinGastoHoy(),
                onRevocarSinGastoHoy: () => provider.revocarSinGastoHoy(),
              ),
            ),
          ),
        ),
      );

      // En la tarjeta compacta NO aparece la etiqueta "Recuperado"
      expect(find.text('Recuperado'), findsNothing);
      expect(find.text('Hoy cumplido · Sin gastos hoy'), findsOneWidget);

      // Abrir la hoja "Mis habitos"
      await tester.tap(find.byKey(const Key('habit_card_header')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('sheet_surface_habitos')), findsOneWidget);
      expect(find.text('Mis hábitos'), findsOneWidget);
      expect(find.byKey(const Key('sheet_dual_sin_gasto_banner')), findsOneWidget);
      expect(find.text('Protección de racha (Freeze)'), findsOneWidget);
      expect(find.text('Recuperado'), findsOneWidget);
    });
  });
}
