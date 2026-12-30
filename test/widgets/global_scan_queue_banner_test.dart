import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:gastoscan_ai/core/constants/app_colors.dart';
import 'package:gastoscan_ai/data/datasources/local/database_helper.dart';
import 'package:gastoscan_ai/providers/scan_queue_provider.dart';
import 'package:gastoscan_ai/providers/settings_provider.dart';
import 'package:gastoscan_ai/services/connectivity_service.dart';
import 'package:gastoscan_ai/services/scan_review_gate.dart';
import 'package:gastoscan_ai/ui/widgets/global_scan_queue_banner.dart';

class FakeDatabaseHelper extends DatabaseHelper {
  FakeDatabaseHelper() : super.test();

  @override
  Future<List<Map<String, dynamic>>> getPendingScanQueueItems() async => [];

  @override
  Future<List<Map<String, dynamic>>> getReadyScanQueueItems() async => [];

  @override
  Future<int> resetStaleProcessingScanQueueItems() async => 0;

  @override
  Future<int> resetFailedScanQueueItems() async => 0;

  @override
  Future<int> clearPendingScanQueueItems() async => 0;
}

class _FakeSettingsProvider extends SettingsProvider {
  final bool _modoPrivacidad;

  _FakeSettingsProvider({bool modoPrivacidad = false})
      : _modoPrivacidad = modoPrivacidad,
        super(
          autoLoad: false,
          connectivityService: ConnectivityService(testConnected: false),
          enableConnectivityListener: false,
        );

  @override
  bool get modoPrivacidad => _modoPrivacidad;
}

class _SpyScanReviewGate implements ScanReviewGate {
  final List<ScanReviewOrigin> origins = [];
  final List<int> openedIds = [];
  bool allowOpen;

  _SpyScanReviewGate({this.allowOpen = false});

  @override
  Future<void> onScanEnqueued(BuildContext? context, {required int batchCount}) async {}

  @override
  Future<bool> beforeOpenReview(
    BuildContext context, {
    required int queueItemId,
    required ScanReviewOrigin origin,
  }) async {
    origins.add(origin);
    openedIds.add(queueItemId);
    return allowOpen;
  }
}

