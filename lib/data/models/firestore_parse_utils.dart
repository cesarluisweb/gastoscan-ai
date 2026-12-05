/// Utilidades puras para parsear y sanear documentos de Firestore sin lanzar
/// `TypeError` ni `invalid-argument` ante formatos heredados o corruptos.
class FirestoreParseUtils {
  FirestoreParseUtils._();

  static final RegExp _isoDateRegex = RegExp(r'^\d{4}-\d{2}-\d{2}$');

  /// Extrae un [DateTime] desde `DateTime` o cualquier objeto con `.toDate()`
  /// (como `Timestamp` de `cloud_firestore`) sin acoplar el modelo al SDK.
  static DateTime? _tryExtractDateTime(dynamic value) {
    if (value == null) return null;
    if (value is DateTime) return value;
    try {
      final dynamic result = (value as dynamic).toDate();
      if (result is DateTime) return result;
    } catch (_) {
      // No expone .toDate(); se ignora de forma controlada.
    }
    return null;
  }

  /// Convierte de forma segura un campo dinámico a [String] no vacío o `null`.
  static String? asString(dynamic value) {
    if (value == null) return null;
    if (value is String) return value;
    final dt = _tryExtractDateTime(value);
    if (dt != null) return dt.toIso8601String();
    if (value is num || value is bool) return value.toString();
    return null;
  }

  /// Convierte de forma segura un campo temporal (`String`, `Timestamp`,
  /// `DateTime`, o epoch en milisegundos) a cadena ISO-8601.
  static String? asIsoTimestamp(dynamic value) {
    if (value == null) return null;
    if (value is String) {
      final trimmed = value.trim();
      return trimmed.isEmpty ? null : trimmed;
    }
    final dt = _tryExtractDateTime(value);
    if (dt != null) return dt.toIso8601String();
    if (value is int) {
      return DateTime.fromMillisecondsSinceEpoch(value).toIso8601String();
    }
    return null;
  }

  /// Convierte de forma segura una fecha a formato `YYYY-MM-DD` o cadena vacía.
  static String asFechaIso(dynamic value) {
    if (value == null) return '';
    if (value is String) {
      final trimmed = value.trim();
      if (_isoDateRegex.hasMatch(trimmed)) return trimmed;
      final parsed = DateTime.tryParse(trimmed);
      if (parsed != null) return _formatDate(parsed);
      return trimmed;
    }
    final dt = _tryExtractDateTime(value);
    if (dt != null) return _formatDate(dt);
    return '';
  }

  /// Convierte un valor dinámico a [int] nullable sin lanzar `TypeError`.
  static int? asNullableInt(dynamic value) {
    if (value == null) return null;
    if (value is int) return value;
    if (value is double) return value.isFinite ? value.toInt() : null;
    if (value is bool) return value ? 1 : 0;
    if (value is String) {
      final trimmed = value.trim();
      if (trimmed.isEmpty) return null;
      final asInt = int.tryParse(trimmed);
      if (asInt != null) return asInt;
      final asDouble = double.tryParse(trimmed.replaceAll(',', '.'));
      if (asDouble != null && asDouble.isFinite) return asDouble.toInt();
    }
    return null;
  }

  /// Convierte un valor dinámico a [int] con valor de respaldo.
  static int asInt(dynamic value, {int fallback = 0}) {
    return asNullableInt(value) ?? fallback;
  }

  /// Convierte un valor dinámico a [double] finito nullable sin lanzar `TypeError`.
  static double? asNullableDouble(dynamic value) {
    if (value == null) return null;
    if (value is num) {
      final d = value.toDouble();
      return d.isFinite ? d : null;
    }
    if (value is String) {
      final trimmed = value.trim();
      if (trimmed.isEmpty) return null;
      final parsed = double.tryParse(trimmed.replaceAll(',', '.'));
      if (parsed != null && parsed.isFinite) return parsed;
    }
    return null;
  }

  /// Convierte un valor dinámico a [double] finito con valor de respaldo.
  static double asDouble(dynamic value, {double fallback = 0.0}) {
    return asNullableDouble(value) ?? fallback;
  }

  /// Sanea un [double] para cumplir las reglas de Firestore (`[min, max]` y finito).
  static double sanitizeDouble(
    double value, {
    double fallback = 0.0,
    double min = 0.0,
    double max = 1000000000.0,
  }) {
    if (!value.isFinite) return fallback;
    if (value < min) return min;
    if (value > max) return max;
    return value;
  }

  /// Sanea un entero en centavos al rango válido de `firestore.rules` (`[0, 10^11]`).
  static int sanitizeCentavos(int value) {
    if (value < 0) return 0;
    if (value > 100000000000) return 100000000000;
    return value;
  }

  /// Recorta un [String] a [maxLength] caracteres para cumplir `firestore.rules`.
  static String truncate(String value, int maxLength) {
    if (value.length <= maxLength) return value;
    return value.substring(0, maxLength);
  }

  /// Garantiza una fecha `YYYY-MM-DD` válida para escritura en Firestore.
  static String sanitizeFechaForWrite(String fecha, String fallbackIsoTimestamp) {
    final trimmed = fecha.trim();
    if (_isoDateRegex.hasMatch(trimmed)) return trimmed;
    final parsedFecha = DateTime.tryParse(trimmed);
    if (parsedFecha != null) return _formatDate(parsedFecha);
    final parsedFallback = DateTime.tryParse(fallbackIsoTimestamp.trim());
    if (parsedFallback != null) return _formatDate(parsedFallback);
    return _formatDate(DateTime.now());
  }

  static String _formatDate(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }
}
