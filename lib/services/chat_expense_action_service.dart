import '../core/constants/app_constants.dart';
import '../data/datasources/local/database_helper.dart';
import '../data/datasources/remote/gemini_service.dart';
import '../data/models/gasto_model.dart';
import '../data/models/item_gasto_model.dart';
import 'chat_signal_selector.dart';

enum ChatExpenseActionKind { edit, delete }

enum ChatExpenseActionStatus {
  selecting,
  pending,
  applied,
  deleted,
  cancelled,
  staleBlocked,
}

/// Cambios propuestos sobre un gasto existente en AI-12.
class ChatExpensePatch {
  final String? nuevoComercio;
  final String? nuevaFecha;
  final String? nuevaCategoria;
  final double? nuevoMonto;
  final String? nuevaMoneda;
  final bool requiereRevisionCompleta;
  final String? motivoUsuario;

  const ChatExpensePatch({
    this.nuevoComercio,
    this.nuevaFecha,
    this.nuevaCategoria,
    this.nuevoMonto,
    this.nuevaMoneda,
    this.requiereRevisionCompleta = false,
    this.motivoUsuario,
  });

  bool get hasAnyDirectField =>
      (nuevoComercio != null && nuevoComercio!.trim().isNotEmpty) ||
      (nuevaFecha != null && nuevaFecha!.trim().isNotEmpty) ||
      (nuevaCategoria != null && nuevaCategoria!.trim().isNotEmpty) ||
      (nuevoMonto != null && nuevoMonto! > 0);
}

/// Estado inmutable de una tarjeta interactiva AI-12 dentro del historial del chat.
class ChatExpenseActionProposal {
  final ChatExpenseActionKind kind;
  final ChatExpenseActionStatus status;
  final GastoModel? targetGasto;
  final List<GastoModel> candidates;
  final ChatExpensePatch patch;
  final bool requiresFullReview;
  final String? fullReviewReason;
  final String? expectedVersionToken;
  final GastoModel? updatedGastoPreview;
  final List<ItemGastoModel>? updatedItemsPreview;
  final GastoModel? undoBeforeGasto;

  const ChatExpenseActionProposal({
    required this.kind,
    required this.status,
    this.targetGasto,
    this.candidates = const [],
    this.patch = const ChatExpensePatch(),
    this.requiresFullReview = false,
    this.fullReviewReason,
    this.expectedVersionToken,
    this.updatedGastoPreview,
    this.updatedItemsPreview,
    this.undoBeforeGasto,
  });

  ChatExpenseActionProposal copyWith({
    ChatExpenseActionKind? kind,
    ChatExpenseActionStatus? status,
    GastoModel? targetGasto,
    List<GastoModel>? candidates,
    ChatExpensePatch? patch,
    bool? requiresFullReview,
    String? fullReviewReason,
    String? expectedVersionToken,
    GastoModel? updatedGastoPreview,
    List<ItemGastoModel>? updatedItemsPreview,
    GastoModel? undoBeforeGasto,
  }) {
    return ChatExpenseActionProposal(
      kind: kind ?? this.kind,
      status: status ?? this.status,
      targetGasto: targetGasto ?? this.targetGasto,
      candidates: candidates ?? this.candidates,
      patch: patch ?? this.patch,
      requiresFullReview: requiresFullReview ?? this.requiresFullReview,
      fullReviewReason: fullReviewReason ?? this.fullReviewReason,
      expectedVersionToken: expectedVersionToken ?? this.expectedVersionToken,
      updatedGastoPreview: updatedGastoPreview ?? this.updatedGastoPreview,
      updatedItemsPreview: updatedItemsPreview ?? this.updatedItemsPreview,
      undoBeforeGasto: undoBeforeGasto ?? this.undoBeforeGasto,
    );
  }
}

/// Servicio determinista de AI-12:
/// - Pre-resuelve candidatos locales (máx. 10) para enviar en 1 sola llamada a Gemini.
/// - Evalúa complejidad fiscal/estructural para derivar a `ReviewExpenseScreen`.
/// - Recalcula montos RM-03 preservando tasas históricas del gasto.
/// - Valida vigencia (`expectedVersionToken`) para bloquear tarjetas obsoletas.
class ChatExpenseActionService {
  static const int maxCandidatesForPrompt = 10;
  static const int maxAmbiguousSelectorItems = 5;

