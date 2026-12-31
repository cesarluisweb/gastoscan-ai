import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import '../data/datasources/local/database_helper.dart';
import '../data/datasources/remote/gemini_service.dart';
import '../data/models/gemini_extraction_result.dart';
import '../domain/radar/price_radar_models.dart';
import '../services/connectivity_service.dart';
import '../services/image_service.dart';
import '../services/notification_service.dart';
import '../services/local_ocr_service.dart';
import '../services/semantic_validator.dart';
import '../core/utils/currency_formatter.dart';
import '../core/utils/image_hash_service.dart';
import 'dart:io';

class ScanQueueProvider with ChangeNotifier {
  static const Duration autoOpenWindow = Duration(seconds: 12);
  static const Duration calmCopyDelay = Duration(seconds: 5);

  /// Marcador en `scan_queue.ocr_text` para identificar imágenes de listas de precios (`RADAR-04`).
  static const String priceListMarker = '__price_list__';

  /// Determina si un registro de `scan_queue` corresponde a una lista de precios del Radar.
  static bool isPriceListItem(Map<String, dynamic> item) {
    final ocr = (item['ocr_text'] as String?)?.trim();
    if (ocr == priceListMarker) return true;
    final raw = item['extracted_data'];
    if (raw is String && raw.contains('"__kind"')) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map && decoded['__kind'] == 'price_list') {
          return true;
        }
      } catch (e) {
        debugPrint('ScanQueueProvider.isPriceListItem parse warning: $e');
      }
    }
    return false;
  }

  final DatabaseHelper _dbHelper;
  final GeminiService _geminiService;
  final LocalOcrService _localOcrService;
  final SemanticValidator _semanticValidator;
  final SemanticValidator _visionSemanticValidator =
      const SemanticValidator(tolerancePercentage: 0.50);
  final ConnectivityService _connectivityService;
  final DateTime Function() _now;
  final bool autoProcess;
  StreamSubscription<bool>? _connectivitySub;

  List<Map<String, dynamic>> _readyItems = [];
  List<Map<String, dynamic>> get readyItems => _readyItems;

  List<Map<String, dynamic>> _pendingItems = [];
  List<Map<String, dynamic>> get pendingItems => _pendingItems;
  int get pendingCount => _pendingItems.length;

  bool _isProcessing = false;
  bool get isProcessing => _isProcessing;

  bool _isWaitingForConnection = false;
  bool get isWaitingForConnection => _isWaitingForConnection;

  String? _lastError;
  String? get lastError => _lastError;

  bool _isAppInForeground = true;
  bool get isAppInForeground => _isAppInForeground;

  bool _autoOpenArmed = false;
  bool get isAutoOpenArmed => _autoOpenArmed;

  DateTime? _autoOpenStartedAt;
  DateTime? get autoOpenStartedAt => _autoOpenStartedAt;

  bool _isSlowProcessingCopy = false;
  bool get isSlowProcessingCopy => _isSlowProcessingCopy;

  final Set<int> _currentBatchItemIds = <int>{};
  Map<String, dynamic>? _pendingAutoOpenItem;
  Map<String, dynamic>? get pendingAutoOpenItem => _pendingAutoOpenItem;

  int _readyTransitionPulseCount = 0;
  int get readyTransitionPulseCount => _readyTransitionPulseCount;

  Timer? _calmCopyTimer;
  Timer? _autoOpenExpiryTimer;

  final Completer<void> _readyCompleter = Completer<void>();

  /// Completa cuando la primera carga de ítems listos y pendientes desde SQLite finaliza.
  Future<void> get ready => _readyCompleter.future;

  ScanQueueProvider({
    DatabaseHelper? dbHelper,
    GeminiService? geminiService,
    LocalOcrService? localOcrService,
    SemanticValidator? semanticValidator,
    ConnectivityService? connectivityService,
    DateTime Function()? now,
    this.autoProcess = true,
  })  : _dbHelper = dbHelper ?? DatabaseHelper.instance,
        _geminiService = geminiService ?? GeminiService(),
        _localOcrService = localOcrService ?? LocalOcrService(),
        _semanticValidator = semanticValidator ?? const SemanticValidator(),
        _connectivityService = connectivityService ?? ConnectivityService.instance,
        _now = now ?? DateTime.now,
        super() {
    _initConnectivityListener();
    if (autoProcess) {
      loadQueue();
    } else {
      if (!_readyCompleter.isCompleted) {
        _readyCompleter.complete();
      }
    }
  }

  void _initConnectivityListener() {
    _connectivitySub = _connectivityService.onConnectivityChanged.listen((hasConnection) {
      if (hasConnection && _pendingItems.isNotEmpty && !_isProcessing) {
        debugPrint('Reconexión detectada: reanudando procesamiento de cola de escaneo.');
        _isWaitingForConnection = false;
        processPendingItems();
      } else if (!hasConnection && _pendingItems.isNotEmpty) {
        _isWaitingForConnection = true;
        notifyListeners();
      }
    });
  }

  bool _isDisposed = false;

  @override
  void dispose() {
    _isDisposed = true;
    _cancelRequested = true;
    _cancelAutoOpenTimers();
    _connectivitySub?.cancel();
    super.dispose();
  }

  void _cancelAutoOpenTimers() {
    _calmCopyTimer?.cancel();
    _calmCopyTimer = null;
    _autoOpenExpiryTimer?.cancel();
    _autoOpenExpiryTimer = null;
  }

  bool get _isEffectivelyInBackground {
    if (!_isAppInForeground) return true;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    return lifecycle == AppLifecycleState.paused ||
        lifecycle == AppLifecycleState.hidden ||
        lifecycle == AppLifecycleState.detached;
  }

  /// Actualiza si la app está visible en primer plano.
  /// Al pasar a segundo plano o apagar pantalla, cancela la auto-apertura
  /// para enviar notificación local inmediata cuando termine el análisis.
  void setAppInForeground(bool inForeground) {
    if (_isAppInForeground == inForeground) return;
    _isAppInForeground = inForeground;
    if (!inForeground) {
      cancelAutoOpen();
    }
  }

  /// Arma una sesión de auto-apertura contextual para los ítems recién escaneados.
  @visibleForTesting
  void armAutoOpenForItems(
    Iterable<int> itemIds, {
    bool startTimers = true,
  }) {
    _cancelAutoOpenTimers();
    _currentBatchItemIds.addAll(itemIds);
    _pendingAutoOpenItem = null;
    if (!_isAppInForeground) {
      _autoOpenArmed = false;
      _isSlowProcessingCopy = false;
      _autoOpenStartedAt = null;
      notifyListeners();
      return;
    }

    _autoOpenArmed = true;
    _autoOpenStartedAt = _now();
    _isSlowProcessingCopy = false;

    if (startTimers) {
      _calmCopyTimer = Timer(calmCopyDelay, () {
        if (_isDisposed || !_autoOpenArmed || !_isProcessing) return;
        _isSlowProcessingCopy = true;
        notifyListeners();
      });
      _autoOpenExpiryTimer = Timer(autoOpenWindow, () {
        if (_isDisposed || !_autoOpenArmed) return;
        cancelAutoOpen();
      });
    }
    notifyListeners();
  }

  /// Cancela la auto-apertura sin interrumpir ni descartar el procesamiento en cola.
  void cancelAutoOpen() {
    _cancelAutoOpenTimers();
    final bool hadState =
        _autoOpenArmed || _isSlowProcessingCopy || _pendingAutoOpenItem != null;
    _autoOpenArmed = false;
    _isSlowProcessingCopy = false;
    _pendingAutoOpenItem = null;
    if (hadState) {
      notifyListeners();
    }
  }

  /// Consume atómicamente el comprobante listo pendiente de auto-apertura.
  Map<String, dynamic>? takePendingAutoOpenItem() {
    final item = _pendingAutoOpenItem;
    _pendingAutoOpenItem = null;
    return item;
  }

  /// Señaliza al banner que un comprobante quedó listo sin auto-abrirse
  /// (para pulso visual sutil y háptica ligera).
  void notifyReadyWithoutAutoOpen() {
    _readyTransitionPulseCount++;
    notifyListeners();
  }

  @override
  void notifyListeners() {
    if (!_isDisposed) {
      super.notifyListeners();
    }
  }

  Future<void> loadQueue() async {
    if (_isDisposed) {
      if (!_readyCompleter.isCompleted) {
        _readyCompleter.complete();
      }
      return;
    }
    try {
      if (!_isProcessing) {
        try {
          await _dbHelper.resetStaleProcessingScanQueueItems();
        } catch (e) {
          debugPrint('Aviso: no se pudo resetear ítems en procesamiento: $e');
        }
      }
      await loadReadyItems();
      await loadPendingItems();
    } finally {
      if (!_readyCompleter.isCompleted) {
        _readyCompleter.complete();
      }
    }
    processPendingItems(); // Intenta procesar al iniciar
  }

  Future<void> loadReadyItems() async {
    _readyItems = await _dbHelper.getReadyScanQueueItems();
    notifyListeners();
    
    if (_readyItems.isNotEmpty) {
      NotificationService.instance.schedulePendingReviewReminder(
        count: _readyItems.length,
        duration: const Duration(hours: 2),
      );
    } else {
      NotificationService.instance.cancelPendingReviewReminder();
      NotificationService.instance.cancelScanReadyNowNotification();
    }
  }

  Future<void> loadPendingItems() async {
    _pendingItems = await _dbHelper.getPendingScanQueueItems();
    notifyListeners();
  }

  /// Persistencia temprana con deduplicación: extrae el hash SHA-256, comprueba
  /// duplicados en cola y guarda de inmediato en SQLite para mostrar el banner en 0 ms.
  /// El OCR local se ejecuta dentro de [processPendingItems] sin bloquear el retorno a la UI.
  Future<bool> enqueue(String imagePath) async {
    final file = File(imagePath);
    String? hash;

    if (await file.exists()) {
      try {
        hash = await ImageHashService.computeFileSha256(file);
        final isDup = await _dbHelper.isImageHashInScanQueue(hash);
        if (isDup) {
          debugPrint('[ScanQueue] Comprobante duplicado ignorado (hash: $hash)');
          _lastError = 'Comprobante duplicado ignorado.';
          notifyListeners();
          return false;
        }
      } catch (e) {
        debugPrint('Aviso calculando hash en enqueue: $e');
      }
    }

    final int insertedId = await _dbHelper.insertScanQueueItem(
      imagePath,
      ocrText: null,
      imageHash: hash,
    );
    await loadPendingItems();
    if (autoProcess) {
      final isOnline = await _connectivityService.isConnected();
      if (isOnline) {
        armAutoOpenForItems([insertedId], startTimers: true);
        processPendingItems();
      } else {
        _isWaitingForConnection = true;
        _lastError = 'Guardada sin conexión. Se procesará al reconectar.';
        cancelAutoOpen();
        notifyListeners();
      }
    }
    return true;
  }

  Future<int> enqueueMultiple(List<String> imagePaths) async {
    final List<int> insertedIds = [];
    final Set<String> seenHashesInBatch = {};

    for (final path in imagePaths) {
      final file = File(path);
      String? hash;

      if (await file.exists()) {
        try {
          hash = await ImageHashService.computeFileSha256(file);
          if (hash.isNotEmpty) {
            if (seenHashesInBatch.contains(hash)) {
              debugPrint('[ScanQueue] Comprobante duplicado en el mismo lote ignorado: $path');
              continue;
            }
            final isDup = await _dbHelper.isImageHashInScanQueue(hash);
            if (isDup) {
              debugPrint('[ScanQueue] Comprobante duplicado en cola ignorado: $path');
              continue;
            }
            seenHashesInBatch.add(hash);
          }
        } catch (e) {
          debugPrint('Aviso calculando hash en enqueueMultiple: $e');
        }
      }

      final int insertedId = await _dbHelper.insertScanQueueItem(
        path,
        ocrText: null,
        imageHash: hash,
      );
      insertedIds.add(insertedId);
    }

    if (insertedIds.isNotEmpty) {
      await loadPendingItems();
      if (autoProcess) {
        final isOnline = await _connectivityService.isConnected();
        if (isOnline) {
          armAutoOpenForItems(insertedIds, startTimers: true);
          processPendingItems();
        } else {
          _isWaitingForConnection = true;
          _lastError = 'Guardada sin conexión. Se procesará al reconectar.';
          cancelAutoOpen();
          notifyListeners();
        }
      }
    }
    return insertedIds.length;
  }

  /// [RADAR-04] Encola una fotografía de lista de precios para procesamiento en segundo plano.
  Future<bool> enqueuePriceList(String imagePath) async {
    final count = await enqueueMultiplePriceLists([imagePath]);
    return count > 0;
  }

  /// [RADAR-04] Encola una o varias fotografías de listas de precios en `scan_queue`.
  Future<int> enqueueMultiplePriceLists(List<String> imagePaths) async {
    final List<int> insertedIds = [];
    final Set<String> seenHashesInBatch = {};

    for (final path in imagePaths) {
      final file = File(path);
      String? hash;

      if (await file.exists()) {
        try {
          hash = await ImageHashService.computeFileSha256(file);
          if (hash.isNotEmpty) {
            if (seenHashesInBatch.contains(hash)) continue;
            final isDup = await _dbHelper.isImageHashInScanQueue(hash);
            if (isDup) continue;
            seenHashesInBatch.add(hash);
          }
        } catch (e) {
          debugPrint('Aviso calculando hash en enqueueMultiplePriceLists: $e');
        }
      }

      final int insertedId = await _dbHelper.insertScanQueueItem(
        path,
        ocrText: priceListMarker,
        imageHash: hash,
      );
      insertedIds.add(insertedId);
    }

    if (insertedIds.isNotEmpty) {
      await loadPendingItems();
      if (autoProcess) {
        final isOnline = await _connectivityService.isConnected();
        if (isOnline) {
          armAutoOpenForItems(insertedIds, startTimers: true);
          processPendingItems();
        } else {
          _isWaitingForConnection = true;
          _lastError = 'Guardada sin conexión. Se procesará al reconectar.';
          cancelAutoOpen();
          notifyListeners();
        }
      }
    }
    return insertedIds.length;
  }

  /// [RADAR-04] Guarda o actualiza un borrador de lista de precios en estado 'ready'.
  Future<int> savePriceListDraft({
    int? queueItemId,
    required String imagePath,
    required PriceListExtractionResult result,
    String? fechaIso,
  }) async {
    final encoded = jsonEncode(result.toQueueMap(fechaIso: fechaIso));
    return saveDraft(
      queueItemId: queueItemId,
      imagePath: imagePath,
      extractedData: encoded,
      ocrText: priceListMarker,
    );
  }

  Future<void> addPendingItem(String imagePath) async {
    await enqueue(imagePath);
  }

  /// Encola directamente resultados ya procesados (p. ej. compras múltiples dictadas por voz)
  /// en estado 'ready' en SQLite y actualiza la cola de revisión.
  Future<List<int>> enqueueReadyExtractionResults(List<GeminiExtractionResult> results) async {
    final List<int> ids = [];
    for (final result in results) {
      final jsonStr = jsonEncode(result.toMap());
      final id = await _dbHelper.insertReadyScanQueueItem('', jsonStr);
      ids.add(id);
    }
    await loadReadyItems();
    return ids;
  }

  /// Guarda o actualiza un borrador en estado 'ready' en SQLite y actualiza la cola.
  /// Si [queueItemId] es provisto, actualiza el registro existente; de lo contrario inserta uno nuevo.
  Future<int> saveDraft({
    int? queueItemId,
    required String imagePath,
    required String extractedData,
    String? ocrText,
  }) async {
    int id;
    if (queueItemId != null) {
      await _dbHelper.updateScanQueueItem(
        queueItemId,
        'ready',
        extractedData: extractedData,
        imagePath: imagePath,
        ocrText: ocrText,
      );
      id = queueItemId;
    } else {
      id = await _dbHelper.insertReadyScanQueueItem(
        imagePath,
        extractedData,
        ocrText: ocrText,
      );
    }
    await loadReadyItems();
    return id;
  }

  void setProcessing(bool value) {
    _isProcessing = value;
    notifyListeners();
  }

  void setWaitingForConnection(bool value) {
    _isWaitingForConnection = value;
    notifyListeners();
  }

  void setLastError(String? value) {
    _lastError = value;
    notifyListeners();
  }

  void setPendingItems(List<Map<String, dynamic>> items) {
    _pendingItems = List.from(items);
    notifyListeners();
  }

  void setReadyItems(List<Map<String, dynamic>> items) {
    _readyItems = List.from(items);
    notifyListeners();
  }

  bool _cancelRequested = false;

  Future<void> cancelProcessing() async {
    _cancelRequested = true;
    _lastError = null;
    _isWaitingForConnection = false;
    _currentBatchItemIds.clear();
    cancelAutoOpen();

    // Eliminar archivos fisicos de imagen asociados a los items pendientes
    // protegiendo imagenes compartidas con items en estado 'ready'
    final readyItems = await _dbHelper.getReadyScanQueueItems();
    for (final item in _pendingItems) {
      final path = item['image_path'] as String?;
      if (path != null) {
        try {
          final isUsedByReady = readyItems.any((r) => r['image_path'] == path);
          if (!isUsedByReady) {
            final f = File(path);
            if (await f.exists()) {
              await f.delete();
            }
          }
        } catch (_) {}
      }
    }

    await _dbHelper.clearPendingScanQueueItems();
    _pendingItems = [];
    if (!_isProcessing) {
      notifyListeners();
    }
  }

  bool _isNetworkError(dynamic error) {
    if (error is SocketException) return true;
    final msg = error.toString().toLowerCase();
    return msg.contains('socketexception') ||
        msg.contains('failed host lookup') ||
        msg.contains('network is unreachable') ||
        msg.contains('connection refused') ||
        msg.contains('connection reset') ||
        msg.contains('clientexception') ||
        msg.contains('unavailable') ||
        msg.contains('servicio no disponible');
  }

  Future<void> resumeQueueWhenOnline() async {
    if (_pendingItems.isNotEmpty && !_isProcessing && !_isDisposed) {
      final isOnline = await _connectivityService.isConnected();
      if (isOnline) {
        _isWaitingForConnection = false;
        await processPendingItems();
      }
    }
  }

  Future<void> processPendingItems({bool forceRetry = false}) async {
    if (_isProcessing || _isDisposed) return;
    _isProcessing = true; // Guarda síncrona inmediata antes de cualquier await

    try {
      if (forceRetry) {
        await _dbHelper.resetFailedScanQueueItems();
        await loadPendingItems();
      }

      final isOnline = await _connectivityService.isConnected();
      if (!isOnline) {
        _isProcessing = false;
        _isWaitingForConnection = true;
        _lastError = 'Guardada sin conexión. Se procesará al reconectar.';
        cancelAutoOpen();
        notifyListeners();
        return;
      }

      _cancelRequested = false;
      _lastError = null;
      _isWaitingForConnection = false;
      await loadPendingItems();
      notifyListeners();

      final pending = await _dbHelper.getPendingScanQueueItems();
      _pendingItems = List.from(pending);
      notifyListeners();

      for (final item in pending) {
        if (_cancelRequested || _isDisposed) break;

        final int id = item['id'];
        final String imagePath = item['image_path'];
        String? ocrText = item['ocr_text'] as String?;
        final int currentAttempts = (item['attempt_count'] as num?)?.toInt() ?? 0;
        final String itemStatus = (item['status'] as String?) ?? 'pending';

        // Si el ítem ya está marcado como error, saltar sin re-escribir en DB
        if (itemStatus == 'error') {
          continue;
        }

        // Si superó el umbral de reintentos, marcar como error
        if (currentAttempts >= 3) {
          await _dbHelper.updateScanQueueItem(
            id,
            'error',
            lastError: item['last_error'] ?? 'Máximo número de reintentos alcanzado.',
          );
          continue;
        }

        final File file = File(imagePath);

        if (await file.exists()) {
          try {
            await _dbHelper.updateScanQueueItem(id, 'processing');

            // [RADAR-04] Ruta dedicada para listas de precios en cola
            if (ocrText?.trim() == priceListMarker) {
              final compressedBytes = await ImageService.compressImage(file);
              if (_cancelRequested || _isDisposed) break;

              final priceListResult = await _geminiService.analyzePriceListImage(
                imageBytes: compressedBytes,
              );
              if (_cancelRequested || _isDisposed) break;

              if (priceListResult.items.isNotEmpty) {
                final encoded = jsonEncode(priceListResult.toQueueMap());
                await _dbHelper.updateScanQueueItem(
                  id,
                  'ready',
                  extractedData: encoded,
                  ocrText: priceListMarker,
                );
                await loadPendingItems();
                await loadReadyItems();

                final bool wasInCurrentBatch = _currentBatchItemIds.remove(id);
                final String comercioLabel =
                    (priceListResult.comercioSugerido?.trim().isNotEmpty == true)
                        ? priceListResult.comercioSugerido!.trim()
                        : 'Lista de precios';
                final String countLabel = priceListResult.items.length == 1
                    ? '1 precio'
                    : '${priceListResult.items.length} precios';

                if (_isEffectivelyInBackground) {
                  _autoOpenArmed = false;
                  _isSlowProcessingCopy = false;
                  _cancelAutoOpenTimers();
                  unawaited(
                    NotificationService.instance.showScanReadyNowNotification(
                      count: _readyItems.length,
                      comercio: comercioLabel,
                      totalFormateado: countLabel,
                    ),
                  );
                } else if (wasInCurrentBatch &&
                    _autoOpenArmed &&
                    _autoOpenStartedAt != null &&
                    _now().difference(_autoOpenStartedAt!) <= autoOpenWindow) {
                  Map<String, dynamic>? readyItem;
                  for (final candidate in _readyItems) {
                    if ((candidate['id'] as num?)?.toInt() == id) {
                      readyItem = candidate;
                      break;
                    }
                  }
                  readyItem ??= _readyItems.isNotEmpty ? _readyItems.first : null;
                  if (readyItem != null) {
                    _pendingAutoOpenItem = readyItem;
                    _autoOpenArmed = false;
                    _isSlowProcessingCopy = false;
                    _cancelAutoOpenTimers();
                    notifyListeners();
                  }
                } else {
                  _readyTransitionPulseCount++;
                  notifyListeners();
                }
              } else {
                await _dbHelper.updateScanQueueItem(
                  id,
                  'error',
                  lastError: 'No se detectaron precios claros en esta imagen.',
                  attemptCount: currentAttempts + 1,
                );
                await loadPendingItems();
              }
              continue;
            }

            // 1. Asegurar extracción OCR si aún no estaba presente
            if (ocrText == null || ocrText.trim().isEmpty) {
              final ocrResult = await _localOcrService.processImage(file);
              ocrText = ocrResult.structuredText;
              await _dbHelper.updateScanQueueItem(id, 'processing', ocrText: ocrText);
            }

            if (_cancelRequested || _isDisposed) break;

            final compressedBytes = await ImageService.compressImage(file);
            if (_cancelRequested || _isDisposed) break;

            final pendingShopping = await _dbHelper.getPendingShoppingItems();

            List<GeminiExtractionResult> extractedList = [];
            bool processedByText = false;

            // 2. Evaluar evidencia para intentar Gemini Texto con evaluación unificada OCR
            if (ocrText.trim().isNotEmpty) {
              final quality = _localOcrService.evaluateRawText(ocrText);
              final shouldAttemptText = quality.totalScore >= 6;

              if (shouldAttemptText) {
                try {
                  extractedList = await _geminiService.analyzeReceiptText(
                    ocrText: ocrText,
                    pendingShoppingItems: pendingShopping,
                  );

                  final validation = _semanticValidator.validate(extractedList);
                  if (validation.isValid) {
                    processedByText = true;
                  } else {
                    debugPrint('Validación semántica falló: ${validation.reason}. Activando fallback a Visión.');
                    extractedList = [];
                  }
                } catch (textErr) {
                  if (_isNetworkError(textErr)) {
                    rethrow;
                  }
                  debugPrint('Error en Gemini Texto: $textErr. Activando fallback a Visión.');
                  extractedList = [];
                }
              }
            }

            // 3. Fallback a Gemini Visión si el texto no fue suficiente o falló la validación
            bool visionInvalida = false;
            if (!processedByText || extractedList.isEmpty) {
              if (_cancelRequested || _isDisposed) break;
              extractedList = await _geminiService.analyzeReceiptImage(
                imageBytes: compressedBytes,
                apiKey: 'proxy',
                pendingShoppingItems: pendingShopping,
              );
              if (extractedList.isNotEmpty) {
                final visionValidation = _visionSemanticValidator.validate(extractedList);
                if (!visionValidation.isValid) {
                  debugPrint('Validación semántica falló en visión: ${visionValidation.reason}');
                  visionInvalida = true;
                  extractedList = [];
                }
              }
            }

            if (_cancelRequested || _isDisposed) break;

            if (extractedList.isNotEmpty) {
              final firstExtraction = extractedList.first;
              final firstJson = jsonEncode(firstExtraction.toMap());
              await _dbHelper.updateScanQueueItem(
                id,
                'ready',
                extractedData: firstJson,
                ocrText: ocrText,
              );

              for (int i = 1; i < extractedList.length; i++) {
                final extraJson = jsonEncode(extractedList[i].toMap());
                await _dbHelper.insertReadyScanQueueItem(imagePath, extraJson, ocrText: ocrText);
              }

              await loadPendingItems();
              await loadReadyItems();

              final bool wasInCurrentBatch = _currentBatchItemIds.remove(id);
              final String? totalFmt = firstExtraction.totalOriginal > 0
                  ? CurrencyFormatter.formatAmount(
                      firstExtraction.totalOriginal,
                      firstExtraction.moneda,
                    )
                  : null;

              if (_isEffectivelyInBackground) {
                _autoOpenArmed = false;
                _isSlowProcessingCopy = false;
                _cancelAutoOpenTimers();
                unawaited(
                  NotificationService.instance.showScanReadyNowNotification(
                    count: _readyItems.length,
                    comercio: firstExtraction.comercio,
                    totalFormateado: totalFmt,
                  ),
                );
              } else if (wasInCurrentBatch &&
                  _autoOpenArmed &&
                  _autoOpenStartedAt != null &&
                  _now().difference(_autoOpenStartedAt!) <= autoOpenWindow) {
                Map<String, dynamic>? readyItem;
                for (final candidate in _readyItems) {
                  if ((candidate['id'] as num?)?.toInt() == id) {
                    readyItem = candidate;
                    break;
                  }
                }
                readyItem ??= _readyItems.isNotEmpty ? _readyItems.first : null;
                if (readyItem != null) {
                  _pendingAutoOpenItem = readyItem;
                  _autoOpenArmed = false;
                  _isSlowProcessingCopy = false;
                  _cancelAutoOpenTimers();
                  notifyListeners();
                }
              } else {
                _readyTransitionPulseCount++;
                notifyListeners();
              }
              continue;
            } else {
              // No borrar la imagen en silencio. Pasar directamente a error para no quemar tokens en reintentos esteriles
              final nextAttempts = currentAttempts + 1;
              _lastError = visionInvalida
                  ? 'No pudimos validar los montos del comprobante. Revisa la foto o regístralo manualmente.'
                  : 'No se detectaron datos de factura en la imagen.';
              await _dbHelper.updateScanQueueItem(
                id,
                'error',
                attemptCount: nextAttempts,
                lastError: _lastError,
              );
            }
          } catch (e) {
            final nextAttempts = currentAttempts + 1;
            if (_isNetworkError(e)) {
              _isWaitingForConnection = true;
              _lastError = 'Guardada sin conexión. Se procesará al reconectar.';
              debugPrint('Falta de red al procesar cola: $e');
              await _dbHelper.updateScanQueueItem(
                id,
                nextAttempts >= 3 ? 'error' : 'pending',
                attemptCount: nextAttempts,
                lastError: _lastError,
              );
              cancelAutoOpen();
              break;
            } else {
              _isWaitingForConnection = false;
              final rawMsg = e.toString().replaceFirst('Exception: ', '').trim();
              if (rawMsg.contains('SocketException') || rawMsg.contains('Failed host lookup') || rawMsg.contains('ClientException')) {
                _lastError = 'Sin conexión. Tu comprobante quedó guardado y se procesará automáticamente.';
              } else if (rawMsg.contains('HandshakeException') || rawMsg.contains('CERTIFICATE_VERIFY_FAILED')) {
                _lastError = 'Error de conexión segura. Verifica la fecha del teléfono.';
              } else if (rawMsg.contains('TimeoutException') || rawMsg.contains('tiempo de espera') || rawMsg.contains('504')) {
                _lastError = 'El servicio de IA no está disponible en este momento. Tu comprobante está seguro y pendiente de procesamiento.';
              } else if (rawMsg.toLowerCase().contains('límite') || rawMsg.toLowerCase().contains('cuota') || rawMsg.contains('429')) {
                _lastError = 'El servicio de IA no está disponible en este momento. Tu comprobante está seguro y pendiente de procesamiento.';
              } else if (rawMsg.contains('servicio de IA no está disponible')) {
                _lastError = rawMsg;
              } else {
                _lastError = 'Guardamos tu factura. La procesaremos cuando el servicio vuelva a estar disponible.';
              }
              debugPrint('Fallo al procesar item en cola: $e');
              await _dbHelper.updateScanQueueItem(
                id,
                nextAttempts >= 3 ? 'error' : 'pending',
                attemptCount: nextAttempts,
                lastError: _lastError,
              );

              final isRateLimit = rawMsg.toLowerCase().contains('límite') ||
                  rawMsg.toLowerCase().contains('limite') ||
                  rawMsg.contains('429');
              if (isRateLimit) {
                await Future.delayed(const Duration(seconds: 10));
              }

              cancelAutoOpen();
              break;
            }
          }
        } else {
          try {
            await _dbHelper.deleteScanQueueItem(id);
          } catch (_) {}
        }
        await loadPendingItems();
        await loadReadyItems();
      }
      await loadReadyItems();
    } finally {
      _isProcessing = false;
      await loadPendingItems();
      if (_pendingItems.isEmpty) {
        _autoOpenArmed = false;
        _isSlowProcessingCopy = false;
        _cancelAutoOpenTimers();
        _currentBatchItemIds.clear();
      }
      notifyListeners();
    }
  }

  Future<void> retryItem(int id) async {
    await _dbHelper.updateScanQueueItem(
      id,
      'pending',
      attemptCount: 0,
      lastError: 'Reintentando...',
    );
    await loadPendingItems();
    await loadReadyItems();
    processPendingItems();
  }

  Future<void> removeItem(int id) async {
    final allKnown = [..._pendingItems, ..._readyItems];
    final item = allKnown.firstWhere(
      (i) => i['id'] == id,
      orElse: () => <String, dynamic>{},
    );
    final path = item['image_path'] as String?;
    if (path != null) {
      try {
        final isShared = await _dbHelper.isImagePathUsedByOtherQueueItems(id, path);
        if (!isShared) {
          final f = File(path);
          if (await f.exists()) {
            await f.delete();
          }
        }
      } catch (_) {}
    }
    await _dbHelper.deleteScanQueueItem(id);
    await loadReadyItems();
    await loadPendingItems();
  }
}
