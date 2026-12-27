import 'periodo_observado.dart';
import 'savings_health_models.dart';

class SavingsHealthCalculator {
  static SavingsHealthSnapshot calculate({
    required double presupuestoGeneral,
    required double metaAhorro,
    required double gastoAcumulado,
    required int diaActual,
    required int diasTotalesMes,
    String moneda = 'USD',
    int diasGraciaInicioMes = 3,
    PeriodoObservado? periodoObservado,
    double? gastoEnVentana,
    double compromisosPorPagar = 0.0,
  }) {
    final gen = presupuestoGeneral >= 0 ? presupuestoGeneral : 0.0;
    final metaClamped = metaAhorro >= 0 ? (metaAhorro > gen ? gen : metaAhorro) : 0.0;
    final limite = (gen - metaClamped).clamp(0.0, double.infinity);
    final gasto = gastoAcumulado >= 0 ? gastoAcumulado : 0.0;
    final compromisos = compromisosPorPagar > 0 ? compromisosPorPagar : 0.0;
    final disponible = (limite - gasto - compromisos).clamp(0.0, double.infinity);

    final totalDias = periodoObservado != null
        ? (periodoObservado.diasTotalesMes > 0 ? periodoObservado.diasTotalesMes : 30)
        : (diasTotalesMes > 0 ? diasTotalesMes : 30);

    if (periodoObservado != null) {
      final diasObs = periodoObservado.diasObservados;
      final gastoVentana = (gastoEnVentana ?? gasto).clamp(0.0, double.infinity);
      final gastoDiario = diasObs > 0 ? (gastoVentana / diasObs) : 0.0;
      final proyeccionConfiable = periodoObservado.proyeccionConfiable;
      final motivoSinProyeccion = periodoObservado.motivoSinProyeccion;

      double gastoProyectado = 0.0;
      if (proyeccionConfiable && diasObs > 0) {
        if (periodoObservado.esNormal &&
            (gastoVentana - gasto).abs() < 1e-9 &&
            (diasObs + periodoObservado.diasRestantesFuturos) == totalDias) {
          gastoProyectado = gastoDiario * totalDias;
        } else {
          gastoProyectado =
              gasto + (gastoDiario * periodoObservado.diasRestantesFuturos);
        }
      }

      SavingsGoalStatus status;
      if (metaClamped <= 0) {
        status = SavingsGoalStatus.sinMeta;
      } else if (gasto > limite) {
        status = SavingsGoalStatus.comprometida;
      } else if (!proyeccionConfiable) {
        status = SavingsGoalStatus.indeterminado;
      } else if (gastoProyectado > limite) {
        status = SavingsGoalStatus.enRiesgo;
      } else {
        status = SavingsGoalStatus.protegida;
      }

      return SavingsHealthSnapshot(
        presupuestoGeneral: gen,
        metaAhorro: metaClamped,
        limiteParaGastar: limite,
        gastoAcumulado: gasto,
        disponibleParaGastar: disponible,
        diasTranscurridos: diasObs,
        diasTotalesMes: totalDias,
        gastoDiarioPromedio: gastoDiario,
        gastoProyectadoFinDeMes: gastoProyectado,
        status: status,
        moneda: moneda,
        proyeccionConfiable: proyeccionConfiable,
        motivoSinProyeccion: motivoSinProyeccion,
      );
    }

    final diasValidos = diaActual.clamp(1, totalDias);

    final gastoDiario = diasValidos > 0 ? (gasto / diasValidos) : 0.0;
    final gastoProyectado = gastoDiario * totalDias;

    SavingsGoalStatus status;
    if (metaClamped <= 0) {
      status = SavingsGoalStatus.sinMeta;
    } else if (gasto > limite) {
      status = SavingsGoalStatus.comprometida;
    } else if (diasValidos <= diasGraciaInicioMes) {
      // Periodo de gracia para evitar falsas alarmas por compras de inicio de mes
      status = SavingsGoalStatus.protegida;
    } else if (gastoProyectado > limite) {
      status = SavingsGoalStatus.enRiesgo;
    } else {
      status = SavingsGoalStatus.protegida;
    }

    return SavingsHealthSnapshot(
      presupuestoGeneral: gen,
      metaAhorro: metaClamped,
      limiteParaGastar: limite,
      gastoAcumulado: gasto,
      disponibleParaGastar: disponible,
      diasTranscurridos: diasValidos,
      diasTotalesMes: totalDias,
      gastoDiarioPromedio: gastoDiario,
      gastoProyectadoFinDeMes: gastoProyectado,
      status: status,
      moneda: moneda,
    );
  }
}