  static final RegExp _isoDatePattern = RegExp(r'^\d{4}-\d{2}-\d{2}$');
  static final RegExp _numberPattern = RegExp(r'\d+(?:[.,]\d+)?');

  /// Devuelve el identificador estable usado en `gastos_candidatos`.
  static String candidateIdFor(GastoModel gasto) {
    final u = gasto.uuid.trim();
    if (u.isNotEmpty) return u;
    return 'local_${gasto.id ?? 0}';
  }

  /// Token de versión usado para detectar ediciones concurrentes fuera del chat.
  static String versionTokenFor(GastoModel gasto) {
    final updated = gasto.actualizadoEn?.trim();
    if (updated != null && updated.isNotEmpty) return updated;
    return gasto.creadoEn.trim();
  }

  /// Verifica si el gasto leído actualmente sigue vigente respecto a la propuesta.
  static bool isStillFresh(
    GastoModel? currentGasto,
    String? expectedVersionToken,
  ) {
    if (currentGasto == null) return false;
    if (currentGasto.eliminadoEn != null &&
        currentGasto.eliminadoEn!.trim().isNotEmpty) {
      return false;
    }
    if (expectedVersionToken == null || expectedVersionToken.isEmpty) {
      return true;
    }
    return versionTokenFor(currentGasto) == expectedVersionToken;
  }

  /// Indica si el gasto tiene IVA desglosado en sus ítems.
  static bool hasTaxBreakdown(GastoModel gasto) {
    for (final item in gasto.items) {
      if (DatabaseHelper.isTaxItem(item.descripcion)) return true;
      if (item.tasaIvaPct > 0 || item.baseImponibleOriginal != null) {
        return true;
      }
    }
    return false;
  }

  /// Indica si el gasto tiene artículos no fiscales distribuidos en 2+ categorías.
  static bool hasMixedItemCategories(GastoModel gasto) {
    if (gasto.items.length < 2) return false;
    final categories = <String>{};
    final fallbackCat = AppConstants.normalizarCategoria(gasto.categoria);
    for (final item in gasto.items) {
      if (DatabaseHelper.isTaxItem(item.descripcion)) continue;
      final rawCat = item.categoria.trim();
      categories.add(
        AppConstants.normalizarCategoria(
          rawCat.isNotEmpty ? rawCat : fallbackCat,
        ),
      );
      if (categories.length >= 2) return true;
    }
    return false;
  }

  /// Evalúa determinísticamente si la edición propuesta debe derivar a `ReviewExpenseScreen`.
  static ({bool requiresFullReview, String? reason}) evaluateComplexity(
    GastoModel gasto,
    ChatExpensePatch patch,
  ) {
    if (patch.requiereRevisionCompleta) {
      return (
        requiresFullReview: true,
        reason:
            'Este cambio requiere abrir la ventana de edición para ajustar los detalles con precisión.',
      );
    }

    if (patch.nuevaMoneda != null &&
        patch.nuevaMoneda!.trim().isNotEmpty &&
        AppConstants.normalizarMoneda(patch.nuevaMoneda) !=
            AppConstants.normalizarMoneda(gasto.moneda)) {
      return (
        requiresFullReview: true,
        reason:
            'Cambiar la moneda requiere validar la tasa de cambio en la ventana de edición.',
      );
    }

    if (patch.nuevoMonto != null) {
      if (patch.nuevoMonto! <= 0) {
        return (
          requiresFullReview: true,
          reason:
              'El monto debe ser mayor a cero. Abre el gasto para ajustarlo manualmente.',
        );
      }
      if (hasTaxBreakdown(gasto)) {
        return (
          requiresFullReview: true,
          reason:
              'Esta compra tiene IVA desglosado. Ábrela para ajustar el monto sin descuadrar los impuestos.',
        );
      }
      if (gasto.items.length > 1) {
        return (
          requiresFullReview: true,
          reason:
              'Esta compra tiene ${gasto.items.length} artículos. Ábrela para ajustar el monto sin descuadrar los precios por producto.',
        );
      }
    }

    if (patch.nuevaCategoria != null &&
        patch.nuevaCategoria!.trim().isNotEmpty &&
        hasMixedItemCategories(gasto)) {
      return (
        requiresFullReview: true,
        reason:
            'Esta compra tiene artículos en varias categorías. Ábrela para recategorizar cada artículo.',
      );
    }

    if (!patch.hasAnyDirectField) {
      return (
        requiresFullReview: true,
        reason:
            'Abre el gasto para realizar este ajuste directamente en el formulario.',
      );
    }

    return (requiresFullReview: false, reason: null);
  }

