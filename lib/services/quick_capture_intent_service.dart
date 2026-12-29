import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Tipo de acción rápida recibida desde Android fuera de la app (UX-24).
enum QuickCaptureActionKind {
  scanCamera,
  voiceDictation,
  sharedImages,
}

/// Evento inmutable de captura rápida recibido desde la capa nativa de Android
/// (App Shortcuts o Share Intent de imágenes).
class QuickCaptureEvent {
  final QuickCaptureActionKind kind;
  final List<String> imagePaths;

  const QuickCaptureEvent._({
    required this.kind,
    this.imagePaths = const [],
  });

  const QuickCaptureEvent.scanCamera()
      : this._(kind: QuickCaptureActionKind.scanCamera);

  const QuickCaptureEvent.voiceDictation()
      : this._(kind: QuickCaptureActionKind.voiceDictation);

  QuickCaptureEvent.sharedImages(List<String> paths)
      : this._(
          kind: QuickCaptureActionKind.sharedImages,
          imagePaths: List.unmodifiable(paths),
        );

  /// Parsea un mapa enviado por el MethodChannel nativo.
  /// Retorna `null` si el tipo es desconocido o si `shared_images` no trae rutas válidas.
  static QuickCaptureEvent? fromMap(Map<dynamic, dynamic> raw) {
    final type = raw['type']?.toString().trim();
    switch (type) {
      case 'shortcut_scan':
        return const QuickCaptureEvent.scanCamera();
      case 'shortcut_voice':
        return const QuickCaptureEvent.voiceDictation();
      case 'shared_images':
        final rawPaths = raw['paths'];
        if (rawPaths is! List) return null;
        final seen = <String>{};
        final paths = <String>[];
        for (final entry in rawPaths) {
          final path = entry?.toString().trim() ?? '';
          if (path.isNotEmpty && seen.add(path)) {
            paths.add(path);
          }
        }
        if (paths.isEmpty) return null;
        return QuickCaptureEvent.sharedImages(paths);
      default:
        return null;
    }
  }

  @override
  String toString() =>
      'QuickCaptureEvent(kind: $kind, imagePaths: ${imagePaths.length})';
}

/// Puente Dart <-> Android para acciones de captura rápida fuera de la app:
/// 1. Accesos directos del ícono (`App Shortcuts`: Escanear factura / Dictar gasto).
/// 2. Imágenes compartidas hacia Rinde Más (`Intent.ACTION_SEND` / `ACTION_SEND_MULTIPLE`).
class QuickCaptureIntentService {
  static const String channelName = 'com.cesarluis.rindemas/quick_capture';

  static QuickCaptureIntentService _instance = QuickCaptureIntentService._internal();
  static QuickCaptureIntentService get instance => _instance;

  @visibleForTesting
  static set instance(QuickCaptureIntentService value) {
    _instance = value;
  }

  final MethodChannel _channel;
  final List<QuickCaptureEvent> _queue = <QuickCaptureEvent>[];
  bool _initialized = false;

  /// Notifica cada vez que hay un evento pendiente por consumir en la UI.
  final ValueNotifier<QuickCaptureEvent?> pendingEventNotifier =
      ValueNotifier<QuickCaptureEvent?>(null);

  QuickCaptureIntentService._internal()
      : _channel = const MethodChannel(channelName);

  @visibleForTesting
  QuickCaptureIntentService.forTesting({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel(channelName);

  /// Indica si existen eventos pendientes por procesar.
  bool get hasPendingEvents => _queue.isNotEmpty;

  /// Registra el handler de eventos en caliente y drena eventos capturados
  /// durante el arranque en frío desde `MainActivity.kt`.
  Future<void> initialize() async {
    if (_initialized) return;
    _initialized = true;
    _channel.setMethodCallHandler(_handleNativeCall);

    try {
      final rawEvents =
          await _channel.invokeMethod<List<dynamic>>('consumePendingEvents');
      if (rawEvents == null || rawEvents.isEmpty) return;
      for (final raw in rawEvents) {
        if (raw is Map) {
          final parsed = QuickCaptureEvent.fromMap(raw);
          if (parsed != null) {
            _enqueue(parsed);
          }
        }
      }
    } on MissingPluginException {
      debugPrint(
        'QuickCaptureIntentService: Canal nativo no disponible en esta plataforma.',
      );
    } catch (e) {
      debugPrint(
        'QuickCaptureIntentService: Error drenando eventos iniciales: $e',
      );
    }
  }

  Future<dynamic> _handleNativeCall(MethodCall call) async {
    if (call.method == 'onQuickCaptureEvent') {
      final args = call.arguments;
      if (args is Map) {
        final parsed = QuickCaptureEvent.fromMap(args);
        if (parsed != null) {
          _enqueue(parsed);
        }
      }
    }
    return null;
  }

  void _enqueue(QuickCaptureEvent event) {
    _queue.add(event);
    pendingEventNotifier.value = _queue.first;
  }

  /// Extrae y retorna el siguiente evento pendiente en orden FIFO.
  QuickCaptureEvent? takeNextEvent() {
    if (_queue.isEmpty) {
      pendingEventNotifier.value = null;
      return null;
    }
    final next = _queue.removeAt(0);
    pendingEventNotifier.value = _queue.isNotEmpty ? _queue.first : null;
    return next;
  }

  @visibleForTesting
  void enqueueForTesting(QuickCaptureEvent event) {
    _enqueue(event);
  }

  @visibleForTesting
  void resetForTesting() {
    _queue.clear();
    _initialized = false;
    pendingEventNotifier.value = null;
    _channel.setMethodCallHandler(null);
  }
}
