import '../../core/constants/app_constants.dart';
import '../commitments/commitment_models.dart';
import '../radar/price_radar_models.dart';

/// Identificador canónico del formato de respaldo completo de Rinde Más (`BACKUP-01`).
const String kBackupFormatId = 'rindemas-respaldo';

/// Versión actual del formato de respaldo.
const int kBackupFormatVersion = 1;

/// Límites duros de seguridad para deserialización de respaldos.
class BackupLimits {
  static const int maxUuidLength = 64;
  static const int maxComercioLength = 300;
  static const int maxOcrTextLength = 10000;
  static const int maxItemsPerGasto = 500;
  static const int maxCentsAmount = 100000000000;
  static const int maxGastos = 50000;
  static const int maxPresupuestos = 1200;
  static const int maxShoppingItems = 10000;
  static const int maxHabitoDias = 20000;
  static const int maxHabitoMeta = 100;

  static final RegExp validUuidPattern = RegExp(r'^[A-Za-z0-9_-]{1,64}$');
  static final RegExp validIsoDatePattern = RegExp(r'^\d{4}-\d{2}-\d{2}$');
  static final RegExp validArchivePhotoPattern = RegExp(
    r'^fotos/([A-Za-z0-9_-]{1,64})\.(jpg|jpeg|png|webp)$',
    caseSensitive: false,
  );
  static const Set<String> validMonedas = {'USD', 'VES', 'USDT', 'EUR'};
  static const Set<String> validHabitoMetaClaves = {'freeze_activo_desde'};
  static const Set<String> validPhotoExtensions = {'jpg', 'jpeg', 'png', 'webp'};

  /// Valida formato `YYYY-MM-DD` y existencia real en calendario gregoriano.
  static bool isValidCalendarDate(String value) {
    if (!validIsoDatePattern.hasMatch(value)) return false;
    final parts = value.split('-');
    final year = int.tryParse(parts[0]);
    final month = int.tryParse(parts[1]);
    final day = int.tryParse(parts[2]);
    if (year == null || month == null || day == null) return false;
    if (year < 2000 || year > 2100 || month < 1 || month > 12 || day < 1 || day > 31) {
      return false;
    }
    final dt = DateTime.utc(year, month, day);
    return dt.year == year && dt.month == month && dt.day == day;
  }

  static bool isValidUuid(String value) => validUuidPattern.hasMatch(value);

  static String? normalizeMoneda(String? raw) {
    if (raw == null) return null;
    final upper = raw.trim().toUpperCase();
    return validMonedas.contains(upper) ? upper : null;
  }

  /// Extrae extensión normalizada en minúsculas si es soportada.
  static String? extractSupportedExtension(String pathOrName) {
    final dot = pathOrName.lastIndexOf('.');
    if (dot < 0 || dot == pathOrName.length - 1) return null;
    final ext = pathOrName.substring(dot + 1).toLowerCase();
    return validPhotoExtensions.contains(ext) ? ext : null;
  }
}

/// Error estructurado con mensaje seguro para el usuario (sin trazas ni PII).
class BackupFormatException implements Exception {
  final String code;
  final String userMessage;

  const BackupFormatException(this.code, this.userMessage);

  @override
  String toString() => 'BackupFormatException($code): $userMessage';
}

class BackupManifest {
  final String formato;
  final int versionFormato;
  final int esquemaSqlite;
  final String appVersion;
  final String exportadoEn;
  final Map<String, int> conteos;
  final String datosSha256;

  const BackupManifest({
    required this.formato,
    required this.versionFormato,
    required this.esquemaSqlite,
    required this.appVersion,
    required this.exportadoEn,
    required this.conteos,
    required this.datosSha256,
  });

  Map<String, dynamic> toJson() => {
        'formato': formato,
        'version_formato': versionFormato,
        'esquema_sqlite': esquemaSqlite,
        'app_version': appVersion,
        'exportado_en': exportadoEn,
        'conteos': conteos,
        'datos_sha256': datosSha256,
      };