  /// Construye la vista previa actualizada de un gasto simple preservando sus tasas históricas.
  static ({GastoModel gasto, List<ItemGastoModel> items}) buildUpdatedGasto(
    GastoModel original,
    ChatExpensePatch patch,
  ) {
    final String nextComercio =
        (patch.nuevoComercio != null && patch.nuevoComercio!.trim().isNotEmpty)
            ? patch.nuevoComercio!.trim()
            : original.comercio;

    final String nextFecha = (patch.nuevaFecha != null &&
            _isoDatePattern.hasMatch(patch.nuevaFecha!.trim()))
        ? patch.nuevaFecha!.trim()
        : original.fecha;

    final String nextCategoria = (patch.nuevaCategoria != null &&
            patch.nuevaCategoria!.trim().isNotEmpty)
        ? AppConstants.normalizarCategoria(patch.nuevaCategoria)
        : original.categoria;

    int nextTotalOriginal = original.totalOriginal;
    int nextTotalUsd = original.totalUsd;
    int? nextTotalUsdt = original.totalUsdt;
    int? nextTotalEur = original.totalEur;

    final bool changedAmount =
        patch.nuevoMonto != null && patch.nuevoMonto! > 0;
    if (changedAmount) {
      nextTotalOriginal = (patch.nuevoMonto! * 100).round();
      final currency = AppConstants.normalizarMoneda(original.moneda);
      final double ratio = original.totalOriginal > 0
          ? (nextTotalOriginal / original.totalOriginal)
          : 0.0;

      if (currency == 'USD') {
        nextTotalUsd = nextTotalOriginal;
        if (original.tasaCambio > 0 &&
            original.tasaUsdt != null &&
            original.tasaUsdt! > 0) {
          nextTotalUsdt =
              (nextTotalOriginal * original.tasaCambio / original.tasaUsdt!)
                  .round();
        } else if (original.totalUsdt != null && ratio > 0) {
          nextTotalUsdt = (original.totalUsdt! * ratio).round();
        } else {
          nextTotalUsdt = nextTotalOriginal;
        }
        if (original.tasaCambio > 0 &&
            original.tasaEur != null &&
            original.tasaEur! > 0) {
          nextTotalEur =
              (nextTotalOriginal * original.tasaCambio / original.tasaEur!)
                  .round();
        } else if (original.totalEur != null && ratio > 0) {
          nextTotalEur = (original.totalEur! * ratio).round();
        }
      } else if (currency == 'VES') {
        nextTotalUsd = original.tasaCambio > 0
            ? (nextTotalOriginal / original.tasaCambio).round()
            : (ratio > 0
                ? (original.totalUsd * ratio).round()
                : original.totalUsd);
        if (original.tasaUsdt != null && original.tasaUsdt! > 0) {
          nextTotalUsdt = (nextTotalOriginal / original.tasaUsdt!).round();
        } else if (original.totalUsdt != null && ratio > 0) {
          nextTotalUsdt = (original.totalUsdt! * ratio).round();
        }
        if (original.tasaEur != null && original.tasaEur! > 0) {
          nextTotalEur = (nextTotalOriginal / original.tasaEur!).round();
        } else if (original.totalEur != null && ratio > 0) {
          nextTotalEur = (original.totalEur! * ratio).round();
        }
      } else if (currency == 'EUR') {
        nextTotalEur = nextTotalOriginal;
        final double? ves =
            (original.tasaEur != null && original.tasaEur! > 0)
                ? nextTotalOriginal * original.tasaEur!
                : null;
        if (ves != null && original.tasaCambio > 0) {
          nextTotalUsd = (ves / original.tasaCambio).round();
        } else if (ratio > 0) {
          nextTotalUsd = (original.totalUsd * ratio).round();
        }
        if (ves != null && original.tasaUsdt != null && original.tasaUsdt! > 0) {
          nextTotalUsdt = (ves / original.tasaUsdt!).round();
        } else if (original.totalUsdt != null && ratio > 0) {
          nextTotalUsdt = (original.totalUsdt! * ratio).round();
        }
      } else if (currency == 'USDT') {
        nextTotalUsdt = nextTotalOriginal;
        final double? ves =
            (original.tasaUsdt != null && original.tasaUsdt! > 0)
                ? nextTotalOriginal * original.tasaUsdt!
                : null;
        if (ves != null && original.tasaCambio > 0) {
          nextTotalUsd = (ves / original.tasaCambio).round();
        } else if (ratio > 0) {
          nextTotalUsd = (original.totalUsd * ratio).round();
        } else {
          nextTotalUsd = nextTotalOriginal;
        }
        if (ves != null && original.tasaEur != null && original.tasaEur! > 0) {
          nextTotalEur = (ves / original.tasaEur!).round();
        } else if (original.totalEur != null && ratio > 0) {
          nextTotalEur = (original.totalEur! * ratio).round();
        }
      }
    }

    final bool changedCategory = patch.nuevaCategoria != null &&
        patch.nuevaCategoria!.trim().isNotEmpty;

    final List<ItemGastoModel> nextItems = original.items.map((item) {
      int nextPrecio = item.precioUnitario;
      int nextTotal = item.total;
      if (changedAmount && original.items.length == 1) {
        nextTotal = nextTotalOriginal;
        nextPrecio = item.cantidad > 0
            ? (nextTotalOriginal / item.cantidad).round()
            : nextTotalOriginal;
      }
      return ItemGastoModel(
        id: item.id,
        gastoId: item.gastoId ?? original.id,
        descripcion: item.descripcion,
        cantidad: item.cantidad,
        precioUnitario: nextPrecio,
        total: nextTotal,
        categoria: changedCategory ? nextCategoria : item.categoria,
        origenCategoria: changedCategory
            ? OrigenCategoria.manual
            : item.origenCategoria,
      );
    }).toList();

    final updatedGasto = original.copyWith(
      comercio: nextComercio,
      fecha: nextFecha,
      categoria: nextCategoria,
      totalOriginal: nextTotalOriginal,
      totalUsd: nextTotalUsd,
      totalUsdt: nextTotalUsdt,
      totalEur: nextTotalEur,
      items: nextItems,
    );

    return (gasto: updatedGasto, items: nextItems);
  }

