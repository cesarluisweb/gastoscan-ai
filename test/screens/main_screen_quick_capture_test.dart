import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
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
import 'package:gastoscan_ai/services/sync_coordinator.dart';
import 'package:gastoscan_ai/services/sync_service.dart';
import 'package:gastoscan_ai/ui/screens/main_screen.dart';

class _FakeDbForQuickCapture extends DatabaseHelper {
  _FakeDbForQuickCapture() : super.test();

  @override
  Future<List<Map<String, dynamic>>> getPendingScanQueueItems() async => [];

  @override
  Future<List<Map<String, dynamic>>> getReadyScanQueueItems() async => [];

  @override
  Future<int> resetStaleProcessingScanQueueItems() async => 0;
}

class _FakeScanQueueProvider extends ScanQueueProvider {
  final List<String> enqueuedPaths = [];
  bool simulateDuplicate = false;

  _FakeScanQueueProvider(DatabaseHelper db)
      : super(dbHelper: db, autoProcess: false);

  @override
  Future<bool> enqueue(String imagePath) async {
    if (simulateDuplicate) return false;
    enqueuedPaths.add(imagePath);
    return true;
  }

  @override
  Future<int> enqueueMultiple(List<String> imagePaths) async {
    if (simulateDuplicate) return 0;
    enqueuedPaths.addAll(imagePaths);
    return imagePaths.length;
  }
}

class _FakeGastoProviderForQuickCapture extends GastoProvider {
  @override
  Future<void> cargarDatos() async {}

  @override
  Future<void> sincronizarConFirestore() async {}

  @override
  void verificarReanudacionMesActual() {}
}

class _FakeSettingsProviderForQuickCapture extends SettingsProvider {
  _FakeSettingsProviderForQuickCapture()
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

class _MockSyncServiceForQuickCapture extends Fake implements SyncService {
  @override
  User? get currentUser => null;
}

class _MockGastoRepositoryForQuickCapture extends Fake
    implements GastoRepository {}

void main() {
  const quickCaptureChannel =
      MethodChannel(QuickCaptureIntentService.channelName);

  group('MainScreen Quick Capture (UX-24) Tests', () {
    late _FakeDbForQuickCapture fakeDb;
    late _FakeScanQueueProvider scanQueueProvider;
    late _FakeGastoProviderForQuickCapture gastoProvider;
    late _FakeSettingsProviderForQuickCapture settingsProvider;
    late NotificationService notificationService;
    late QuickCaptureIntentService quickCaptureService;
    late SyncCoordinator syncCoordinator;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(quickCaptureChannel, (call) async {
        if (call.method == 'consumePendingEvents') {
          return <dynamic>[];
        }
        return null;
      });

      fakeDb = _FakeDbForQuickCapture();
      scanQueueProvider = _FakeScanQueueProvider(fakeDb);
      gastoProvider = _FakeGastoProviderForQuickCapture();
      settingsProvider = _FakeSettingsProviderForQuickCapture();

      notificationService = NotificationService.test();
      NotificationService.instance = notificationService;
      notificationService.clearPendingAction();

      quickCaptureService = QuickCaptureIntentService.forTesting(
        channel: quickCaptureChannel,
      );
      QuickCaptureIntentService.instance = quickCaptureService;

      syncCoordinator = SyncCoordinator(
        syncService: _MockSyncServiceForQuickCapture(),
        repository: _MockGastoRepositoryForQuickCapture(),
        connectivityService: ConnectivityService(testConnected: false),
      );
      SyncCoordinator.instance = syncCoordinator;
    });

    tearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(quickCaptureChannel, null);
      quickCaptureService.resetForTesting();
      QuickCaptureIntentService.instance = QuickCaptureIntentService.forTesting();
      scanQueueProvider.dispose();
      gastoProvider.dispose();
      settingsProvider.dispose();
      notificationService.clearPendingAction();
      NotificationService.instance = NotificationService.test();
      SyncCoordinator.instance = SyncCoordinator();
    });

    Widget createWidgetUnderTest() {
      return MultiProvider(
        providers: [
          ChangeNotifierProvider<ScanQueueProvider>.value(
            value: scanQueueProvider,
          ),
          ChangeNotifierProvider<GastoProvider>.value(value: gastoProvider),
          ChangeNotifierProvider<SettingsProvider>.value(
            value: settingsProvider,
          ),
        ],
        child: const MaterialApp(
          home: MainScreen(),
        ),
      );
    }

    testWidgets(
      'imagen compartida encola comprobante en ScanQueueProvider y muestra confirmacion',
      (tester) async {
        quickCaptureService.enqueueForTesting(
          QuickCaptureEvent.sharedImages(['/cache/shared_receipt_1.jpg']),
        );

        await tester.pumpWidget(createWidgetUnderTest());
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));

        expect(
          scanQueueProvider.enqueuedPaths,
          ['/cache/shared_receipt_1.jpg'],
        );
        expect(
          find.text('Comprobante agregado a la cola de escaneo.'),
          findsOneWidget,
        );
        expect(quickCaptureService.hasPendingEvents, isFalse);

        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'multiples imagenes compartidas encolan lote y muestran contador en SnackBar',
      (tester) async {
        quickCaptureService.enqueueForTesting(
          QuickCaptureEvent.sharedImages([
            '/cache/shared_1.jpg',
            '/cache/shared_2.png',
          ]),
        );

        await tester.pumpWidget(createWidgetUnderTest());
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));

        expect(
          scanQueueProvider.enqueuedPaths,
          ['/cache/shared_1.jpg', '/cache/shared_2.png'],
        );
        expect(
          find.text('2 comprobantes agregados a la cola de escaneo.'),
          findsOneWidget,
        );

        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'comprobante compartido duplicado muestra aviso sin romper la cola',
      (tester) async {
        scanQueueProvider.simulateDuplicate = true;
        quickCaptureService.enqueueForTesting(
          QuickCaptureEvent.sharedImages(['/cache/dup.jpg']),
        );

        await tester.pumpWidget(createWidgetUnderTest());
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));

        expect(scanQueueProvider.enqueuedPaths, isEmpty);
        expect(
          find.text('Este comprobante ya estaba en la cola de escaneo.'),
          findsOneWidget,
        );

        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'acceso directo de dictado abre la hoja de dictado de voz',
      (tester) async {
        await tester.pumpWidget(createWidgetUnderTest());
        await tester.pump();

        quickCaptureService.enqueueForTesting(
          const QuickCaptureEvent.voiceDictation(),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));

        expect(find.text('Dictar gasto'), findsOneWidget);
        expect(quickCaptureService.hasPendingEvents, isFalse);
      },
    );
  });
}