void main() {
  group('GlobalScanQueueBanner Tests', () {
    late FakeDatabaseHelper fakeDb;
    late ScanQueueProvider scanQueueProvider;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      ScanReviewGateRegistry.reset();
      fakeDb = FakeDatabaseHelper();
      scanQueueProvider = ScanQueueProvider(dbHelper: fakeDb, autoProcess: false);
    });

    tearDown(() {
      ScanReviewGateRegistry.reset();
      scanQueueProvider.dispose();
    });

    Widget createWidgetUnderTest({SettingsProvider? settingsProvider}) {
      return MultiProvider(
        providers: [
          ChangeNotifierProvider<ScanQueueProvider>.value(value: scanQueueProvider),
          if (settingsProvider != null)
            ChangeNotifierProvider<SettingsProvider>.value(value: settingsProvider),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: Stack(
              children: [
                GlobalScanQueueBanner(),
              ],
            ),
          ),
        ),
      );
    }

    testWidgets('renders nothing when queue is empty and idle', (tester) async {
      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pump();

      expect(find.byKey(const Key('global_scan_processing_banner')), findsNothing);
      expect(find.byKey(const Key('global_scan_offline_banner')), findsNothing);
      expect(find.byKey(const Key('global_scan_ready_banner')), findsNothing);
      expect(find.byKey(const Key('global_scan_error_banner')), findsNothing);
    });

    testWidgets('renders processing banner with spinner and discreet close button', (tester) async {
      scanQueueProvider.setPendingItems([
        {'id': 1, 'image_path': '/img/factura1.jpg'},
      ]);
      scanQueueProvider.setProcessing(true);

      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pump();

      expect(find.byKey(const Key('global_scan_processing_banner')), findsOneWidget);
      expect(find.text('Analizando foto con IA...'), findsOneWidget);
      expect(find.text('En segundo plano · quedará lista arriba'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.byKey(const Key('global_scan_processing_cancel_button')), findsOneWidget);
      expect(find.byIcon(Icons.close_rounded), findsOneWidget);
    });

    testWidgets('processing banner transitions subtitle at 5s and cancels auto-open at 12s', (tester) async {
      scanQueueProvider.setPendingItems([
        {'id': 1, 'image_path': '/img/factura1.jpg'},
      ]);
      scanQueueProvider.setProcessing(true);
      scanQueueProvider.armAutoOpenForItems([1], startTimers: true);

      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pump();

      expect(find.text('Abriremos la revisión al terminar'), findsOneWidget);

      await tester.pump(const Duration(seconds: 5));
      expect(find.text('Tardando un poco más · puedes seguir usando la app'), findsOneWidget);

      await tester.pump(const Duration(seconds: 7));
      expect(find.text('En segundo plano · quedará lista arriba'), findsOneWidget);
      expect(scanQueueProvider.isAutoOpenArmed, isFalse);
    });

    testWidgets('renders offline banner when items are waiting for connection', (tester) async {
      scanQueueProvider.setPendingItems([
        {'id': 1, 'image_path': '/img/factura1.jpg'},
      ]);
      scanQueueProvider.setProcessing(false);
      scanQueueProvider.setWaitingForConnection(true);

      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pump();

      expect(find.byKey(const Key('global_scan_offline_banner')), findsOneWidget);
      expect(find.text('1 foto guardada sin conexión'), findsOneWidget);
      expect(find.text('Se procesará automáticamente al reconectar.'), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.byIcon(Icons.wifi_off_rounded), findsOneWidget);
      expect(find.byIcon(Icons.refresh), findsOneWidget);
    });

    testWidgets('renders plural text for multiple items offline', (tester) async {
      scanQueueProvider.setPendingItems([
        {'id': 1, 'image_path': '/img/factura1.jpg'},
        {'id': 2, 'image_path': '/img/factura2.jpg'},
      ]);
      scanQueueProvider.setProcessing(false);
      scanQueueProvider.setWaitingForConnection(true);

      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pump();

      expect(find.byKey(const Key('global_scan_offline_banner')), findsOneWidget);
      expect(find.text('2 fotos guardadas sin conexión'), findsOneWidget);
    });

    testWidgets('renders error banner when item failed with real non-network error', (tester) async {
      scanQueueProvider.setPendingItems([
        {'id': 1, 'image_path': '/img/factura1.jpg'},
      ]);
      scanQueueProvider.setProcessing(false);
      scanQueueProvider.setWaitingForConnection(false);
      scanQueueProvider.setLastError('Imagen ilegible o dañada.');

      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pump();

      expect(find.byKey(const Key('global_scan_error_banner')), findsOneWidget);
      expect(find.text('Pausado: 1 foto'), findsOneWidget);
      expect(find.text('Imagen ilegible o dañada.'), findsOneWidget);
      expect(find.byIcon(Icons.warning_amber_rounded), findsOneWidget);
    });

    testWidgets('renders ready banner with comercio, amount, and primaryDark border', (tester) async {
      scanQueueProvider.setReadyItems([
        {
          'id': 1,
          'image_path': '/img/factura1.jpg',
          'extracted_data': '{"comercio": "Central Madeirense", "fecha": "2026-09-15", "moneda": "USD", "total_original": 25.5, "items": []}',
        },
      ]);

      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pump();

      final readyFinder = find.byKey(const Key('global_scan_ready_banner'));
      expect(readyFinder, findsOneWidget);
      expect(find.text('Factura lista para revisar'), findsOneWidget);
      expect(find.textContaining('Central Madeirense'), findsOneWidget);

      final container = tester.widget<Container>(readyFinder);
      final decoration = container.decoration as BoxDecoration;
      final border = decoration.border as Border;
      expect(border.top.color, equals(AppColors.primaryDark));
      expect(border.top.width, equals(1.5));
    });

    testWidgets('ready banner masks amount when privacy mode hideAmounts is active', (tester) async {
      final settings = _FakeSettingsProvider(modoPrivacidad: true);
      addTearDown(settings.dispose);

      scanQueueProvider.setReadyItems([
        {
          'id': 1,
          'image_path': '/img/factura1.jpg',
          'extracted_data': '{"comercio": "Farmatodo", "fecha": "2026-09-15", "moneda": "USD", "total_original": 42.75, "items": []}',
        },
      ]);

      await tester.pumpWidget(createWidgetUnderTest(settingsProvider: settings));
      await tester.pump();

      expect(find.textContaining('Farmatodo'), findsOneWidget);
      expect(find.textContaining('42'), findsNothing);
      expect(find.textContaining('••••'), findsOneWidget);
    });

    testWidgets('tapping ready banner invokes ScanReviewGate with bannerTap origin', (tester) async {
      final spyGate = _SpyScanReviewGate(allowOpen: false);
      ScanReviewGateRegistry.instance = spyGate;

      scanQueueProvider.setReadyItems([
        {
          'id': 7,
          'image_path': '/img/factura7.jpg',
          'extracted_data': '{"comercio": "Farmatodo", "fecha": "2026-09-15", "moneda": "USD", "total_original": 10.0, "items": []}',
        },
      ]);

      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pump();

      await tester.tap(find.byKey(const Key('global_scan_ready_banner')));
      await tester.pump();

      expect(spyGate.origins, equals([ScanReviewOrigin.bannerTap]));
      expect(spyGate.openedIds, equals([7]));
    });

    testWidgets('stacks ready and processing banners when both states coexist', (tester) async {
      scanQueueProvider.setReadyItems([
        {
          'id': 1,
          'image_path': '/img/factura1.jpg',
          'extracted_data': '{"comercio": "Central Madeirense", "fecha": "2026-09-15", "moneda": "USD", "total_original": 25.5, "items": []}',
        },
      ]);
      scanQueueProvider.setPendingItems([
        {'id': 2, 'image_path': '/img/factura2.jpg'},
      ]);
      scanQueueProvider.setProcessing(true);

      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pump();

      final readyFinder = find.byKey(const Key('global_scan_ready_banner'));
      final processingFinder = find.byKey(const Key('global_scan_processing_banner'));
      expect(readyFinder, findsOneWidget);
      expect(processingFinder, findsOneWidget);
      expect(find.text('Analizando foto con IA...'), findsOneWidget);

      final readyRect = tester.getRect(readyFinder);
      final processingRect = tester.getRect(processingFinder);
      expect(processingRect.top, greaterThanOrEqualTo(readyRect.bottom));
    });
  });
}