  factory BackupManifest.fromJson(Map<String, dynamic> json) {
    final formato = json['formato'];
    if (formato is! String || formato != kBackupFormatId) {
      throw const BackupFormatException(
        'invalid_format',
        'Este archivo no corresponde a un respaldo válido de Rinde Más.',
      );
    }

    final version = _asInt(json['version_formato']);
    if (version == null || version < 1) {
      throw const BackupFormatException(
        'invalid_version',
        'La versión del respaldo no es válida.',
      );
    }
    if (version > kBackupFormatVersion) {
      throw BackupFormatException(
        'unsupported_future_version',
        'Este respaldo fue creado con una versión más reciente de Rinde Más (v$version). Actualiza la app antes de restaurarlo.',
      );
    }

    final esquema = _asInt(json['esquema_sqlite']);
    if (esquema == null || esquema < 1) {
      throw const BackupFormatException(
        'invalid_schema',
        'El manifiesto del respaldo tiene un esquema inválido.',
      );
    }

    final appVersion = json['app_version'];
    final exportadoEn = json['exportado_en'];
    final datosSha256 = json['datos_sha256'];
    if (appVersion is! String ||
        exportadoEn is! String ||
        datosSha256 is! String ||
        datosSha256.trim().isEmpty) {
      throw const BackupFormatException(
        'missing_manifest_fields',
        'El manifiesto del respaldo está incompleto o dañado.',
      );
    }

    final rawConteos = json['conteos'];
    if (rawConteos is! Map) {
      throw const BackupFormatException(
        'invalid_counts',
        'El manifiesto del respaldo no contiene conteos válidos.',
      );
    }
    final conteos = <String, int>{};
    for (final entry in rawConteos.entries) {
      final count = _asInt(entry.value);
      if (entry.key is! String || count == null || count < 0) {
        throw const BackupFormatException(
          'invalid_counts',
          'Los conteos del manifiesto están dañados.',
        );
      }
      conteos[entry.key as String] = count;
    }

    return BackupManifest(
      formato: formato,
      versionFormato: version,
      esquemaSqlite: esquema,
      appVersion: appVersion,
      exportadoEn: exportadoEn,
      conteos: conteos,
      datosSha256: datosSha256.trim().toLowerCase(),
    );
  }
}

class BackupItemGasto {
  final String descripcion;
  final double cantidad;
  final int precioUnitario;
  final int total;
  final String categoria;

  const BackupItemGasto({
    required this.descripcion,
    required this.cantidad,
    required this.precioUnitario,
    required this.total,
    required this.categoria,
  });

  Map<String, dynamic> toJson() => {
        'descripcion': descripcion,
        'cantidad': cantidad,
        'precio_unitario': precioUnitario,
        'total': total,
        'categoria': categoria,
      };
}

class BackupGasto {
  final String uuid;
  final String fecha;
  final String comercio;
  final String moneda;
  final int totalOriginal;
  final int totalUsd;
  final int? totalUsdt;
  final int? totalEur;
  final double tasaCambio;
  final double? tasaUsdt;
  final double? tasaEur;
  final String? fuenteTasaCambio;
  final String? fechaTasaCambio;
  final String categoria;
  final String creadoEn;
  final String? actualizadoEn;
  final String? ocrText;
  final String? foto;
  final String? fotoSha256;

  /// Ruta local transitoria usada únicamente al empaquetar el ZIP.
  /// Nunca se serializa en `datos.json`.
  final String? localSourcePhotoPath;

  final List<BackupItemGasto> items;

  const BackupGasto({
    required this.uuid,
    required this.fecha,
    required this.comercio,
    required this.moneda,
    required this.totalOriginal,
    required this.totalUsd,
    this.totalUsdt,
    this.totalEur,
    required this.tasaCambio,
    this.tasaUsdt,
    this.tasaEur,
    this.fuenteTasaCambio,
    this.fechaTasaCambio,
    required this.categoria,
    required this.creadoEn,
    this.actualizadoEn,
    this.ocrText,
    this.foto,
    this.fotoSha256,
    this.localSourcePhotoPath,
    this.items = const [],
  });

  BackupGasto withArchivePhoto({required String? foto, required String? fotoSha256}) {
    return BackupGasto(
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
      fuenteTasaCambio: fuenteTasaCambio,
      fechaTasaCambio: fechaTasaCambio,
      categoria: categoria,
      creadoEn: creadoEn,
      actualizadoEn: actualizadoEn,
      ocrText: ocrText,
      foto: foto,
      fotoSha256: fotoSha256,
      localSourcePhotoPath: localSourcePhotoPath,
      items: items,
    );
  }

  Map<String, dynamic> toJson() => {
        'uuid': uuid,
        'fecha': fecha,
        'comercio': comercio,
        'moneda': moneda,
        'total_original': totalOriginal,
        'total_usd': totalUsd,
        if (totalUsdt != null) 'total_usdt': totalUsdt,
        if (totalEur != null) 'total_eur': totalEur,
        'tasa_cambio': tasaCambio,
        if (tasaUsdt != null) 'tasa_usdt': tasaUsdt,
        if (tasaEur != null) 'tasa_eur': tasaEur,
        if (fuenteTasaCambio != null) 'fuente_tasa_cambio': fuenteTasaCambio,
        if (fechaTasaCambio != null) 'fecha_tasa_cambio': fechaTasaCambio,
        'categoria': categoria,
        'creado_en': creadoEn,
        if (actualizadoEn != null) 'actualizado_en': actualizadoEn,
        if (ocrText != null) 'ocr_text': ocrText,
        if (foto != null) 'foto': foto,
        if (fotoSha256 != null) 'foto_sha256': fotoSha256,
        'items': items.map((i) => i.toJson()).toList(),
      };
}

class BackupCategoria {
  final String nombre;
  final double presupuestoMensual;

  const BackupCategoria({
    required this.nombre,
    required this.presupuestoMensual,
  });

