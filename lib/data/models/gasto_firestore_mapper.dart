import 'dart:convert';

import '../../core/constants/app_constants.dart';
import 'firestore_parse_utils.dart';
import 'gasto_model.dart';
import 'item_gasto_model.dart';

/// Mapper estático puro para transformar entre [GastoModel] y los documentos de Firestore.
/// - Excluye campos locales de SQLite: id, synced, firestore_id, ruta_foto_local.
/// - Omite campos opcionales con valor null (ej. total_usdt, tasa_usdt, total_eur,
///   tasa_eur, fuente_tasa_cambio, fecha_tasa_cambio, ocr_text, eliminado_en)
///   para evitar que un merge ordinario en Firestore sobrescriba accidentalmente
///   valores remotos existentes con null.
/// - Limpia los items: elimina id y gasto_id para evitar colisiones en la base local.
/// - Normaliza categorías canónicas usando [AppConstants.normalizarCategoria].
/// - Garantiza 'actualizado_en' (nunca null, usando actualizadoEn ?? creadoEn).
/// - Tolera tipos heredados en pull (`Timestamp`, `bool` en `synced`, números como `String`,
///   `items` JSON o con nulos) y sanea rangos/longitudes en push para cumplir `firestore.rules`.
class GastoFirestoreMapper {
  /// Convierte un [GastoModel] al mapa canónico para guardar en Firestore.
  static Map<String, dynamic> toPayload(GastoModel gasto) {
    final safeCreadoEn = FirestoreParseUtils.truncate(
      gasto.creadoEn.trim().isNotEmpty
          ? gasto.creadoEn.trim()
          : DateTime.now().toIso8601String(),
      40,
    );
    final rawActualizado = gasto.actualizadoEn?.trim();
    final safeActualizadoEn = FirestoreParseUtils.truncate(
      (rawActualizado != null && rawActualizado.isNotEmpty) ? rawActualizado : safeCreadoEn,
      40,
    );

    final payload = <String, dynamic>{
      'uuid': FirestoreParseUtils.truncate(gasto.uuid.trim(), 64),
      'fecha': FirestoreParseUtils.sanitizeFechaForWrite(gasto.fecha, safeCreadoEn),
      'comercio': FirestoreParseUtils.truncate(gasto.comercio, 300),
      'moneda': AppConstants.normalizarMoneda(gasto.moneda),
      'total_original': FirestoreParseUtils.sanitizeCentavos(gasto.totalOriginal),
      'total_usd': FirestoreParseUtils.sanitizeCentavos(gasto.totalUsd),
      'tasa_cambio': FirestoreParseUtils.sanitizeDouble(gasto.tasaCambio, fallback: 1.0),
      'categoria': AppConstants.normalizarCategoria(gasto.categoria),
      'creado_en': safeCreadoEn,
      'actualizado_en': safeActualizadoEn,
      'items': gasto.items.take(500).map((item) {
        return <String, dynamic>{
          'descripcion': item.descripcion,
          'cantidad': FirestoreParseUtils.sanitizeDouble(item.cantidad, fallback: 1.0),
          'precio_unitario': FirestoreParseUtils.sanitizeCentavos(item.precioUnitario),
          'total': FirestoreParseUtils.sanitizeCentavos(item.total),
          'categoria': AppConstants.normalizarCategoria(item.categoria),
        };
      }).toList(),
    };

    if (gasto.totalUsdt != null) {
      payload['total_usdt'] = FirestoreParseUtils.sanitizeCentavos(gasto.totalUsdt!);
    }
    if (gasto.totalEur != null) {
      payload['total_eur'] = FirestoreParseUtils.sanitizeCentavos(gasto.totalEur!);
    }
    if (gasto.tasaUsdt != null && gasto.tasaUsdt!.isFinite) {
      payload['tasa_usdt'] = FirestoreParseUtils.sanitizeDouble(gasto.tasaUsdt!);
    }
    if (gasto.tasaEur != null && gasto.tasaEur!.isFinite) {
      payload['tasa_eur'] = FirestoreParseUtils.sanitizeDouble(gasto.tasaEur!);
    }
    if (gasto.fuenteTasaCambio != null) {
      payload['fuente_tasa_cambio'] =
          FirestoreParseUtils.truncate(gasto.fuenteTasaCambio!, 120);
    }
    if (gasto.fechaTasaCambio != null) {
      payload['fecha_tasa_cambio'] =
          FirestoreParseUtils.truncate(gasto.fechaTasaCambio!, 64);
    }
    if (gasto.ocrText != null) {
      payload['ocr_text'] = FirestoreParseUtils.truncate(gasto.ocrText!, 100000);
    }
    if (gasto.eliminadoEn != null) {
      payload['eliminado_en'] = FirestoreParseUtils.truncate(gasto.eliminadoEn!, 40);
    }

    return payload;
  }

