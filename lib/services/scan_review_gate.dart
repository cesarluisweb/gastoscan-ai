import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import '../data/models/gemini_extraction_result.dart';
import '../providers/scan_queue_provider.dart';
import '../services/notification_service.dart';
import '../ui/screens/review_expense_screen.dart';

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

  final GeminiExtractionResult result;
  try {
    result = GeminiExtractionResult.fromQueueJson(item['extracted_data']);
  } catch (e) {
    debugPrint('openScanQueueItemForReview: Error parseando extracted_data de item $itemId: $e');
    return false;
  }

  final String imagePath = ((item['image_path'] as String?) ?? '').trim();
  final File? imageFile = imagePath.isNotEmpty ? File(imagePath) : null;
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
        imageFile: (imageFile != null && imageFile.existsSync()) ? imageFile : null,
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