  Map<String, dynamic> toJson() => {
        'nombre': nombre,
        'presupuesto_mensual': presupuestoMensual,
      };
}

class BackupPresupuestoMensual {
  final int anio;
  final int mes;
  final double presupuestoGeneral;
  final double metaAhorro;
  final String moneda;
  final String? actualizadoEn;
  final Map<String, double> categorias;

  const BackupPresupuestoMensual({
    required this.anio,
    required this.mes,
    required this.presupuestoGeneral,
    required this.metaAhorro,
    required this.moneda,
    this.actualizadoEn,
    this.categorias = const {},
  });

  String get monthKey => '$anio-${mes.toString().padLeft(2, '0')}';

  Map<String, dynamic> toJson() => {
        'anio': anio,
        'mes': mes,
        'presupuesto_general': presupuestoGeneral,
        'meta_ahorro': metaAhorro,
        'moneda': moneda,
        if (actualizadoEn != null) 'actualizado_en': actualizadoEn,
        'categorias': categorias,
      };
}

class BackupShoppingItem {
  final String name;
  final int isPurchased;
  final String? gastoUuid;
  final String createdAt;

  const BackupShoppingItem({
    required this.name,
    required this.isPurchased,
    this.gastoUuid,
    required this.createdAt,
  });

  String get dedupKey => '${name.trim().toLowerCase()}|${createdAt.trim()}';

  Map<String, dynamic> toJson() => {
        'name': name,
        'is_purchased': isPurchased,
        if (gastoUuid != null) 'gasto_uuid': gastoUuid,
        'created_at': createdAt,
      };
}

class BackupHabitoDia {
  final String fecha;
  final int sinGasto;
  final String? recuperadoModo;
  final String? recuperadoEn;
  final String? gastoUuid;
  final String creadoEn;
  final String actualizadoEn;

  const BackupHabitoDia({
    required this.fecha,
    required this.sinGasto,
    this.recuperadoModo,
    this.recuperadoEn,
    this.gastoUuid,
    required this.creadoEn,
    required this.actualizadoEn,
  });

  Map<String, dynamic> toJson() => {
        'fecha': fecha,
        'sin_gasto': sinGasto,
        if (recuperadoModo != null) 'recuperado_modo': recuperadoModo,
        if (recuperadoEn != null) 'recuperado_en': recuperadoEn,
        if (gastoUuid != null) 'gasto_uuid': gastoUuid,
        'creado_en': creadoEn,
        'actualizado_en': actualizadoEn,
      };
}

class BackupHabitoMeta {
  final String clave;
  final String valor;
  final String actualizadoEn;

  const BackupHabitoMeta({
    required this.clave,
    required this.valor,
    required this.actualizadoEn,
  });

  Map<String, dynamic> toJson() => {
        'clave': clave,
        'valor': valor,
        'actualizado_en': actualizadoEn,
      };
}

/// Documento completo del respaldo (`datos.json`).
class BackupDocument {
  final int esquemaSqlite;
  final List<BackupGasto> gastos;
  final List<BackupCategoria> categorias;
  final List<BackupPresupuestoMensual> presupuestos;
  final List<BackupShoppingItem> shoppingItems;
  final List<BackupHabitoDia> habitoDias;
  final List<BackupHabitoMeta> habitoMeta;
  final List<GastoFijoModel> gastosFijos;
  final List<GastoFijoOcurrenciaModel> gastosFijosOcurrencias;
  final List<RadarObservationModel> radarObservaciones;

  /// Conteo de categorías normalizadas al parsear (no bloqueante, informativo).
  final int remappedCategoriesCount;

  /// Advertencias no bloqueantes (ej. filas ignoradas por `eliminado_en` o límites de nube).
  final List<String> warnings;

  const BackupDocument({
    required this.esquemaSqlite,
    required this.gastos,
    required this.categorias,
    required this.presupuestos,
    required this.shoppingItems,
    required this.habitoDias,
    required this.habitoMeta,
    this.gastosFijos = const [],
    this.gastosFijosOcurrencias = const [],
    this.radarObservaciones = const [],
    this.remappedCategoriesCount = 0,
    this.warnings = const [],
  });

  int get totalItems => gastos.fold<int>(0, (sum, g) => sum + g.items.length);

  int get totalPhotos => gastos.where((g) => g.foto != null && g.foto!.isNotEmpty).length;

  Map<String, int> buildConteos() => {
        'gastos': gastos.length,
        'items': totalItems,
        'fotos': totalPhotos,
        'categorias': categorias.length,
        'presupuestos': presupuestos.length,
        'shopping_items': shoppingItems.length,
        'habito_dias': habitoDias.length,
        'habito_meta': habitoMeta.length,
        if (gastosFijos.isNotEmpty) 'gastos_fijos': gastosFijos.length,
        if (gastosFijosOcurrencias.isNotEmpty)
          'gastos_fijos_ocurrencias': gastosFijosOcurrencias.length,
        if (radarObservaciones.isNotEmpty)
          'radar_observaciones': radarObservaciones.length,
      };