  /// Selecciona hasta [maxCandidates] gastos candidatos relevantes ordenados por coincidencia.
  static List<GastoModel> selectCandidates({
    required List<GastoModel> pool,
    required String userMessage,
    int maxCandidates = maxCandidatesForPrompt,
  }) {
    if (pool.isEmpty) return const [];

    // Deduplicar por candidateId conservando el más reciente
    final byId = <String, GastoModel>{};
    for (final g in pool) {
      if (g.eliminadoEn != null && g.eliminadoEn!.trim().isNotEmpty) continue;
      byId[candidateIdFor(g)] = g;
    }

    final normalizedMsg = ChatSignalSelector.normalizeText(userMessage);
    final tokens = normalizedMsg
        .split(' ')
        .where((t) => t.length >= 3 && !_stopWords.contains(t))
        .toSet();

    final mentionedAmounts = _numberPattern
        .allMatches(userMessage)
        .map((m) => double.tryParse(m.group(0)!.replaceAll(',', '.')))
        .whereType<double>()
        .where((v) => v > 0)
        .toList();

    final scored = <({GastoModel gasto, int score})>[];
    for (final g in byId.values) {
      int score = 0;
      final normCom = ChatSignalSelector.normalizeText(g.comercio);
      final normCat = ChatSignalSelector.normalizeText(g.categoria);

      if (normCom.length >= 3 && normalizedMsg.contains(normCom)) {
        score += 10;
      } else {
        for (final t in tokens) {
          if (normCom.contains(t)) score += 4;
          if (normCat.contains(t)) score += 2;
        }
      }

      for (final it in g.items) {
        if (DatabaseHelper.isTaxItem(it.descripcion)) continue;
        final normItem = ChatSignalSelector.normalizeText(it.descripcion);
        if (normItem.length >= 3 && normalizedMsg.contains(normItem)) {
          score += 8;
          break;
        }
        for (final t in tokens) {
          if (normItem.contains(t)) {
            score += 3;
            break;
          }
        }
      }

      final origDisplay = g.totalOriginal / 100.0;
      final usdDisplay = g.totalUsd / 100.0;
      for (final numVal in mentionedAmounts) {
        if ((origDisplay - numVal).abs() <= 0.05 ||
            (usdDisplay - numVal).abs() <= 0.05) {
          score += 6;
          break;
        }
      }

      scored.add((gasto: g, score: score));
    }

    scored.sort((a, b) {
      final byScore = b.score.compareTo(a.score);
      if (byScore != 0) return byScore;
      final byFecha = b.gasto.fecha.compareTo(a.gasto.fecha);
      if (byFecha != 0) return byFecha;
      return (b.gasto.id ?? 0).compareTo(a.gasto.id ?? 0);
    });

    return scored.take(maxCandidates).map((e) => e.gasto).toList();
  }

