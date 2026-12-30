import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:gastoscan_ai/data/datasources/local/database_helper.dart';
import 'package:gastoscan_ai/data/repositories/gasto_repository.dart';
import 'package:gastoscan_ai/providers/gasto_provider.dart';
import 'package:gastoscan_ai/providers/scan_queue_provider.dart';
import 'package:gastoscan_ai/providers/settings_provider.dart';
import 'package:gastoscan_ai/services/connectivity_service.dart';
import 'package:gastoscan_ai/services/notification_service.dart';
import 'package:gastoscan_ai/services/quick_capture_intent_service.dart';
import 'package:gastoscan_ai/services/scan_review_gate.dart';
import 'package:gastoscan_ai/services/sync_coordinator.dart';
import 'package:gastoscan_ai/services/sync_service.dart';
import 'package:gastoscan_ai/ui/screens/main_screen.dart';

class _FakeDbForAutoOpen extends DatabaseHelper {
  _FakeDbForAutoOpen() : super.test();

  @override
  Future<List<Map<String, dynamic>>> getPendingScanQueueItems() async => [];

  @override
  Future<List<Map<String, dynamic>>> getReadyScanQueueItems() async => [];

  @override
  Future<int> resetStaleProcessingScanQueueItems() async => 0;
}

class _TestableScanQueueProvider extends ScanQueueProvider {
  Map<String, dynamic>? _injectedAutoOpen;

  _TestableScanQueueProvider(DatabaseHelper db)
      : super(dbHelper: db, autoProcess: false);

  @override
  Map<String, dynamic>? get pendingAutoOpenItem => _injectedAutoOpen ?? super.pendingAutoOpenItem;

  @override
  Map<String, dynamic>? takePendingAutoOpenItem() {
    if (_injectedAutoOpen != null) {
      final item = _injectedAutoOpen;
      _injectedAutoOpen = null;
      return item;
    }
    return super.takePendingAutoOpenItem();
  }

  void emitAutoOpenItem(Map<String, dynamic> item) {
    _injectedAutoOpen = item;
    notifyListeners();
  }
}

class _FakeGastoProvider extends GastoProvider {
  @override
  Future<void> cargarDatos() async {}

  @override
  Future<void> sincronizarConFirestore() async {}

  @override
  void verificarReanudacionMesActual() {}
}

class _FakeSettingsProvider extends SettingsProvider {
  _FakeSettingsProvider()
      : super(
          autoLoad: false,
          connectivityService: ConnectivityService(testConnected: false),
          enableConnectivityListener: false,
        );

  @override
  Future<void> loadSettings() async {}

  @override
  Future<bool> actualizarTasaAutomatica({http.Client? client}) async => false;

  @override
  Future<bool> refrescarTasasSiDesactualizadas({
    http.Client? client,
    bool bypassCooldown = false,
  }) async =>
      false;
}

class _MockSyncService extends Fake implements SyncService {
  @override
  User? get currentUser => null;
}

class _MockGastoRepository extends Fake implements GastoRepository {}

class _SpyGate implements ScanReviewGate {
  final List<ScanReviewOrigin> origins = [];
  final List<int> itemIds = [];
  bool allowOpen;

  _SpyGate({this.allowOpen = false});

  @override
  Future<void> onScanEnqueued(BuildContext? context, {required int batchCount}) async {}

  @override
  Future<bool> beforeOpenReview(
    BuildContext context, {
    required int queueItemId,
    required ScanReviewOrigin origin,
  }) async {
    origins.add(origin);
    itemIds.add(queueItemId);
    return allowOpen;
  }
}

