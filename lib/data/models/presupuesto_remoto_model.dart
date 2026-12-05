import '../../core/constants/app_constants.dart';
import 'firestore_parse_utils.dart';

/// Modelo tipado para normalizar documentos de presupuestos provenientes de Firestore.
class PresupuestoRemotoModel {
  final int anio;
  final int mes;
  final double general;
  final double metaAhorro;
  final String moneda;
  final Map<String, double> categorias;
  final String actualizadoEn;

  const PresupuestoRemotoModel({
    required this.anio,
    required this.mes,
    required this.general,
    required this.metaAhorro,
    required this.moneda,
    required this.categorias,
    required this.actualizadoEn,
  });

  /// Parsea y normaliza un documento de presupuesto de Firestore.
  /// Si el timestamp actualizado_en falta, usa creado_en o la época Unix (nunca DateTime.now()).
  /// Tolera tipos heredados (`Timestamp`, números como `String`, etc.) sin lanzar `TypeError`.
  factory PresupuestoRemotoModel.fromFirestore(Map<String, dynamic> data, String docId) {
    int parsedAnio = FirestoreParseUtils.asInt(data['anio']);
    int parsedMes = FirestoreParseUtils.asInt(data['mes']);

    // Si anio o mes no vienen en el mapa, intentar extraerlos del docId (ej. "2026_10")
    if ((parsedAnio == 0 || parsedMes == 0) && docId.contains('_')) {
      final parts = docId.split('_');
      if (parts.length >= 2) {
        parsedAnio = int.tryParse(parts[0]) ?? parsedAnio;
        parsedMes = int.tryParse(parts[1]) ?? parsedMes;
      }
    }

    final cats = <String, double>{};
    if (data['categorias'] is Map) {
      (data['categorias'] as Map).forEach((k, v) {
        final monto = FirestoreParseUtils.asNullableDouble(v);
        if (monto != null && monto > 0) {
          final catNorm = AppConstants.normalizarCategoria(k.toString());
          cats[catNorm] = (cats[catNorm] ?? 0.0) + monto;
        }
      });
    }

    final actEn = FirestoreParseUtils.asIsoTimestamp(data['actualizado_en']) ??
        FirestoreParseUtils.asIsoTimestamp(data['creado_en']) ??
        DateTime.fromMillisecondsSinceEpoch(0).toIso8601String();

    return PresupuestoRemotoModel(
      anio: parsedAnio,
      mes: parsedMes,
      general: FirestoreParseUtils.asDouble(data['presupuesto_general']),
      metaAhorro: FirestoreParseUtils.asDouble(data['meta_ahorro']),
      moneda: AppConstants.normalizarMoneda(FirestoreParseUtils.asString(data['moneda'])),
      categorias: cats,
      actualizadoEn: actEn,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'anio': anio,
      'mes': mes,
      'presupuesto_general': general,
      'meta_ahorro': metaAhorro,
      'moneda': moneda,
      'categorias': categorias,
      'actualizado_en': actualizadoEn,
    };
  }
}