  /// Serializa los candidatos en formato compacto para inyectar en `gastos_candidatos`.
  static List<Map<String, dynamic>> serializeCandidatesForPrompt(
    List<GastoModel> candidates,
  ) {
    return candidates.map((g) {
      final resumenItems = g.items
          .where((it) => !DatabaseHelper.isTaxItem(it.descripcion))
          .take(3)
          .map((it) => it.descripcion.trim())
          .where((d) => d.isNotEmpty)
          .toList();
      return {
        'gasto_id': candidateIdFor(g),
        'fecha': g.fecha,
        'comercio': DatabaseHelper.formatCommerceDisplay(g.comercio),
        'categoria': g.categoria,
        'moneda': g.moneda,
        'monto_original':
            double.parse((g.totalOriginal / 100.0).toStringAsFixed(2)),
        'total_usd': double.parse((g.totalUsd / 100.0).toStringAsFixed(2)),
        'cantidad_items': g.items.length,
        'tiene_iva': hasTaxBreakdown(g),
        'categorias_mixtas': hasMixedItemCategories(g),
        if (resumenItems.isNotEmpty) 'resumen_items': resumenItems,
      };
    }).toList();
  }

  /// Convierte un `functionCall` (`proponer_edicion_gasto` / `proponer_borrado_gasto`)
  /// en una propuesta determinista validada estrictamente contra [candidatesPool].
  static ChatExpenseActionProposal? buildProposalFromFunctionCall({
    required String callName,
    required Map args,
    required List<GastoModel> candidatesPool,
    required String rawUserText,
  }) {
    final bool isEdit = callName == 'proponer_edicion_gasto';
    final bool isDelete = callName == 'proponer_borrado_gasto';
    if (!isEdit && !isDelete) return null;

    final byId = <String, GastoModel>{
      for (final g in candidatesPool) candidateIdFor(g): g,
    };

    final patch = isEdit ? _parsePatch(args, rawUserText) : ChatExpensePatch(
      motivoUsuario: args['motivo_usuario']?.toString().trim(),
    );

    final rawList = args['gasto_ids_candidatos'];
    final resolvedCandidates = <GastoModel>[];
    if (rawList is List) {
      final seen = <String>{};
      for (final item in rawList) {
        final id = item?.toString().trim() ?? '';
        if (id.isNotEmpty && seen.add(id) && byId.containsKey(id)) {
          resolvedCandidates.add(byId[id]!);
        }
        if (resolvedCandidates.length >= maxAmbiguousSelectorItems) break;
      }
    }

    if (resolvedCandidates.length >= 2) {
      return ChatExpenseActionProposal(
        kind: isEdit
            ? ChatExpenseActionKind.edit
            : ChatExpenseActionKind.delete,
        status: ChatExpenseActionStatus.selecting,
        candidates: resolvedCandidates,
        patch: patch,
      );
    }

    final singleId = args['gasto_id']?.toString().trim() ?? '';
    GastoModel? target = byId[singleId];
    if (target == null && resolvedCandidates.length == 1) {
      target = resolvedCandidates.first;
    }
    if (target == null) return null;

    return buildProposalForTarget(
      kind: isEdit
          ? ChatExpenseActionKind.edit
          : ChatExpenseActionKind.delete,
      target: target,
      patch: patch,
    );
  }