  Map<String, dynamic> toJson() => {
        'esquema_sqlite': esquemaSqlite,
        'gastos': gastos.map((g) => g.toJson()).toList(),
        'categorias': categorias.map((c) => c.toJson()).toList(),
        'presupuestos_mensuales': presupuestos.map((p) => p.toJson()).toList(),
        'shopping_items': shoppingItems.map((s) => s.toJson()).toList(),
        'habito_dias': habitoDias.map((h) => h.toJson()).toList(),
        'habito_meta': habitoMeta.map((m) => m.toJson()).toList(),
        if (gastosFijos.isNotEmpty)
          'gastos_fijos': gastosFijos.map((f) => f.toFirestoreMap()).toList(),
        if (gastosFijosOcurrencias.isNotEmpty)
          'gastos_fijos_ocurrencias':
              gastosFijosOcurrencias.map((o) => o.toFirestoreMap()).toList(),
        if (radarObservaciones.isNotEmpty)
          'radar_observaciones':
              radarObservaciones.map((r) => r.toBackupJson()).toList(),
      };

  /// Deserialización estricta con límites duros de seguridad y normalización defensiva.
  factory BackupDocument.fromJson(Map<String, dynamic> json, {int? manifestEsquemaSqlite}) {
    final warnings = <String>[];
    int remappedCategories = 0;

    final esquema = _asInt(json['esquema_sqlite']) ?? manifestEsquemaSqlite;
    if (esquema == null || esquema < 1) {
      throw const BackupFormatException(
        'invalid_schema',
        'El respaldo no especifica una versión de esquema válida.',
      );
    }

    // 1. Gastos
    final rawGastos = json['gastos'];
    if (rawGastos is! List) {
      throw const BackupFormatException(
        'invalid_gastos',
        'La sección de gastos del respaldo está dañada.',
      );
    }
    if (rawGastos.length > BackupLimits.maxGastos) {
      throw const BackupFormatException(
        'too_many_gastos',
        'El respaldo supera el límite máximo de gastos permitidos.',
      );
    }

    final seenUuids = <String>{};
    final gastos = <BackupGasto>[];

    for (var i = 0; i < rawGastos.length; i++) {
      final raw = rawGastos[i];
      if (raw is! Map) {
        throw BackupFormatException(
          'invalid_gasto_row',
          'Registro de gasto #${i + 1} con formato inválido.',
        );
      }

      // Rechazar/ignorar filas con eliminado_en inyectado
      if (raw['eliminado_en'] != null && raw['eliminado_en'].toString().trim().isNotEmpty) {
        warnings.add('Se omitió 1 registro borrado presente en el archivo.');
        continue;
      }

      final uuid = _requireNonEmptyString(raw['uuid'], 'gasto_uuid');
      if (!BackupLimits.isValidUuid(uuid)) {
        throw const BackupFormatException(
          'invalid_uuid',
          'El respaldo contiene un identificador de gasto inválido.',
        );
      }
      if (!seenUuids.add(uuid)) {
        throw const BackupFormatException(
          'duplicate_uuid',
          'El respaldo contiene gastos con identificadores duplicados.',
        );
      }

      final rawFecha = _requireNonEmptyString(raw['fecha'], 'gasto_fecha');
      final fecha = (rawFecha.length >= 10 &&
              BackupLimits.isValidCalendarDate(rawFecha.substring(0, 10)))
          ? rawFecha.substring(0, 10)
          : rawFecha;
      if (!BackupLimits.isValidCalendarDate(fecha)) {
        throw BackupFormatException(
          'invalid_date',
          'Fecha de gasto inválida en el respaldo ($fecha).',
        );
      }

      final rawComercio = _optionalTrimmedString(raw['comercio']);
      final comercio = (rawComercio == null || rawComercio.isEmpty)
          ? 'Comercio sin nombre'
          : rawComercio;
      if (comercio.length > BackupLimits.maxComercioLength) {
        warnings.add('Un gasto tiene un nombre de comercio más largo que el límite de la nube.');
      }

      final moneda = BackupLimits.normalizeMoneda(raw['moneda']?.toString());
      if (moneda == null) {
        throw const BackupFormatException(
          'invalid_currency',
          'El respaldo contiene una moneda no soportada.',
        );
      }

      final totalOriginal = _requireSafeJsonCents(raw['total_original'], 'total_original');
      final totalUsd = _requireSafeJsonCents(raw['total_usd'], 'total_usd');
      final totalUsdt = _optionalSafeJsonCents(raw['total_usdt'], 'total_usdt');
      final totalEur = _optionalSafeJsonCents(raw['total_eur'], 'total_eur');

      if (totalOriginal < 0 ||
          totalOriginal > BackupLimits.maxCentsAmount ||
          totalUsd < 0 ||
          totalUsd > BackupLimits.maxCentsAmount) {
        warnings.add(
          'Uno o más gastos tienen montos fuera del rango de la nube; se ajustarán al sincronizar.',
        );
      }

      // Acepta tasa_cambio >= 0.0 (incluyendo 1.0 heredada); si una fila heredada tenía < 0, sanea a 0.0
      final rawTasaCambio = _requireFiniteDouble(raw['tasa_cambio'], 'tasa_cambio');
      final tasaCambio = rawTasaCambio < 0 ? 0.0 : rawTasaCambio;
      final rawTasaUsdt = _optionalFiniteDouble(raw['tasa_usdt'], 'tasa_usdt');
      final tasaUsdt = (rawTasaUsdt != null && rawTasaUsdt < 0) ? 0.0 : rawTasaUsdt;
      final rawTasaEur = _optionalFiniteDouble(raw['tasa_eur'], 'tasa_eur');
      final tasaEur = (rawTasaEur != null && rawTasaEur < 0) ? 0.0 : rawTasaEur;

      final rawCat = raw['categoria']?.toString().trim() ?? '';
      final normCat = AppConstants.normalizarCategoria(rawCat);
      if (rawCat.isNotEmpty && rawCat != normCat) {
        remappedCategories++;
      }

      final rawCreadoEn = _optionalTrimmedString(raw['creado_en']);
      final creadoEn = (rawCreadoEn == null || rawCreadoEn.isEmpty)
          ? '${fecha}T00:00:00.000Z'
          : rawCreadoEn;
      final actualizadoEn = _optionalTrimmedString(raw['actualizado_en']);
      final fuenteTasa = _optionalTrimmedString(raw['fuente_tasa_cambio']);
      final fechaTasa = _optionalTrimmedString(raw['fecha_tasa_cambio']);

      final ocrText = _optionalRawString(raw['ocr_text']);
      if (ocrText != null && ocrText.length > BackupLimits.maxOcrTextLength) {
        warnings.add('Un gasto supera el límite de texto OCR de la nube.');
      }

      // Validar referencia de foto si existe
      final foto = _optionalTrimmedString(raw['foto']);
      final fotoSha256 = _optionalTrimmedString(raw['foto_sha256'])?.toLowerCase();
      if (foto != null) {
        final match = BackupLimits.validArchivePhotoPattern.firstMatch(foto);
        if (match == null || match.group(1) != uuid) {
          throw const BackupFormatException(
            'invalid_photo_ref',
            'Una referencia de comprobante en el respaldo no es válida.',
          );
        }
        if (fotoSha256 == null || !RegExp(r'^[a-f0-9]{64}$').hasMatch(fotoSha256)) {
          throw const BackupFormatException(
            'invalid_photo_hash',
            'Un comprobante en el respaldo no tiene firma de integridad válida.',
          );
        }
      }

      // Items
      final rawItems = raw['items'];
      final items = <BackupItemGasto>[];
      if (rawItems != null) {
        if (rawItems is! List) {
          throw const BackupFormatException(
            'invalid_items',
            'Los artículos de un gasto tienen formato inválido.',
          );
        }
        if (rawItems.length > BackupLimits.maxItemsPerGasto) {
          throw const BackupFormatException(
            'too_many_items',
            'Un gasto supera el límite máximo de artículos permitidos.',
          );
        }
        for (final rawItem in rawItems) {
          if (rawItem is! Map) {
            throw const BackupFormatException(
              'invalid_item_row',
              'Un artículo dentro del respaldo tiene formato inválido.',
            );
          }
          final rawDesc = _optionalTrimmedString(rawItem['descripcion']);
          final desc = (rawDesc == null || rawDesc.isEmpty) ? 'Artículo' : rawDesc;
          final cant = _requireFiniteDouble(rawItem['cantidad'], 'item_cantidad');
          final pu = _requireSafeJsonCents(rawItem['precio_unitario'], 'item_precio_unitario');
          final tot = _requireSafeJsonCents(rawItem['total'], 'item_total');
          final rawItemCat = rawItem['categoria']?.toString().trim() ?? '';
          final normItemCat = AppConstants.normalizarCategoria(rawItemCat);
          if (rawItemCat.isNotEmpty && rawItemCat != normItemCat) {
            remappedCategories++;
          }
          items.add(BackupItemGasto(
            descripcion: desc,
            cantidad: cant,
            precioUnitario: pu,
            total: tot,
            categoria: normItemCat,
          ));
        }
      }

      gastos.add(BackupGasto(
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
        fuenteTasaCambio: fuenteTasa,
        fechaTasaCambio: fechaTasa,
        categoria: normCat,
        creadoEn: creadoEn,
        actualizadoEn: actualizadoEn,
        ocrText: ocrText,
        foto: foto,
        fotoSha256: fotoSha256,
        items: items,
      ));
    }

    // 2. Categorías (deduplicadas de forma determinista tras normalizar)
    final categoriasMap = <String, double>{};
    final rawCategorias = json['categorias'];
    if (rawCategorias != null) {
      if (rawCategorias is! List) {
        throw const BackupFormatException('invalid_categorias', 'Sección de categorías dañada.');
      }
      for (final rawCat in rawCategorias) {
        if (rawCat is! Map) {
          throw const BackupFormatException('invalid_categoria_row', 'Categoría con formato inválido.');
        }
        final rawNombre = rawCat['nombre']?.toString().trim() ?? '';
        if (rawNombre.isEmpty) continue;
        final normNombre = AppConstants.normalizarCategoria(rawNombre);
        if (rawNombre != normNombre) {
          remappedCategories++;
        }
        final pres = _optionalNonNegativeFiniteDouble(
              rawCat['presupuesto_mensual'],
              'presupuesto_mensual',
            ) ??
            0.0;
        // Resolución determinista si dos claves normalizan igual: conservar suma si ambos > 0
        categoriasMap[normNombre] = (categoriasMap[normNombre] ?? 0.0) + pres;
      }
    }
    final categorias = categoriasMap.entries
        .map((e) => BackupCategoria(nombre: e.key, presupuestoMensual: e.value))
        .toList();

    // 3. Presupuestos mensuales (agrupados por anio/mes)
    final presupuestos = <BackupPresupuestoMensual>[];
    final seenMonths = <String>{};
    final rawPresupuestos = json['presupuestos_mensuales'];
    if (rawPresupuestos != null) {
      if (rawPresupuestos is! List) {
        throw const BackupFormatException('invalid_presupuestos', 'Sección de presupuestos dañada.');
      }
      if (rawPresupuestos.length > BackupLimits.maxPresupuestos) {
        throw const BackupFormatException(
          'too_many_presupuestos',
          'El respaldo supera el límite máximo de presupuestos.',
        );
      }
      for (final rawP in rawPresupuestos) {
        if (rawP is! Map) {
          throw const BackupFormatException('invalid_presupuesto_row', 'Presupuesto con formato inválido.');
        }
        final anio = _asInt(rawP['anio']);
        final mes = _asInt(rawP['mes']);
        if (anio == null || anio < 2000 || anio > 2100 || mes == null || mes < 1 || mes > 12) {
          throw const BackupFormatException('invalid_presupuesto_period', 'Mes o año de presupuesto inválido.');
        }
        final monthKey = '$anio-${mes.toString().padLeft(2, '0')}';
        if (!seenMonths.add(monthKey)) {
          throw const BackupFormatException(
            'duplicate_presupuesto_month',
            'El respaldo contiene meses de presupuesto duplicados.',
          );
        }
        final moneda = BackupLimits.normalizeMoneda(rawP['moneda']?.toString() ?? 'USD');
        if (moneda == null) {
          throw const BackupFormatException('invalid_presupuesto_currency', 'Moneda de presupuesto inválida.');
        }
        final generalRaw = _requireFiniteDouble(rawP['presupuesto_general'], 'presupuesto_general');
        final general = generalRaw < 0 ? 0.0 : generalRaw;
        final metaRaw = _optionalFiniteDouble(rawP['meta_ahorro'], 'meta_ahorro') ?? 0.0;
        final meta = metaRaw < 0 ? 0.0 : metaRaw;
        final actualizadoEn = _optionalTrimmedString(rawP['actualizado_en']);

        final catBudgets = <String, double>{};
        final rawCats = rawP['categorias'];
        if (rawCats != null) {
          if (rawCats is! Map) {
            throw const BackupFormatException(
              'invalid_presupuesto_cats',
              'Categorías de presupuesto con formato inválido.',
            );
          }
          for (final entry in rawCats.entries) {
            final rawKey = entry.key.toString().trim();
            if (rawKey.isEmpty) continue;
            final normKey = AppConstants.normalizarCategoria(rawKey);
            if (rawKey != normKey) {
              remappedCategories++;
            }
            final valRaw = _requireFiniteDouble(entry.value, 'presupuesto_categoria');
            final val = valRaw < 0 ? 0.0 : valRaw;
            // Determinista: si dos claves colisionan al normalizar, se suman
            catBudgets[normKey] = (catBudgets[normKey] ?? 0.0) + val;
          }
        }

        presupuestos.add(BackupPresupuestoMensual(
          anio: anio,
          mes: mes,
          presupuestoGeneral: general,
          metaAhorro: meta,
          moneda: moneda,
          actualizadoEn: actualizadoEn,
          categorias: catBudgets,
        ));
      }
    }

    // 4. Lista de compras
    final shoppingItems = <BackupShoppingItem>[];
    final rawShopping = json['shopping_items'];
    if (rawShopping != null) {
      if (rawShopping is! List) {
        throw const BackupFormatException('invalid_shopping', 'Sección de lista de compras dañada.');
      }
      if (rawShopping.length > BackupLimits.maxShoppingItems) {
        throw const BackupFormatException(
          'too_many_shopping',
          'La lista de compras supera el límite permitido.',
        );
      }
      for (final rawS in rawShopping) {
        if (rawS is! Map) {
          throw const BackupFormatException('invalid_shopping_row', 'Ítem de compras con formato inválido.');
        }
        final rawName = _optionalTrimmedString(rawS['name']);
        if (rawName == null || rawName.isEmpty) continue;
        final rawFlag = _asInt(rawS['is_purchased']) ?? 0;
        final isPurchased = rawFlag != 0 ? 1 : 0;
        final rawGastoUuid = _optionalTrimmedString(rawS['gasto_uuid']);
        final gastoUuid = (rawGastoUuid != null && BackupLimits.isValidUuid(rawGastoUuid))
            ? rawGastoUuid
            : null;
        final createdAt = _optionalTrimmedString(rawS['created_at']) ?? '1970-01-01T00:00:00.000Z';
        shoppingItems.add(BackupShoppingItem(
          name: rawName,
          isPurchased: isPurchased,
          gastoUuid: gastoUuid,
          createdAt: createdAt,
        ));
      }
    }

    // 5. Hábitos (habito_dias)
    final habitoDias = <BackupHabitoDia>[];
    final seenHabitoFechas = <String>{};
    final rawHabitoDias = json['habito_dias'];
    if (rawHabitoDias != null) {
      if (rawHabitoDias is! List) {
        throw const BackupFormatException('invalid_habito_dias', 'Sección de hábitos dañada.');
      }
      if (rawHabitoDias.length > BackupLimits.maxHabitoDias) {
        throw const BackupFormatException('too_many_habito_dias', 'El historial de hábitos supera el límite permitido.');
      }
      for (final rawH in rawHabitoDias) {
        if (rawH is! Map) {
          throw const BackupFormatException('invalid_habito_row', 'Registro de hábito con formato inválido.');
        }
        if (rawH['eliminado_en'] != null && rawH['eliminado_en'].toString().trim().isNotEmpty) {
          continue;
        }
        final fecha = _requireNonEmptyString(rawH['fecha'], 'habito_fecha');
        if (!BackupLimits.isValidCalendarDate(fecha)) {
          throw BackupFormatException('invalid_habito_date', 'Fecha de hábito inválida ($fecha).');
        }
        if (!seenHabitoFechas.add(fecha)) {
          throw const BackupFormatException('duplicate_habito_date', 'El respaldo contiene fechas de hábito duplicadas.');
        }
        final rawSinGasto = _asInt(rawH['sin_gasto']) ?? 0;
        final sinGasto = rawSinGasto != 0 ? 1 : 0;
        final rawHabUuid = _optionalTrimmedString(rawH['gasto_uuid']);
        final gastoUuid = (rawHabUuid != null && BackupLimits.isValidUuid(rawHabUuid))
            ? rawHabUuid
            : null;
        final creadoEn = _optionalTrimmedString(rawH['creado_en']) ?? '${fecha}T00:00:00.000Z';
        final actualizadoEn = _optionalTrimmedString(rawH['actualizado_en']) ?? creadoEn;
        habitoDias.add(BackupHabitoDia(
          fecha: fecha,
          sinGasto: sinGasto,
          recuperadoModo: _optionalTrimmedString(rawH['recuperado_modo']),
          recuperadoEn: _optionalTrimmedString(rawH['recuperado_en']),
          gastoUuid: gastoUuid,
          creadoEn: creadoEn,
          actualizadoEn: actualizadoEn,
        ));
      }
    }

    // 6. Metadatos de hábitos (habito_meta)
    final habitoMeta = <BackupHabitoMeta>[];
    final seenMetaClaves = <String>{};
    final rawHabitoMeta = json['habito_meta'];
    if (rawHabitoMeta != null) {
      if (rawHabitoMeta is! List) {
        throw const BackupFormatException('invalid_habito_meta', 'Metadatos de hábitos dañados.');
      }
      if (rawHabitoMeta.length > BackupLimits.maxHabitoMeta) {
        throw const BackupFormatException('too_many_habito_meta', 'Demasiados metadatos de hábitos.');
      }
      for (final rawM in rawHabitoMeta) {
        if (rawM is! Map) {
          throw const BackupFormatException('invalid_habito_meta_row', 'Metadato de hábito inválido.');
        }
        final clave = _requireNonEmptyString(rawM['clave'], 'habito_meta_clave');
        if (!BackupLimits.validHabitoMetaClaves.contains(clave)) {
          warnings.add('Se omitió una clave de metadato de hábito desconocida.');
          continue;
        }
        if (!seenMetaClaves.add(clave)) {
          throw const BackupFormatException('duplicate_habito_meta', 'Metadatos de hábitos duplicados.');
        }
        final valor = _requireNonEmptyString(rawM['valor'], 'habito_meta_valor');
        if (clave == 'freeze_activo_desde' && !BackupLimits.isValidCalendarDate(valor)) {
          throw const BackupFormatException('invalid_habito_meta_date', 'Fecha de protección de racha inválida.');
        }
        final actualizadoEn = _requireNonEmptyString(rawM['actualizado_en'], 'habito_meta_actualizado_en');
        habitoMeta.add(BackupHabitoMeta(
          clave: clave,
          valor: valor,
          actualizadoEn: actualizadoEn,
        ));
      }
    }

    // 7. Gastos fijos y ocurrencias (FIN-16, opcional para retrocompatibilidad v1)
    final gastosFijos = <GastoFijoModel>[];
    final rawFijos = json['gastos_fijos'];
    if (rawFijos is List) {
      for (final rawF in rawFijos) {
        if (rawF is! Map) continue;
        final map = Map<String, dynamic>.from(rawF);
        final model = GastoFijoModel.fromMap(map);
        if (model.uuid.isEmpty || model.montoEstimado <= 0 || model.esEliminado) continue;
        gastosFijos.add(model);
      }
    }

    final gastosFijosOcurrencias = <GastoFijoOcurrenciaModel>[];
    final rawOccs = json['gastos_fijos_ocurrencias'];
    if (rawOccs is List) {
      for (final rawO in rawOccs) {
        if (rawO is! Map) continue;
        final map = Map<String, dynamic>.from(rawO);
        final model = GastoFijoOcurrenciaModel.fromMap(map);
        if (model.clave.isEmpty || model.plantillaUuid.isEmpty || model.esEliminado) continue;
        gastosFijosOcurrencias.add(model);
      }
    }

    // 8. Observaciones del Radar de Precios (RADAR-04, opcional para retrocompatibilidad)
    final radarObservaciones = <RadarObservationModel>[];
    final rawRadarObs = json['radar_observaciones'];
    if (rawRadarObs is List) {
      for (final rawR in rawRadarObs) {
        if (rawR is! Map) continue;
        final map = Map<String, dynamic>.from(rawR);
        final model = RadarObservationModel.fromMap(map);
        if (model.uuid.isEmpty ||
            model.descripcion.isEmpty ||
            model.comercio.isEmpty ||
            model.precioUsd <= 0 ||
            model.esEliminado) {
          continue;
        }
        radarObservaciones.add(model);
      }
    }

    return BackupDocument(
      esquemaSqlite: esquema,
      gastos: gastos,
      categorias: categorias,
      presupuestos: presupuestos,
      shoppingItems: shoppingItems,
      habitoDias: habitoDias,
      habitoMeta: habitoMeta,
      gastosFijos: gastosFijos,
      gastosFijosOcurrencias: gastosFijosOcurrencias,
      radarObservaciones: radarObservaciones,
      remappedCategoriesCount: remappedCategories,
      warnings: warnings,
    );
  }
}