void main() {
  group('MainScreen Auto-Open Interaction Tests', () {
    late _FakeDbForAutoOpen fakeDb;
    late _TestableScanQueueProvider scanQueueProvider;
    late _FakeGastoProvider gastoProvider;
    late _FakeSettingsProvider settingsProvider;
    late NotificationService notificationService;
    late SyncCoordinator syncCoordinator;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      ScanReviewGateRegistry.reset();
      fakeDb = _FakeDbForAutoOpen();
      scanQueueProvider = _TestableScanQueueProvider(fakeDb);
      gastoProvider = _FakeGastoProvider();
      settingsProvider = _FakeSettingsProvider();

      notificationService = NotificationService.test();
      NotificationService.instance = notificationService;
      notificationService.clearPendingAction();

      QuickCaptureIntentService.instance = QuickCaptureIntentService.forTesting();

      syncCoordinator = SyncCoordinator(
        syncService: _MockSyncService(),
        repository: _MockGastoRepository(),
        connectivityService: ConnectivityService(testConnected: false),
      );
      SyncCoordinator.instance = syncCoordinator;
    });

    tearDown(() {
      ScanReviewGateRegistry.reset();
      scanQueueProvider.dispose();
      gastoProvider.dispose();
      settingsProvider.dispose();
      notificationService.clearPendingAction();
      NotificationService.instance = NotificationService.test();
      SyncCoordinator.instance = SyncCoordinator();
    });

    Widget createApp() {
      return MultiProvider(
        providers: [
          ChangeNotifierProvider<ScanQueueProvider>.value(value: scanQueueProvider),
          ChangeNotifierProvider<GastoProvider>.value(value: gastoProvider),
          ChangeNotifierProvider<SettingsProvider>.value(value: settingsProvider),
        ],
        child: const MaterialApp(
          home: MainScreen(),
        ),
      );
    }

    testWidgets('auto-opens review via ScanReviewGate when user is idle on Inicio', (tester) async {
      final spyGate = _SpyGate(allowOpen: false);
      ScanReviewGateRegistry.instance = spyGate;

      await tester.pumpWidget(createApp());
      await tester.pump();

      scanQueueProvider.emitAutoOpenItem({
        'id': 11,
        'image_path': '',
        'extracted_data': '{"comercio":"Farmatodo","fecha":"2026-12-30","moneda":"USD","total_original":12.5,"items":[]}',
      });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(spyGate.origins, equals([ScanReviewOrigin.autoOpen]));
      expect(spyGate.itemIds, equals([11]));
    });

    testWidgets('user touch scroll on Inicio cancels armed auto-open immediately', (tester) async {
      await tester.pumpWidget(createApp());
      await tester.pump();

      scanQueueProvider.setPendingItems([
        {'id': 1, 'image_path': '/img/a.jpg'},
      ]);
      scanQueueProvider.setProcessing(true);
      scanQueueProvider.armAutoOpenForItems([1], startTimers: false);
      await tester.pump();

      expect(scanQueueProvider.isAutoOpenArmed, isTrue);

      final scrollable = find.byType(Scrollable).first;
      await tester.drag(scrollable, const Offset(0, -150));
      await tester.pump();

      expect(scanQueueProvider.isAutoOpenArmed, isFalse);
    });

    testWidgets('switching tab cancels armed auto-open', (tester) async {
      await tester.pumpWidget(createApp());
      await tester.pump();

      scanQueueProvider.setPendingItems([
        {'id': 1, 'image_path': '/img/a.jpg'},
      ]);
      scanQueueProvider.setProcessing(true);
      scanQueueProvider.armAutoOpenForItems([1], startTimers: false);
      await tester.pump();

      expect(scanQueueProvider.isAutoOpenArmed, isTrue);

      await tester.tap(find.text('Gastos'));
      await tester.pump();

      expect(scanQueueProvider.isAutoOpenArmed, isFalse);
    });

    testWidgets('pausing app sets isAppInForeground false and cancels armed auto-open', (tester) async {
      await tester.pumpWidget(createApp());
      await tester.pump();

      scanQueueProvider.armAutoOpenForItems([1], startTimers: false);
      expect(scanQueueProvider.isAppInForeground, isTrue);
      expect(scanQueueProvider.isAutoOpenArmed, isTrue);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(scanQueueProvider.isAppInForeground, isTrue);
      expect(scanQueueProvider.isAutoOpenArmed, isTrue);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();

      expect(scanQueueProvider.isAppInForeground, isFalse);
      expect(scanQueueProvider.isAutoOpenArmed, isFalse);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(scanQueueProvider.isAppInForeground, isTrue);
    });
  });
}