  /// Construye la propuesta lista para confirmar una vez seleccionado el gasto objetivo.
  static ChatExpenseActionProposal buildProposalForTarget({
    required ChatExpenseActionKind kind,
    required GastoModel target,
    ChatExpensePatch patch = const ChatExpensePatch(),
  }) {
    final versionToken = versionTokenFor(target);
    if (kind == ChatExpenseActionKind.delete) {
      return ChatExpenseActionProposal(
        kind: ChatExpenseActionKind.delete,
        status: ChatExpenseActionStatus.pending,
        targetGasto: target,
        patch: patch,
        expectedVersionToken: versionToken,
      );
    }

    final complexity = evaluateComplexity(target, patch);
    if (complexity.requiresFullReview) {
      return ChatExpenseActionProposal(
        kind: ChatExpenseActionKind.edit,
        status: ChatExpenseActionStatus.pending,
        targetGasto: target,
        patch: patch,
        requiresFullReview: true,
        fullReviewReason: complexity.reason,
        expectedVersionToken: versionToken,
      );
    }

    final updated = buildUpdatedGasto(target, patch);
    return ChatExpenseActionProposal(
      kind: ChatExpenseActionKind.edit,
      status: ChatExpenseActionStatus.pending,
      targetGasto: target,
      patch: patch,
      requiresFullReview: false,
      expectedVersionToken: versionToken,
      updatedGastoPreview: updated.gasto,
      updatedItemsPreview: updated.items,
    );
  }

  static ChatExpensePatch _parsePatch(Map args, String rawUserText) {
    final String? nuevoComercio = _nonEmpty(args['nuevo_comercio']);
    final String? rawFecha = _nonEmpty(args['nueva_fecha']);
    String? nuevaFecha;
    if (rawFecha != null) {
      final resolved = GeminiService.resolveSpokenExpenseDate(
        rawUserText,
        rawFecha,
      );
      if (_isoDatePattern.hasMatch(resolved)) {
        nuevaFecha = resolved;
      }
    }

    final String? rawCat = _nonEmpty(args['nueva_categoria']);
    final String? nuevaCategoria =
        rawCat != null ? AppConstants.normalizarCategoria(rawCat) : null;

    double? nuevoMonto;
    final rawMonto = args['nuevo_monto'];
    if (rawMonto is num) {
      nuevoMonto = rawMonto.toDouble();
    } else if (rawMonto is String) {
      nuevoMonto = double.tryParse(rawMonto.trim().replaceAll(',', '.'));
    }

    final String? rawMoneda = _nonEmpty(args['nueva_moneda']);
    final String? nuevaMoneda =
        rawMoneda != null ? AppConstants.normalizarMoneda(rawMoneda) : null;

    final bool requiereRev = args['requiere_revision_completa'] == true;

    return ChatExpensePatch(
      nuevoComercio: nuevoComercio,
      nuevaFecha: nuevaFecha,
      nuevaCategoria: nuevaCategoria,
      nuevoMonto: nuevoMonto,
      nuevaMoneda: nuevaMoneda,
      requiereRevisionCompleta: requiereRev,
      motivoUsuario: _nonEmpty(args['motivo_usuario']),
    );
  }

  static String? _nonEmpty(dynamic raw) {
    if (raw == null) return null;
    final s = raw.toString().trim();
    return s.isEmpty ? null : s;
  }

  static const Set<String> _stopWords = {
    'que',
    'del',
    'los',
    'las',
    'por',
    'para',
    'con',
    'una',
    'uno',
    'ese',
    'esa',
    'este',
    'esta',
    'gasto',
    'gastos',
    'compra',
    'compras',
    'factura',
    'borra',
    'borrar',
    'elimina',
    'eliminar',
    'edita',
    'editar',
    'cambia',
    'cambiar',
    'corrige',
    'corregir',
    'pasalo',
    'pasala',
  };
}