int? _asInt(dynamic value) {
  if (value is int) return value;
  if (value is num && value.isFinite && value == value.truncateToDouble()) {
    return value.toInt();
  }
  return null;
}

String _requireNonEmptyString(dynamic value, String field) {
  if (value is! String || value.trim().isEmpty) {
    throw BackupFormatException(
      'missing_$field',
      'Falta un campo obligatorio en el respaldo ($field).',
    );
  }
  return value.trim();
}

String? _optionalTrimmedString(dynamic value) {
  if (value == null) return null;
  if (value is! String) {
    throw const BackupFormatException(
      'invalid_string_field',
      'Un campo de texto en el respaldo tiene un tipo inválido.',
    );
  }
  final trimmed = value.trim();
  return trimmed.isEmpty ? null : trimmed;
}

String? _optionalRawString(dynamic value) {
  if (value == null) return null;
  if (value is! String) {
    throw const BackupFormatException(
      'invalid_string_field',
      'Un campo de texto en el respaldo tiene un tipo inválido.',
    );
  }
  return value.isEmpty ? null : value;
}

/// Valida que el campo sea un entero válido de 64 bits (sin decimales ni tipos ajenos),
/// permitiendo que filas heredadas propias (`< 0` o `> 10^11`) se restauren localmente
/// sin abortar el respaldo completo.
int _requireSafeJsonCents(dynamic value, String field) {
  final parsed = _asInt(value);
  if (parsed == null) {
    throw BackupFormatException(
      'invalid_$field',
      'Monto inválido en el respaldo ($field).',
    );
  }
  return parsed;
}

int? _optionalSafeJsonCents(dynamic value, String field) {
  if (value == null) return null;
  return _requireSafeJsonCents(value, field);
}

double _requireFiniteDouble(dynamic value, String field) {
  if (value is! num || !value.isFinite) {
    throw BackupFormatException(
      'invalid_$field',
      'Valor numérico inválido en el respaldo ($field).',
    );
  }
  return value.toDouble();
}

double? _optionalFiniteDouble(dynamic value, String field) {
  if (value == null) return null;
  return _requireFiniteDouble(value, field);
}

double _requireNonNegativeFiniteDouble(dynamic value, String field) {
  if (value is! num || !value.isFinite || value < 0) {
    throw BackupFormatException(
      'invalid_$field',
      'Valor numérico inválido en el respaldo ($field).',
    );
  }
  return value.toDouble();
}

double? _optionalNonNegativeFiniteDouble(dynamic value, String field) {
  if (value == null) return null;
  return _requireNonNegativeFiniteDouble(value, field);
}
