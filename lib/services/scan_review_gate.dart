import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../data/models/gemini_extraction_result.dart';
import '../domain/radar/price_radar_models.dart';
import '../providers/gasto_provider.dart';
import '../providers/scan_queue_provider.dart';
import '../services/notification_service.dart';
import '../ui/screens/review_expense_screen.dart';
import '../ui/screens/review_price_list_screen.dart';

/// Origen desde el que se solicita abrir un comprobante de la cola para revisión.
enum ScanReviewOrigin {
  autoOpen,
  bannerTap,
  notificationTap,
}

/// Punto de extensión desacoplado para compuertas previas a la revisión de facturas
/// escaneadas (p. ej. precarga o visualización futura de anuncios a partir de la
/// 3.ª factura del día, sin acoplar SDKs externos al flujo de escaneo).
abstract class ScanReviewGate {
  /// Se invoca cuando el usuario encola una o más fotos nuevas para análisis.
  /// Permite precargar recursos en paralelo mientras Gemini extrae los datos.
  Future<void> onScanEnqueued(
    BuildContext? context, {
    required int batchCount,
  });

  /// Se invoca justo antes de abrir [ReviewExpenseScreen].
  /// Retorna `true` para continuar con la navegación o `false` para cancelarla.
  Future<bool> beforeOpenReview(
    BuildContext context, {
    required int queueItemId,
    required ScanReviewOrigin origin,
  });
}

/// Implementación por defecto sin bloqueos ni anuncios activos.
class NoOpScanReviewGate implements ScanReviewGate {
  const NoOpScanReviewGate();

  @override
  Future<void> onScanEnqueued(
    BuildContext? context, {
    required int batchCount,
  }) async {}

  @override
  Future<bool> beforeOpenReview(
    BuildContext context, {
    required int queueItemId,
    required ScanReviewOrigin origin,
  }) async {
    return true;
  }
}

/// Registro global intercambiable del [ScanReviewGate] activo.
class ScanReviewGateRegistry {
  static ScanReviewGate instance = const NoOpScanReviewGate();

  @visibleForTesting
  static void reset() {
    instance = const NoOpScanReviewGate();
  }
}

/// Abre [ReviewExpenseScreen] para un registro `ready` de [ScanQueueProvider],
/// ejecutando previamente [ScanReviewGateRegistry.instance.beforeOpenReview].
Future<bool> openScanQueueItemForReview({
  required BuildContext context,
  required ScanQueueProvider scanQueue,
  required Map<String, dynamic> item,
  required ScanReviewOrigin origin,
}) async {
  final int? itemId = (item['id'] as num?)?.toInt();
  if (itemId == null || !context.mounted) return false;

  final String imagePath = ((item['image_path'] as String?) ?? '').trim();
  final File? imageFile = imagePath.isNotEmpty ? File(imagePath) : null;
  final File? validImageFile =
      (imageFile != null && imageFile.existsSync()) ? imageFile : null;

  // [RADAR-04] Ruta dedicada para listas de precios en cola / borrador
  if (ScanQueueProvider.isPriceListItem(item)) {
    PriceListExtractionResult priceList;
    DateTime? initialDate;
    try {
      final raw = item['extracted_data'];
      final Map<String, dynamic> decoded = raw is String
          ? (jsonDecode(raw) as Map<String, dynamic>)
          : Map<String, dynamic>.from(raw as Map);
      priceList = PriceListExtractionResult.fromQueueMap(decoded);
      final fechaIso = decoded['fecha_iso']?.toString().trim();
      if (fechaIso != null && fechaIso.length >= 10) {
        final parts = fechaIso.substring(0, 10).split('-');
        if (parts.length == 3) {
          final y = int.tryParse(parts[0]);
          final m = int.tryParse(parts[1]);
          final d = int.tryParse(parts[2]);
          if (y != null && m != null && d != null) {
            initialDate = DateTime(y, m, d);
          }
        }
      }
    } catch (e) {
      debugPrint('openScanQueueItemForReview: Error parseando lista de precios $itemId: $e');
      return false;
    }

    final bool canProceed = await ScanReviewGateRegistry.instance.beforeOpenReview(
      context,
      queueItemId: itemId,
      origin: origin,
    );
    if (!canProceed || !context.mounted) return false;

    unawaited(NotificationService.instance.cancelScanReadyNowNotification());

    double bcvRate = 0.0;
    try {
      final gastoProvider = Provider.of<GastoProvider>(context, listen: false);
      if (gastoProvider.tasaUsd > 0) bcvRate = gastoProvider.tasaUsd;
    } on ProviderNotFoundException {
      // Tests sin GastoProvider en el árbol
    }

    final savedCount = await Navigator.push<int>(
      context,
      MaterialPageRoute<int>(
        builder: (_) => ReviewPriceListScreen(
          extraction: priceList,
          bcvRate: bcvRate,
          imageFile: validImageFile,
          initialDate: initialDate,
          queueItemId: itemId,
        ),
      ),
    );

    if (context.mounted) {
      await scanQueue.loadReadyItems();
      if (savedCount != null && savedCount > 0) {
        final msg = savedCount == 1
            ? '1 precio guardado en tu Radar.'
            : '$savedCount precios guardados en tu Radar.';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(msg, style: const TextStyle(color: Colors.black)),
            backgroundColor: const Color(0xFFFACC15),
            duration: const Duration(seconds: 2),
          ),
        );
      }
    }
    return true;
  }

  final GeminiExtractionResult result;
  try {
    result = GeminiExtractionResult.fromQueueJson(item['extracted_data']);
  } catch (e) {
    debugPrint('openScanQueueItemForReview: Error parseando extracted_data de item $itemId: $e');
    return false;
  }

  final bool canProceed = await ScanReviewGateRegistry.instance.beforeOpenReview(
    context,
    queueItemId: itemId,
    origin: origin,
  );
  if (!canProceed || !context.mounted) return false;

  unawaited(NotificationService.instance.cancelScanReadyNowNotification());

  await Navigator.push(
    context,
    MaterialPageRoute(
      builder: (context) => ReviewExpenseScreen(
        imageFile: validImageFile,
        extractedData: result,
        queueItemId: itemId,
      ),
    ),
  );

  if (context.mounted) {
    await scanQueue.loadReadyItems();
  }
  return true;
}
