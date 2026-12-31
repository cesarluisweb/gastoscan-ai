import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:gastoscan_ai/data/datasources/local/database_helper.dart';
import 'package:gastoscan_ai/data/datasources/remote/gemini_service.dart';
import 'package:gastoscan_ai/data/models/gemini_extraction_result.dart';
import 'package:gastoscan_ai/data/models/item_gasto_model.dart';
import 'package:gastoscan_ai/data/models/shopping_item_model.dart';
import 'package:gastoscan_ai/providers/scan_queue_provider.dart';
import 'package:gastoscan_ai/services/connectivity_service.dart';
import 'package:gastoscan_ai/services/local_ocr_service.dart';
import 'package:gastoscan_ai/services/notification_service.dart';
import 'package:gastoscan_ai/services/semantic_validator.dart';

class _InMemoryQueueDb extends DatabaseHelper {
  final List<Map<String, dynamic>> pendingDb = [];
  final List<Map<String, dynamic>> readyDb = [];
  int _nextId = 1;

  _InMemoryQueueDb() : super.test();

  @override
  Future<int> insertScanQueueItem(String imagePath, {String? ocrText, String? imageHash}) async {
    final id = _nextId++;
    pendingDb.add({
      'id': id,
      'image_path': imagePath,
      'status': 'pending',
      'ocr_text': ocrText,
      'image_hash': imageHash,
      'created_at': DateTime.now().toIso8601String(),
    });
    return id;
  }

  @override
  Future<bool> isImageHashInScanQueue(String imageHash) async => false;

  @override
  Future<List<Map<String, dynamic>>> getPendingScanQueueItems() async => List.from(pendingDb);

  @override
  Future<List<Map<String, dynamic>>> getReadyScanQueueItems() async => List.from(readyDb);

  @override
  Future<int> updateScanQueueItem(
    int id,
    String status, {
    String? extractedData,
    String? ocrText,
    int? attemptCount,
    String? lastError,
    String? imagePath,
  }) async {
    final idx = pendingDb.indexWhere((e) => e['id'] == id);
    if (idx == -1) return 0;
    final item = Map<String, dynamic>.from(pendingDb.removeAt(idx));
    item['status'] = status;
    if (extractedData != null) item['extracted_data'] = extractedData;
    if (ocrText != null) item['ocr_text'] = ocrText;
    if (attemptCount != null) item['attempt_count'] = attemptCount;
    if (lastError != null) item['last_error'] = lastError;
    if (imagePath != null) item['image_path'] = imagePath;
    if (status == 'ready') {
      readyDb.add(item);
    } else {
      pendingDb.insert(idx, item);
    }
    return 1;
  }

  @override
  Future<int> resetStaleProcessingScanQueueItems() async => 0;

  @override
  Future<List<ShoppingItemModel>> getPendingShoppingItems() async => [];
}

class _FakeLocalOcrService extends Fake implements LocalOcrService {
  static const _score = OcrQualityScore(
    totalScore: 9,
    hasAmounts: true,
    hasTotalKeyword: true,
    hasCurrency: true,
    hasDate: true,
    hasMerchantOrRif: true,
    hasSufficientLines: true,
    lineCount: 4,
  );

  @override
  Future<LocalOcrResult> processImage(File imageFile) async {
    return const LocalOcrResult(
      rawText: 'FARMATODO\nFECHA: 30/12/2026\nTOTAL: 1450.00',
      structuredText: 'FARMATODO\nFECHA: 30/12/2026\nTOTAL: 1450.00',
      qualityScore: _score,
    );
  }

  @override
  OcrQualityScore evaluateRawText(String rawText, {int? explicitLineCount}) {
    return _score;
  }
}

class _FakeGeminiService extends Fake implements GeminiService {
  final void Function()? onBeforeReturn;

  _FakeGeminiService({this.onBeforeReturn});

  @override
  Future<List<GeminiExtractionResult>> analyzeReceiptText({
    required String ocrText,
    List<ShoppingItemModel>? pendingShoppingItems,
  }) async {
    onBeforeReturn?.call();
    return [
      GeminiExtractionResult(
        comercio: 'Farmatodo',
        fecha: '2026-12-30',
        moneda: 'VES',
        totalOriginal: 1450.0,
        tasaCambioDetectada: null,
        impuestoIva: 0.0,
        items: [
          ItemGastoModel(
            descripcion: 'Acetaminofen',
            cantidad: 1.0,
            precioUnitario: 145000,
            total: 145000,
            categoria: 'Salud',
          ),
        ],
      ),
    ];
  }

  @override
  Future<List<GeminiExtractionResult>> analyzeReceiptImage({
    required Uint8List imageBytes,
    required String apiKey,
    List<ShoppingItemModel>? pendingShoppingItems,
  }) async {
    return analyzeReceiptText(ocrText: '');
  }
}

class _SpyNotificationService extends NotificationService {
  int immediateCalls = 0;
  int cancelImmediateCalls = 0;
  int? lastCount;
  String? lastComercio;
  String? lastTotal;

  _SpyNotificationService() : super.test();

  @override
  Future<void> showScanReadyNowNotification({
    int count = 1,
    String? comercio,
    String? totalFormateado,
  }) async {
    immediateCalls++;
    lastCount = count;
    lastComercio = comercio;
    lastTotal = totalFormateado;
  }

  @override
  Future<void> schedulePendingReviewReminder({
    Duration duration = const Duration(hours: 2),
    int count = 1,
  }) async {}

  @override
  Future<void> cancelPendingReviewReminder() async {}

