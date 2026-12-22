import 'package:flutter_test/flutter_test.dart';
import 'package:gastoscan_ai/domain/habitos/habito_engine.dart';
import 'package:gastoscan_ai/domain/habitos/habito_models.dart';

void main() {
  group('HabitoEngine (RET-01 Entrega 1)', () {
    test('1. Formatos mixtos creado_en: 03:30Z del panel web acredita 23:30 VET del dia anterior', () {
      // 2026-12-19T03:30:00Z == 2026-12-18 23:30 VET (UTC-4)
      final snap = HabitoEngine.evaluar(
        gastos: const [
          HabitoGastoInput(
            fecha: '2026-12-18',
            creadoEn: '2026-12-19T03:30:00.000Z',
          ),
        ],
        registrosHabito: const [],
        freezeActivoDesdeIso: '2026-12-19',
        currentDate: DateTime(2026, 12, 19, 10, 0),
      );

      final vie18 = snap.ultimos7Dias.firstWhere((d) => d.fechaIso == '2026-12-18');
      final sab19 = snap.estadoHoy;

      expect(snap.ultimos7Dias.length, equals(7));
      expect(snap.ultimos7Dias.last.esHoy, isTrue);
      expect(snap.primerDiaActivoIso, equals('2026-12-18'));
      expect(vie18.estado, equals(EstadoDiaHabito.registrado));
      expect(vie18.cumpliDia, isTrue);
      // Hoy (sab 19) sigue abierto sin accion, conservando racha de 1 dia
      expect(sab19.estado, equals(EstadoDiaHabito.vacio));
      expect(sab19.cumpliDia, isFalse);
      expect(snap.rachaActual, equals(1));
    });

    test('2. Doble hecho: gasto de ayer guardado hoy cumple hoy y mantiene habilitado "Hoy no gaste nada"; gasto activo de hoy revoca solo sinGasto', () {
      // Paso A: Hoy (19 dic) registro un gasto con fecha de ayer (18 dic)
      final snapAntesConfirmar = HabitoEngine.evaluar(
        gastos: const [
          HabitoGastoInput(
            fecha: '2026-12-18',
            creadoEn: '2026-12-19T09:15:00.000',
          ),
        ],
        registrosHabito: const [],
        freezeActivoDesdeIso: '2026-12-19',
        currentDate: DateTime(2026, 12, 19, 10, 0),
      );

      expect(snapAntesConfirmar.estadoHoy.cumpliDia, isTrue);
      expect(snapAntesConfirmar.estadoHoy.estado, equals(EstadoDiaHabito.registrado));
      expect(snapAntesConfirmar.estadoHoy.tieneGastoActivoEnFecha, isFalse);
      expect(snapAntesConfirmar.puedeConfirmarSinGastoHoy, isTrue);
      expect(snapAntesConfirmar.rachaActual, equals(1));

      // Paso B: Ademas confirmo "Hoy no gaste nada"
      final snapConAmbos = HabitoEngine.evaluar(
        gastos: const [
          HabitoGastoInput(
            fecha: '2026-12-18',
            creadoEn: '2026-12-19T09:15:00.000',
          ),
        ],
        registrosHabito: const [
          HabitoDiaRecord(
            fecha: '2026-12-19',
            sinGasto: true,
            creadoEn: '2026-12-19T11:00:00.000',
            actualizadoEn: '2026-12-19T11:00:00.000',
          ),
        ],
        freezeActivoDesdeIso: '2026-12-19',
        currentDate: DateTime(2026, 12, 19, 12, 0),
      );

      expect(snapConAmbos.estadoHoy.estado, equals(EstadoDiaHabito.registrado));
      expect(snapConAmbos.estadoHoy.sinGastoConfirmado, isTrue);
      expect(snapConAmbos.puedeConfirmarSinGastoHoy, isFalse);

      // Paso C: Mas tarde llega un gasto activo con fecha de hoy (19 dic) -> revoca solo sinGasto
      final snapRevocado = HabitoEngine.evaluar(
        gastos: const [
          HabitoGastoInput(
            fecha: '2026-12-18',
            creadoEn: '2026-12-19T09:15:00.000',
          ),
          HabitoGastoInput(
            fecha: '2026-12-19',
            creadoEn: '2026-12-19T16:00:00.000',
          ),
        ],
        registrosHabito: const [
          HabitoDiaRecord(
            fecha: '2026-12-19',
            sinGasto: true,
            creadoEn: '2026-12-19T11:00:00.000',
            actualizadoEn: '2026-12-19T11:00:00.000',
          ),
        ],
        freezeActivoDesdeIso: '2026-12-19',
        currentDate: DateTime(2026, 12, 19, 17, 0),
      );

      expect(snapRevocado.estadoHoy.cumpliDia, isTrue);
      expect(snapRevocado.estadoHoy.estado, equals(EstadoDiaHabito.registrado));
      expect(snapRevocado.estadoHoy.sinGastoConfirmado, isFalse);
      expect(snapRevocado.estadoHoy.tieneGastoActivoEnFecha, isTrue);
      expect(snapRevocado.puedeConfirmarSinGastoHoy, isFalse);
      expect(snapRevocado.rachaActual, equals(1));
    });

    test('3. Borrado logico (eliminado=true): conserva cumpliDia y racha pero habilita "Hoy no gaste nada"', () {
      final snap = HabitoEngine.evaluar(
        gastos: const [
          HabitoGastoInput(
            fecha: '2026-12-19',
            creadoEn: '2026-12-19T08:00:00.000',
            eliminado: true,
          ),
        ],
        registrosHabito: const [],
        freezeActivoDesdeIso: '2026-12-19',
        currentDate: DateTime(2026, 12, 19, 10, 0),
      );

      expect(snap.estadoHoy.cumpliDia, isTrue);
      expect(snap.estadoHoy.tieneGastoCreadoEseDia, isTrue);
      expect(snap.estadoHoy.tieneGastoActivoEnFecha, isFalse);
      expect(snap.puedeConfirmarSinGastoHoy, isTrue);
      expect(snap.rachaActual, equals(1));
    });

    test('4. Freezes no retroactivos: muestra racha historica real con stock inicial 0 y sin consumir en huecos previos', () {
      // 10 dias previos (1..10 dic), hueco 11 dic, luego 5 dias (12..16 dic), freezeActivoDesde = 17 dic
      final gastos = <HabitoGastoInput>[];
      for (int d = 1; d <= 10; d++) {
        final iso = '2026-12-${d.toString().padLeft(2, '0')}';
        gastos.add(HabitoGastoInput(fecha: iso, creadoEn: '${iso}T12:00:00.000'));
      }
      for (int d = 12; d <= 16; d++) {
        final iso = '2026-12-${d.toString().padLeft(2, '0')}';
        gastos.add(HabitoGastoInput(fecha: iso, creadoEn: '${iso}T12:00:00.000'));
      }

      final snap = HabitoEngine.evaluar(
        gastos: gastos,
        registrosHabito: const [],
        freezeActivoDesdeIso: '2026-12-17',
        currentDate: DateTime(2026, 12, 17, 9, 0),
      );

      // El 11 dic NO fue protegido por freeze (era anterior al lanzamiento) -> racha actual = 5 (12..16)
      expect(snap.rachaActual, equals(5));
      expect(snap.mejorRacha, equals(10));
      expect(snap.freezesDisponibles, equals(0));
      expect(snap.progresoFreezeDias, equals(0));
    });

    test('5. Ciclo Freeze: 7 dias activos ganan 1 Freeze (tope 2), protege dia vacio y puesta al dia devuelve el Freeze', () {
      // 14 dias seguidos desde 1 dic hasta 14 dic -> gana 2 Freezes (tope 2)
      // 15 dic queda vacio -> consume 1 Freeze (queda 1 Freeze, racha sigue en 14)
      // 16 dic activo -> racha 15
      final gastos = <HabitoGastoInput>[];
      for (int d = 1; d <= 14; d++) {
        final iso = '2026-12-${d.toString().padLeft(2, '0')}';
        gastos.add(HabitoGastoInput(fecha: iso, creadoEn: '${iso}T12:00:00.000'));
      }
      gastos.add(const HabitoGastoInput(fecha: '2026-12-16', creadoEn: '2026-12-16T12:00:00.000'));

      final snapProtegido = HabitoEngine.evaluar(
        gastos: gastos,
        registrosHabito: const [],
        freezeActivoDesdeIso: '2026-12-01',
        currentDate: DateTime(2026, 12, 16, 15, 0),
      );

      final mar15 = snapProtegido.ultimos7Dias.firstWhere((d) => d.fechaIso == '2026-12-15');
      expect(mar15.estado, equals(EstadoDiaHabito.protegido));
      expect(snapProtegido.rachaActual, equals(15));
      expect(snapProtegido.freezesDisponibles, equals(1));
      expect(snapProtegido.diasRecuperables.any((d) => d.fechaIso == '2026-12-15'), isTrue);

      // Ahora recuperamos el 15 dic con puesta al dia -> el Freeze vuelve a 2 y la racha sube a 16
      final snapRecuperado = HabitoEngine.evaluar(
        gastos: gastos,
        registrosHabito: const [
          HabitoDiaRecord(
            fecha: '2026-12-15',
            sinGasto: true,
            recuperadoModo: HabitoDiaRecord.modoSinGasto,
            recuperadoEn: '2026-12-16',
            creadoEn: '2026-12-16T16:00:00.000',
            actualizadoEn: '2026-12-16T16:00:00.000',
          ),
        ],
        freezeActivoDesdeIso: '2026-12-01',
        currentDate: DateTime(2026, 12, 16, 16, 5),
      );

      final mar15Rec = snapRecuperado.ultimos7Dias.firstWhere((d) => d.fechaIso == '2026-12-15');
      expect(mar15Rec.estado, equals(EstadoDiaHabito.sinGasto));
      expect(mar15Rec.fueRecuperado, isTrue);
      expect(snapRecuperado.freezesDisponibles, equals(2));
      expect(snapRecuperado.rachaActual, equals(16));
    });

    test('6. Puesta al dia: tope 2 dias por semana L..D y no avanza el contador 0/7 de Freeze', () {
      // 5 dias activos + 2 dias recuperados -> racha 7, pero progresoFreezeDias = 5 (no llega a 7 ni gana freeze)
      final gastos = <HabitoGastoInput>[
        const HabitoGastoInput(fecha: '2026-12-14', creadoEn: '2026-12-14T10:00:00.000'),
        const HabitoGastoInput(fecha: '2026-12-15', creadoEn: '2026-12-15T10:00:00.000'),
        const HabitoGastoInput(fecha: '2026-12-16', creadoEn: '2026-12-16T10:00:00.000'),
        const HabitoGastoInput(fecha: '2026-12-19', creadoEn: '2026-12-19T10:00:00.000'),
        const HabitoGastoInput(fecha: '2026-12-20', creadoEn: '2026-12-20T10:00:00.000'),
      ];
      final registros = <HabitoDiaRecord>[
        const HabitoDiaRecord(
          fecha: '2026-12-17',
          sinGasto: true,
          recuperadoModo: HabitoDiaRecord.modoSinGasto,
          recuperadoEn: '2026-12-19',
          creadoEn: '2026-12-19T12:00:00.000',
          actualizadoEn: '2026-12-19T12:00:00.000',
        ),
        const HabitoDiaRecord(
          fecha: '2026-12-18',
          sinGasto: false,
          recuperadoModo: HabitoDiaRecord.modoGasto,
          recuperadoEn: '2026-12-19',
          gastoUuid: 'g-18',
          creadoEn: '2026-12-19T12:05:00.000',
          actualizadoEn: '2026-12-19T12:05:00.000',
        ),
      ];

      final snap = HabitoEngine.evaluar(
        gastos: gastos,
        registrosHabito: registros,
        freezeActivoDesdeIso: '2026-12-14',
        currentDate: DateTime(2026, 12, 20, 14, 0),
      );

      expect(snap.rachaActual, equals(7));
      expect(snap.freezesDisponibles, equals(0));
      expect(snap.progresoFreezeDias, equals(5));
      expect(snap.diasRecuperadosEstaSemana, equals(2));
      expect(snap.puestaAlDiaDisponibleEstaSemana, isFalse);
    });

    test('7. Hitos de constancia calculan el siguiente objetivo correctamente', () {
      expect(HabitoEngine.calcularSiguienteHito(0), equals(3));
      expect(HabitoEngine.calcularSiguienteHito(2), equals(3));
      expect(HabitoEngine.calcularSiguienteHito(3), equals(7));
      expect(HabitoEngine.calcularSiguienteHito(7), equals(14));
      expect(HabitoEngine.calcularSiguienteHito(30), equals(60));
      expect(HabitoEngine.calcularSiguienteHito(365), equals(365));
    });

    test('8. Lunes con racha de 10 dias entrega ultimos7Dias con 6 dias previos llenos y historial completo', () {
      final gastos = <HabitoGastoInput>[];
      // 10 dias: 11 dic .. 20 dic (lunes 21 dic en curso)
      for (int d = 11; d <= 20; d++) {
        final iso = '2026-12-${d.toString().padLeft(2, '0')}';
        gastos.add(HabitoGastoInput(fecha: iso, creadoEn: '${iso}T10:00:00.000'));
      }

      final snap = HabitoEngine.evaluar(
        gastos: gastos,
        registrosHabito: const [],
        freezeActivoDesdeIso: '2026-12-11',
        currentDate: DateTime(2026, 12, 21, 9, 0), // Lunes
      );

      expect(snap.rachaActual, equals(10));
      expect(snap.primerDiaActivoIso, equals('2026-12-11'));
      expect(snap.historial.length, equals(11)); // 11 dic .. 21 dic
      expect(snap.ultimos7Dias.length, equals(7));
      expect(snap.ultimos7Dias.first.fechaIso, equals('2026-12-15'));
      expect(snap.ultimos7Dias.last.fechaIso, equals('2026-12-21'));
      expect(snap.ultimos7Dias.last.esHoy, isTrue);
      // Los 6 dias previos estan registrados (sin efecto "lunes vacio")
      expect(
        snap.ultimos7Dias.take(6).every((d) => d.estado == EstadoDiaHabito.registrado),
        isTrue,
      );
    });
  });
}
