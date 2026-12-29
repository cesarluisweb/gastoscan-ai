import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gastoscan_ai/services/quick_capture_intent_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel(QuickCaptureIntentService.channelName);

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  group('QuickCaptureEvent.fromMap', () {
    test('parsea shortcut_scan y shortcut_voice', () {
      final scan = QuickCaptureEvent.fromMap({'type': 'shortcut_scan'});
      final voice = QuickCaptureEvent.fromMap({'type': 'shortcut_voice'});

      expect(scan, isNotNull);
      expect(scan!.kind, QuickCaptureActionKind.scanCamera);
      expect(scan.imagePaths, isEmpty);

      expect(voice, isNotNull);
      expect(voice!.kind, QuickCaptureActionKind.voiceDictation);
      expect(voice.imagePaths, isEmpty);
    });

    test('parsea shared_images limpiando vacios y duplicados', () {
      final event = QuickCaptureEvent.fromMap({
        'type': 'shared_images',
        'paths': [
          ' /tmp/a.jpg ',
          '',
          null,
          '/tmp/b.png',
          '/tmp/a.jpg',
        ],
      });

      expect(event, isNotNull);
      expect(event!.kind, QuickCaptureActionKind.sharedImages);
      expect(event.imagePaths, ['/tmp/a.jpg', '/tmp/b.png']);
    });

    test('retorna null para shared_images sin rutas validas o tipo desconocido', () {
      expect(
        QuickCaptureEvent.fromMap({'type': 'shared_images', 'paths': []}),
        isNull,
      );
      expect(
        QuickCaptureEvent.fromMap({'type': 'shared_images', 'paths': ['  ']}),
        isNull,
      );
      expect(
        QuickCaptureEvent.fromMap({'type': 'desconocido'}),
        isNull,
      );
    });
  });

  group('QuickCaptureIntentService', () {
    test('drena eventos de arranque en frio en orden FIFO', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'consumePendingEvents') {
          return <Map<String, dynamic>>[
            {'type': 'shortcut_voice'},
            {
              'type': 'shared_images',
              'paths': ['/cache/pago_movil.jpg'],
            },
          ];
        }
        return null;
      });

      final service = QuickCaptureIntentService.forTesting(channel: channel);
      await service.initialize();

      expect(service.hasPendingEvents, isTrue);
      final first = service.takeNextEvent();
      expect(first?.kind, QuickCaptureActionKind.voiceDictation);

      final second = service.takeNextEvent();
      expect(second?.kind, QuickCaptureActionKind.sharedImages);
      expect(second?.imagePaths, ['/cache/pago_movil.jpg']);

      expect(service.takeNextEvent(), isNull);
      expect(service.hasPendingEvents, isFalse);
      service.resetForTesting();
    });

    test('recibe eventos en caliente via onQuickCaptureEvent', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'consumePendingEvents') {
          return <dynamic>[];
        }
        return null;
      });

      final service = QuickCaptureIntentService.forTesting(channel: channel);
      await service.initialize();

      int notifications = 0;
      service.pendingEventNotifier.addListener(() {
        if (service.pendingEventNotifier.value != null) {
          notifications++;
        }
      });

      const codec = StandardMethodCodec();
      final encoded = codec.encodeMethodCall(
        const MethodCall('onQuickCaptureEvent', {
          'type': 'shortcut_scan',
        }),
      );

      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
        QuickCaptureIntentService.channelName,
        encoded,
        (_) {},
      );

      expect(notifications, 1);
      final event = service.takeNextEvent();
      expect(event?.kind, QuickCaptureActionKind.scanCamera);
      service.resetForTesting();
    });

    test('maneja plataforma sin canal nativo sin lanzar excepciones', () async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);

      final service = QuickCaptureIntentService.forTesting(channel: channel);
      await service.initialize();

      expect(service.hasPendingEvents, isFalse);
      expect(service.takeNextEvent(), isNull);
      service.resetForTesting();
    });
  });
}