  /// Reconstruye un [GastoModel] a partir de los datos de Firestore.
  /// Los ítems quedan con id y gastoId en null para que SQLite asigne los autoincrementales.
  static GastoModel fromPayload(Map<String, dynamic> data, String docId) {
    final items = _parseItems(data['items']);
    final actualizadoEn = FirestoreParseUtils.asIsoTimestamp(data['actualizado_en']);
    final creadoEn = FirestoreParseUtils.asIsoTimestamp(data['creado_en']) ??
        actualizadoEn ??
        DateTime.fromMillisecondsSinceEpoch(0).toIso8601String();

    return GastoModel(
      id: null,
      uuid: docId,
      fecha: FirestoreParseUtils.asFechaIso(data['fecha']),
      comercio: FirestoreParseUtils.asString(data['comercio']) ?? 'Comercio Desconocido',
      moneda: AppConstants.normalizarMoneda(FirestoreParseUtils.asString(data['moneda'])),
      totalOriginal: FirestoreParseUtils.asInt(data['total_original']),
      totalUsd: FirestoreParseUtils.asInt(data['total_usd']),
      totalUsdt: FirestoreParseUtils.asNullableInt(data['total_usdt']),
      totalEur: FirestoreParseUtils.asNullableInt(data['total_eur']),
      tasaCambio: FirestoreParseUtils.asDouble(data['tasa_cambio'], fallback: 1.0),
      tasaUsdt: FirestoreParseUtils.asNullableDouble(data['tasa_usdt']),
      tasaEur: FirestoreParseUtils.asNullableDouble(data['tasa_eur']),
      fuenteTasaCambio: FirestoreParseUtils.asString(data['fuente_tasa_cambio']),
      fechaTasaCambio: FirestoreParseUtils.asString(data['fecha_tasa_cambio']),
      categoria: AppConstants.normalizarCategoria(
        FirestoreParseUtils.asString(data['categoria']),
      ),
      rutaFotoLocal: null,
      creadoEn: creadoEn,
      actualizadoEn: actualizadoEn,
      eliminadoEn: FirestoreParseUtils.asIsoTimestamp(data['eliminado_en']),
      items: items,
      firestoreId: docId,
      synced: 1,
      ocrText: FirestoreParseUtils.asString(data['ocr_text']),
    );
  }

  static List<ItemGastoModel> _parseItems(dynamic raw) {
    List<dynamic> list = const [];
    if (raw is List) {
      list = raw;
    } else if (raw is String) {
      final trimmed = raw.trim();
      if (trimmed.startsWith('[')) {
        try {
          final decoded = jsonDecode(trimmed);
          if (decoded is List) {
            list = decoded;
          }
        } catch (_) {
          return const [];
        }
      }
    }

    final result = <ItemGastoModel>[];
    for (final entry in list) {
      if (entry is! Map) continue;
      result.add(
        ItemGastoModel(
          id: null,
          gastoId: null,
          descripcion: FirestoreParseUtils.asString(entry['descripcion']) ?? '',
          cantidad: FirestoreParseUtils.asDouble(entry['cantidad'], fallback: 1.0),
          precioUnitario: FirestoreParseUtils.asInt(entry['precio_unitario']),
          total: FirestoreParseUtils.asInt(entry['total']),
          categoria: AppConstants.normalizarCategoria(
            FirestoreParseUtils.asString(entry['categoria']),
          ),
        ),
      );
    }
    return result;
  }
}