  @override
  Future<void> cancelScanReadyNowNotification() async {
    cancelImmediateCalls++;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ScanQueueProvider Auto-Open & Background Notification Tests', () {
    late Directory tempDir;
    late File sampleImage;
    late _InMemoryQueueDb fakeDb;
    late _SpyNotificationService spyNotifications;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      tempDir = Directory.systemTemp.createTempSync('scan_auto_open_test_');
      sampleImage = File('${tempDir.path}/receipt.jpg')..writeAsBytesSync([1, 2, 3, 4]);
      fakeDb = _InMemoryQueueDb();
      spyNotifications = _SpyNotificationService();
      NotificationService.instance = spyNotifications;
    });

    tearDown(() {
      NotificationService.instance = NotificationService.test();
      try {
        if (tempDir.existsSync()) tempDir.deleteSync(recursive: true);
      } catch (_) {}
    });

    test('fast scan within 12s in foreground sets pendingAutoOpenItem without background notification', () async {
      DateTime fakeNow = DateTime(2026, 12, 30, 10, 0, 0);
      final provider = ScanQueueProvider(
        dbHelper: fakeDb,
        localOcrService: _FakeLocalOcrService(),
        geminiService: _FakeGeminiService(
          onBeforeReturn: () => fakeNow = fakeNow.add(const Duration(seconds: 3)),
        ),
        semanticValidator: const SemanticValidator(),
        connectivityService: ConnectivityService(testConnected: true),
        now: () => fakeNow,
        autoProcess: false,
      );
      addTearDown(provider.dispose);

      await provider.enqueue(sampleImage.path);
      final id = provider.pendingItems.first['id'] as int;
      provider.armAutoOpenForItems([id], startTimers: false);

      await provider.processPendingItems();

      expect(provider.pendingAutoOpenItem, isNotNull);
      expect(provider.pendingAutoOpenItem!['id'], equals(id));
      expect(provider.isAutoOpenArmed, isFalse);
      expect(spyNotifications.immediateCalls, equals(0));

      final taken = provider.takePendingAutoOpenItem();
      expect(taken?['id'], equals(id));
      expect(provider.pendingAutoOpenItem, isNull);
    });

    test('slow scan exceeding 12s does NOT auto-open and pulses ready banner instead', () async {
      DateTime fakeNow = DateTime(2026, 12, 30, 10, 0, 0);
      final provider = ScanQueueProvider(
        dbHelper: fakeDb,
        localOcrService: _FakeLocalOcrService(),
        geminiService: _FakeGeminiService(
          onBeforeReturn: () => fakeNow = fakeNow.add(const Duration(seconds: 14)),
        ),
        semanticValidator: const SemanticValidator(),
        connectivityService: ConnectivityService(testConnected: true),
        now: () => fakeNow,
        autoProcess: false,
      );
      addTearDown(provider.dispose);

      await provider.enqueue(sampleImage.path);
      final id = provider.pendingItems.first['id'] as int;
      provider.armAutoOpenForItems([id], startTimers: false);

      await provider.processPendingItems();

      expect(provider.pendingAutoOpenItem, isNull);
      expect(provider.readyItems.length, equals(1));
      expect(provider.readyTransitionPulseCount, equals(1));
      expect(spyNotifications.immediateCalls, equals(0));
    });

    test('canceling auto-open mid-flight prevents auto-open and pulses ready banner', () async {
      DateTime fakeNow = DateTime(2026, 12, 30, 10, 0, 0);
      late ScanQueueProvider provider;
      provider = ScanQueueProvider(
        dbHelper: fakeDb,
        localOcrService: _FakeLocalOcrService(),
        geminiService: _FakeGeminiService(
          onBeforeReturn: () {
            fakeNow = fakeNow.add(const Duration(seconds: 2));
            provider.cancelAutoOpen();
          },
        ),
        semanticValidator: const SemanticValidator(),
        connectivityService: ConnectivityService(testConnected: true),
        now: () => fakeNow,
        autoProcess: false,
      );
      addTearDown(provider.dispose);

      await provider.enqueue(sampleImage.path);
      final id = provider.pendingItems.first['id'] as int;
      provider.armAutoOpenForItems([id], startTimers: false);

      await provider.processPendingItems();

      expect(provider.pendingAutoOpenItem, isNull);
      expect(provider.readyTransitionPulseCount, equals(1));
    });

    test('background completion fires immediate local notification with comercio and amount', () async {
      DateTime fakeNow = DateTime(2026, 12, 30, 10, 0, 0);
      late ScanQueueProvider provider;
      provider = ScanQueueProvider(
        dbHelper: fakeDb,
        localOcrService: _FakeLocalOcrService(),
        geminiService: _FakeGeminiService(
          onBeforeReturn: () {
            fakeNow = fakeNow.add(const Duration(seconds: 3));
            provider.setAppInForeground(false);
          },
        ),
        semanticValidator: const SemanticValidator(),
        connectivityService: ConnectivityService(testConnected: true),
        now: () => fakeNow,
        autoProcess: false,
      );
      addTearDown(provider.dispose);

      await provider.enqueue(sampleImage.path);
      final id = provider.pendingItems.first['id'] as int;
      provider.armAutoOpenForItems([id], startTimers: false);

      await provider.processPendingItems();

      expect(provider.pendingAutoOpenItem, isNull);
      expect(provider.isAutoOpenArmed, isFalse);
      expect(spyNotifications.immediateCalls, equals(1));
      expect(spyNotifications.cancelImmediateCalls, equals(0));
      expect(spyNotifications.lastCount, equals(1));
      expect(spyNotifications.lastComercio, equals('Farmatodo'));
      expect(spyNotifications.lastTotal, isNotNull);
      expect(spyNotifications.lastTotal, contains('1.450'));
    });
  });
}
