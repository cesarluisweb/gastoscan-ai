import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:gastoscan_ai/core/constants/app_colors.dart';
import 'package:gastoscan_ai/data/datasources/local/database_helper.dart';
import 'package:gastoscan_ai/data/datasources/remote/gemini_service.dart';
import 'package:gastoscan_ai/data/models/shopping_item_model.dart';
import 'package:gastoscan_ai/data/models/gasto_model.dart';
import 'package:gastoscan_ai/data/models/item_gasto_model.dart';
import 'package:gastoscan_ai/providers/gasto_provider.dart';
import 'package:gastoscan_ai/providers/settings_provider.dart';
import 'package:gastoscan_ai/providers/chat_provider.dart';
import 'package:gastoscan_ai/services/ai_report_service.dart';
import 'package:gastoscan_ai/services/chat_context_builder.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:gastoscan_ai/ui/screens/chat_screen.dart';

class FakeSpeechRecognitionResult extends Fake implements SpeechRecognitionResult {
  @override
  final String recognizedWords;

  @override
  final bool finalResult;

  FakeSpeechRecognitionResult(this.recognizedWords, {this.finalResult = false});
}

class FakeSpeechRecognitionError extends Fake implements SpeechRecognitionError {
  @override
  final String errorMsg;

  @override
  final bool permanent;

  FakeSpeechRecognitionError(this.errorMsg, {this.permanent = false});
}

class FakeSpeechToText extends Fake implements stt.SpeechToText {
  void Function(SpeechRecognitionResult)? onResultCallback;
  void Function(String)? onStatusCallback;
  void Function(SpeechRecognitionError)? onErrorCallback;
  bool isListeningValue = false;
  int stopCallCount = 0;
  int cancelCallCount = 0;
  int listenCallCount = 0;

  @override
  bool get isListening => isListeningValue;

  @override
  Future<void> stop() async {
    stopCallCount++;
    isListeningValue = false;
  }

  @override
  Future<void> cancel() async {
    stopCallCount++;
    cancelCallCount++;
    isListeningValue = false;
  }

  void emitResult(String words, {bool finalResult = false}) {
    onResultCallback?.call(FakeSpeechRecognitionResult(words, finalResult: finalResult));
  }

  void emitStatus(String status) {
    onStatusCallback?.call(status);
  }

  void emitError(String errorMsg, {bool permanent = false}) {
    onErrorCallback?.call(FakeSpeechRecognitionError(errorMsg, permanent: permanent));
  }

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #initialize) {
      onStatusCallback = invocation.namedArguments[#onStatus] as void Function(String)?;
      onErrorCallback = invocation.namedArguments[#onError] as void Function(SpeechRecognitionError)?;
      return Future.value(true);
    }
    if (invocation.memberName == #locales) {
      return Future.value(<stt.LocaleName>[stt.LocaleName('es_ES', 'Spanish')]);
    }
    if (invocation.memberName == #listen) {
      listenCallCount++;
      isListeningValue = true;
      onResultCallback = invocation.namedArguments[#onResult] as void Function(SpeechRecognitionResult)?;
      return Future.value(true);
    }
    return super.noSuchMethod(invocation);
  }
}

class FakeDatabaseHelper extends DatabaseHelper {
  final List<ShoppingItemModel> items = [];
  List<GastoModel> prevMonthGastos = const [];
  Map<String, PriceHistory> mockPriceHistory = const {};
  int getGastosByMonthCalls = 0;
  int findPriceHistoryCalls = 0;

  FakeDatabaseHelper() : super.test();

  @override
  Future<List<ShoppingItemModel>> getAllShoppingItems() async => List.from(items);

  @override
  Future<List<GastoModel>> getGastosByMonth(int year, int month) async {
    getGastosByMonthCalls++;
    return prevMonthGastos;
  }

  @override
  Future<Map<String, PriceHistory>> findPriceHistory(
    List<String> descripcionesNormalizadas, {
    int? excludeGastoId,
    String? comercioActual,
    int diasVentana = 60,
    DateTime? referenceDate,
  }) async {
    findPriceHistoryCalls++;
    return mockPriceHistory;
  }
}

class FakeGastoProvider extends GastoProvider {
  final List<GastoModel> _mockGastos = [];
  int? mockSelectedYear;
  int? mockSelectedMonth;

  @override
  List<GastoModel> get gastos => _mockGastos;

  @override
  int get selectedYear => mockSelectedYear ?? super.selectedYear;

  @override
  int get selectedMonth => mockSelectedMonth ?? super.selectedMonth;

  @override
  double get totalMesUsd =>
      _mockGastos.fold(0.0, (sum, g) => sum + (g.totalUsd / 100.0));

  @override
  Future<void> cargarDatos() async {}

  @override
  Future<bool> agregarGasto(GastoModel gasto, List<ItemGastoModel> items, {List<int>? shoppingItemIds}) async {
    _mockGastos.add(gasto);
    return true;
  }
}

class FakeSettingsProvider extends SettingsProvider {
  @override
  Future<void> loadSettings() async {}
}

class FakeGeminiService extends GeminiService {
  int callCount = 0;
  String? lastUserMessage;
  Map<String, dynamic>? lastContextData;
  Map<String, dynamic>? customResponse;
  List<Map<String, String>>? lastMessages;

  @override
  Future<Map<String, dynamic>> chatWithAnalyst({
    required List<Map<String, String>> messages,
    required Map<String, dynamic> contextData,
    String? modo,
  }) async {
    callCount++;
    lastContextData = contextData;
    lastMessages = messages;
    if (messages.isNotEmpty) {
      lastUserMessage = messages.last['text'];
    }
    if (customResponse != null) {
      return customResponse!;
    }
    return {
      'text': 'Respuesta simulada para: $lastUserMessage',
    };
  }
}

class FakeAiReportService extends AiReportService {
  int callCount = 0;
  bool shouldFail = false;
  String? lastTexto;
  String? lastMotivo;
  String? lastComentario;

  @override
  Future<void> enviar({
    required String textoRespuesta,
    required String motivo,
    String comentario = '',
  }) async {
    callCount++;
    lastTexto = textoRespuesta;
    lastMotivo = motivo;
    lastComentario = comentario;
    if (shouldFail) {
      throw const AiReportException('No pudimos enviar tu reporte. Intenta de nuevo.');
    }
  }
}

void main() {
  group('ChatScreen Predefined Suggestions Tests', () {
    late FakeDatabaseHelper fakeDb;
    late FakeGastoProvider fakeGastoProvider;
    late FakeSettingsProvider fakeSettingsProvider;
    late FakeGeminiService fakeGeminiService;
    late FakeSpeechToText fakeSpeech;
    late FakeAiReportService fakeAiReportService;

    setUp(() {
      final TestWidgetsFlutterBinding binding = TestWidgetsFlutterBinding.ensureInitialized();
      binding.window.physicalSizeTestValue = const Size(4500, 4000);
      binding.window.devicePixelRatioTestValue = 1.0;
      fakeDb = FakeDatabaseHelper();
      fakeGastoProvider = FakeGastoProvider();
      fakeSettingsProvider = FakeSettingsProvider();
      fakeGeminiService = FakeGeminiService();
      fakeSpeech = FakeSpeechToText();
      fakeAiReportService = FakeAiReportService();
    });

    tearDown(() {
      final TestWidgetsFlutterBinding binding = TestWidgetsFlutterBinding.ensureInitialized();
      binding.window.clearPhysicalSizeTestValue();
      binding.window.clearDevicePixelRatioTestValue();
    });

    Widget createWidgetUnderTest({ChatProvider? chatProvider}) {
      return MultiProvider(
        providers: [
          ChangeNotifierProvider<GastoProvider>.value(value: fakeGastoProvider),
          ChangeNotifierProvider<SettingsProvider>.value(value: fakeSettingsProvider),
          if (chatProvider != null)
            ChangeNotifierProvider<ChatProvider>.value(value: chatProvider)
          else
            ChangeNotifierProvider<ChatProvider>(create: (_) => ChatProvider()),
        ],
        child: MaterialApp(
          home: ChatScreen(
            geminiService: fakeGeminiService,
            dbHelper: fakeDb,
            speechToText: fakeSpeech,
            chatProvider: chatProvider,
            aiReportService: fakeAiReportService,
          ),
        ),
      );
    }

    testWidgets('renders welcoming initial greeting from assistant', (tester) async {
      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      expect(
        find.text(
          '¡Hola! Puedo analizar tus finanzas, darte consejos para ahorrar, registrar gastos o agregar productos a tu lista de compras. ¿Por dónde empezamos?',
          skipOffstage: false,
        ),
        findsOneWidget,
      );
    });

    testWidgets('renders 3 predefined vertical chat suggestions in initial state', (tester) async {
      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('chat_suggestions_container')), findsOneWidget);
      expect(find.text('Prueba preguntando:'), findsOneWidget);
      for (int i = 0; i < 3; i++) {
        expect(find.byKey(Key('chat_suggestion_chip_$i'), skipOffstage: false), findsOneWidget);
      }
      expect(find.byKey(const Key('chat_suggestion_chip_3'), skipOffstage: false), findsNothing);

      expect(find.text('¿Qué gastos pequeños están sumando más de lo que parece?', skipOffstage: false), findsOneWidget);
      expect(find.text('¿Qué gastos podría reducir sin afectar lo esencial?', skipOffstage: false), findsOneWidget);
      expect(find.text('¿Qué productos o gastos me han subido de precio?', skipOffstage: false), findsOneWidget);
    });

    testWidgets('tapping a suggestion chip sends it immediately and hides suggestions', (tester) async {
      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      final firstSuggestionFinder = find.byKey(const Key('chat_suggestion_chip_0'), skipOffstage: false);
      expect(firstSuggestionFinder, findsOneWidget);

      await tester.tap(firstSuggestionFinder);
      await tester.pump();
      await tester.pumpAndSettle();

      expect(fakeGeminiService.callCount, 1);
      expect(fakeGeminiService.lastUserMessage, '¿Qué gastos pequeños están sumando más de lo que parece?');
      expect(fakeGeminiService.lastContextData?['tasa_usdt'], fakeSettingsProvider.tasaCambioVesUsdt);
      expect(find.byKey(const Key('chat_suggestions_container')), findsNothing);

      expect(find.text('Respuesta simulada para: ¿Qué gastos pequeños están sumando más de lo que parece?', skipOffstage: false), findsOneWidget);
    });

    testWidgets('AI-07: dual right buttons keep mic available while drafting and recording', (tester) async {
      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      // Estado inicial vacio: muestra solo el boton de microfono (AppColors.primary) y misma altura 44dp que la caja
      expect(find.byTooltip('Hablar por micrófono'), findsOneWidget);
      expect(find.byIcon(Icons.mic_none), findsOneWidget);
      expect(find.byIcon(Icons.send), findsNothing);
      expect(find.byKey(const Key('chat_voice_toggle_button')), findsNothing);
      expect(find.byKey(const Key('chat_clear_draft_button')), findsNothing);

      final primaryMaterialIdle = tester.widget<Material>(
        find.ancestor(
          of: find.byKey(const Key('chat_dynamic_action_button')),
          matching: find.byType(Material),
        ).first,
      );
      expect(primaryMaterialIdle.color, AppColors.primary);
      final inputRectIdle = tester.getRect(find.byKey(const Key('chat_input_textfield')));
      final buttonRectIdle = tester.getRect(find.byKey(const Key('chat_dynamic_action_button')));
      expect(inputRectIdle.height, closeTo(buttonRectIdle.height, 0.5));
      expect(inputRectIdle.top, closeTo(buttonRectIdle.top, 0.5));
      expect(inputRectIdle.bottom, closeTo(buttonRectIdle.bottom, 0.5));
      expect(inputRectIdle.height, greaterThanOrEqualTo(44.0));

      // Al enfocar y escribir texto: aparece Seguir dictando + Enviar + limpiar sin cerrar teclado
      final inputFinder = find.byKey(const Key('chat_input_textfield'));
      await tester.tap(inputFinder);
      await tester.pumpAndSettle();
      expect(tester.testTextInput.isVisible, isTrue);

      final editableBefore = tester.state<EditableTextState>(find.byType(EditableText));
      await tester.enterText(inputFinder, 'Hola asistente');
      await tester.pumpAndSettle();
      final editableAfter = tester.state<EditableTextState>(find.byType(EditableText));
      expect(identical(editableBefore, editableAfter), isTrue);
      expect(tester.testTextInput.isVisible, isTrue);

      expect(find.byTooltip('Enviar mensaje'), findsOneWidget);
      expect(find.byTooltip('Seguir dictando'), findsOneWidget);
      expect(find.byKey(const Key('chat_voice_toggle_button')), findsOneWidget);
      expect(find.byKey(const Key('chat_clear_draft_button')), findsOneWidget);
      expect(find.byIcon(Icons.send), findsOneWidget);
      expect(find.byIcon(Icons.mic_none), findsOneWidget);

      // Al tocar limpiar (X): borra el texto, mantiene el teclado y vuelve al boton unico de microfono
      await tester.tap(find.byKey(const Key('chat_clear_draft_button')));
      await tester.pumpAndSettle();

      final editableAfterClear = tester.state<EditableTextState>(find.byType(EditableText));
      expect(identical(editableBefore, editableAfterClear), isTrue);
      expect(tester.testTextInput.isVisible, isTrue);
      expect((tester.widget<TextField>(inputFinder)).controller!.text, isEmpty);
      expect(find.byTooltip('Hablar por micrófono'), findsOneWidget);
      expect(find.byIcon(Icons.mic_none), findsOneWidget);
      expect(find.byIcon(Icons.send), findsNothing);
      expect(find.byKey(const Key('chat_voice_toggle_button')), findsNothing);

      // Al iniciar dictado: indicador rojo pulsante discreto, caja neutra sin fondo rojo, boton Pausar y Enviar deshabilitado
      await tester.tap(find.byKey(const Key('chat_dynamic_action_button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byTooltip('Pausar micrófono'), findsOneWidget);
      expect(find.byIcon(Icons.pause_rounded), findsOneWidget);
      expect(find.byKey(const Key('chat_listening_indicator')), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const Key('chat_listening_indicator')),
          matching: find.byType(ScaleTransition),
        ),
        findsOneWidget,
      );
      expect(find.byKey(const Key('chat_voice_toggle_button')), findsOneWidget);
      expect(find.byIcon(Icons.send), findsOneWidget);

      final listeningField = tester.widget<TextField>(inputFinder);
      expect(listeningField.decoration?.fillColor, AppColors.cardLighter);

      final disabledSendInkWell = tester.widget<InkWell>(
        find.byKey(const Key('chat_dynamic_action_button')),
      );
      expect(disabledSendInkWell.onTap, isNull);
      await tester.tap(find.byKey(const Key('chat_dynamic_action_button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(fakeGeminiService.lastUserMessage, isNull);
      expect(find.byKey(const Key('chat_listening_indicator')), findsOneWidget);

      // Al tocar Pausar sin texto: detiene el microfono y vuelve al boton unico de microfono
      await tester.tap(find.byKey(const Key('chat_voice_toggle_button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('chat_listening_indicator')), findsNothing);
      expect(find.byKey(const Key('chat_voice_toggle_button')), findsNothing);
      expect(find.byIcon(Icons.mic_none), findsOneWidget);
      expect(fakeSpeech.stopCallCount, greaterThanOrEqualTo(1));
    });

    testWidgets('dictation can pause automatically, manually or on error and resume appending text in 360dp', (tester) async {
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      // 1. Iniciar dictado y emitir primera frase
      await tester.tap(find.byKey(const Key('chat_dynamic_action_button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      fakeSpeech.emitResult('Gaste 15 dolares en Farmatodo', finalResult: true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      final inputFinder = find.byKey(const Key('chat_input_textfield'));
      expect(tester.widget<TextField>(inputFinder).controller!.text, 'Gaste 15 dolares en Farmatodo');

      // 2. Pausa automatica por silencio (status done)
      fakeSpeech.emitStatus('done');
      await tester.pumpAndSettle();

      // El boton de microfono sigue disponible junto a Enviar para continuar dictando
      expect(find.byKey(const Key('chat_listening_indicator')), findsNothing);
      expect(find.byKey(const Key('chat_voice_toggle_button')), findsOneWidget);
      expect(find.byTooltip('Seguir dictando'), findsOneWidget);
      expect(find.byIcon(Icons.send), findsOneWidget);
      expect(find.byKey(const Key('chat_clear_draft_button')), findsOneWidget);

      // 3. Reanudar dictado, emitir segunda frase y pausar manualmente con texto
      await tester.tap(find.byKey(const Key('chat_voice_toggle_button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(fakeSpeech.listenCallCount, 2);
      expect(find.byIcon(Icons.pause_rounded), findsOneWidget);

      fakeSpeech.emitResult('y 8 dolares en panaderia', finalResult: false);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(
        tester.widget<TextField>(inputFinder).controller!.text,
        'Gaste 15 dolares en Farmatodo y 8 dolares en panaderia',
      );

      final stopCountBeforeManualPause = fakeSpeech.stopCallCount;
      await tester.tap(find.byKey(const Key('chat_voice_toggle_button')));
      await tester.pumpAndSettle();
      expect(fakeSpeech.stopCallCount, greaterThan(stopCountBeforeManualPause));
      expect(find.byKey(const Key('chat_listening_indicator')), findsNothing);
      expect(find.byTooltip('Seguir dictando'), findsOneWidget);
      expect(
        tester.widget<TextField>(inputFinder).controller!.text,
        'Gaste 15 dolares en Farmatodo y 8 dolares en panaderia',
      );

      // 4. Reanudar de nuevo, recibir error de timeout y verificar que conserva el segmento parcial
      await tester.tap(find.byKey(const Key('chat_voice_toggle_button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(fakeSpeech.listenCallCount, 3);

      fakeSpeech.emitResult('con pago movil', finalResult: false);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      fakeSpeech.emitError('error_speech_timeout');
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('chat_listening_indicator')), findsNothing);
      expect(find.byTooltip('Seguir dictando'), findsOneWidget);
      expect(
        tester.widget<TextField>(inputFinder).controller!.text,
        'Gaste 15 dolares en Farmatodo y 8 dolares en panaderia con pago movil',
      );

      // 5. Reanudar una vez mas, agregar cierre y enviar directamente mientras sigue escuchando
      await tester.tap(find.byKey(const Key('chat_voice_toggle_button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(fakeSpeech.listenCallCount, 4);

      fakeSpeech.emitResult('ayer', finalResult: true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(
        tester.widget<TextField>(inputFinder).controller!.text,
        'Gaste 15 dolares en Farmatodo y 8 dolares en panaderia con pago movil ayer',
      );

      await tester.tap(find.byKey(const Key('chat_dynamic_action_button')));
      await tester.pump();
      await tester.pumpAndSettle();

      expect(fakeSpeech.cancelCallCount, greaterThanOrEqualTo(1));
      expect(
        fakeGeminiService.lastUserMessage,
        'Gaste 15 dolares en Farmatodo y 8 dolares en panaderia con pago movil ayer',
      );
      expect(tester.widget<TextField>(inputFinder).controller!.text, isEmpty);
      expect(find.byKey(const Key('chat_voice_toggle_button')), findsNothing);
      expect(find.byTooltip('Hablar por micrófono'), findsOneWidget);
    });

    testWidgets('renders review expense button when assistant extracts an expense', (tester) async {
      fakeGeminiService.customResponse = {
        'functionCall': {
          'name': 'registrar_gasto',
          'args': {
            'comercio': 'Supermercado',
            'total_usd': 20.0,
            'fecha': '2026-09-30',
            'categoria': 'Alimentacion',
            'items': [
              {
                'descripcion': 'Arroz',
                'cantidad': 2.0,
                'precio_unitario': 10.0,
              }
            ],
          },
        },
      };

      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      final inputFinder = find.byType(TextField);
      await tester.enterText(inputFinder, 'Gaste 20 dolares en Supermercado');
      await tester.pumpAndSettle();

      final sendButtonFinder = find.byIcon(Icons.send);
      await tester.tap(sendButtonFinder);
      await tester.pump();
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('chat_review_expense_button'), skipOffstage: false), findsOneWidget);
      expect(find.text('Revisar y Guardar compra', skipOffstage: false), findsOneWidget);
      expect(fakeGastoProvider.gastos.isEmpty, isTrue);
    });

    testWidgets('tapping textfield while listening stops microphone', (tester) async {
      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      final micButtonFinder = find.byTooltip('Hablar por micrófono');
      expect(micButtonFinder, findsOneWidget);

      await tester.tap(micButtonFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byIcon(Icons.pause_rounded), findsOneWidget);
      expect(find.byKey(const Key('chat_listening_indicator')), findsOneWidget);
      expect(fakeSpeech.listenCallCount, 1);

      final inputFinder = find.byType(TextField);
      await tester.tap(inputFinder);
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.mic_none), findsOneWidget);
      expect(find.byKey(const Key('chat_listening_indicator')), findsNothing);
      expect(fakeSpeech.stopCallCount, greaterThanOrEqualTo(1));
    });

    testWidgets('sending message while listening stops microphone and clears textfield', (tester) async {
      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      final micButtonFinder = find.byTooltip('Hablar por micrófono');
      await tester.tap(micButtonFinder);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byIcon(Icons.pause_rounded), findsOneWidget);

      final inputFinder = find.byType(TextField);
      await tester.enterText(inputFinder, 'Mensaje nuevo');
      await tester.pumpAndSettle();

      final sendButtonFinder = find.byIcon(Icons.send);
      await tester.tap(sendButtonFinder);
      await tester.pump();
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.mic_none), findsOneWidget);
      expect(fakeSpeech.stopCallCount, greaterThanOrEqualTo(1));
      expect((tester.widget(inputFinder) as TextField).controller!.text, isEmpty);
    });

    testWidgets('asking to register purchase without price asks for total cost with clarifying message', (tester) async {
      fakeGeminiService.customResponse = {
        'functionCall': {
          'name': 'registrar_gasto',
          'args': {
            'comercio': 'Unimarket',
            'total_usd': 0.0,
            'items': [
              {'descripcion': 'Queso', 'cantidad': 10.0, 'precio_unitario': 0.0}
            ],
          },
        },
      };

      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      final inputFinder = find.byType(TextField);
      await tester.enterText(inputFinder, 'Compré 10 kilos de queso en Unimarket');
      await tester.pumpAndSettle();

      final sendButtonFinder = find.byIcon(Icons.send);
      await tester.tap(sendButtonFinder);
      await tester.pump();
      await tester.pumpAndSettle();

      expect(find.text('Entendido, antes de registrar Queso en Unimarket, dime: ¿cuánto te costó en total?', skipOffstage: false), findsOneWidget);
      expect((tester.widget(inputFinder) as TextField).controller!.text, isEmpty);
    });

    testWidgets('multiple expenses in chat are registered and display correct currencies', (tester) async {
      fakeGeminiService.customResponse = {
        'functionCall': {
          'name': 'registrar_gasto',
          'args': {
            'gastos': [
              {
                'comercio': 'Farmacia Central',
                'fecha': '2026-10-13',
                'moneda': 'VES',
                'monto_original': 500.0,
                'total_usd': 10.0,
                'categoria': 'Salud',
                'items': [
                  {'descripcion': 'Medicinas', 'cantidad': 1.0, 'precio_unitario': 500.0}
                ]
              },
              {
                'comercio': 'Supermercado Sol',
                'fecha': '2026-10-13',
                'moneda': 'USD',
                'monto_original': 20.0,
                'total_usd': 20.0,
                'categoria': 'Alimentación',
                'items': [
                  {'descripcion': 'Víveres', 'cantidad': 1.0, 'precio_unitario': 20.0}
                ]
              }
            ]
          }
        }
      };

      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      final inputFinder = find.byType(TextField);
      await tester.enterText(inputFinder, 'Gaste 500 bs en la farmacia y 20 dolares en el supermercado');
      await tester.pumpAndSettle();

      final sendButtonFinder = find.byIcon(Icons.send);
      await tester.tap(sendButtonFinder);
      await tester.pump();
      await tester.pumpAndSettle();

      expect(fakeGastoProvider.gastos.isEmpty, isTrue);
      expect(find.textContaining('Farmacia Central'), findsOneWidget);
      expect(find.textContaining('Supermercado Sol'), findsOneWidget);
      expect(find.text('Revisar y Guardar compra'), findsWidgets);
    });

    testWidgets('sends precalculated semantic context and trims messages to sliding window', (tester) async {
      fakeGastoProvider.gastos.add(
        GastoModel(
          id: 1,
          uuid: 'uuid-1',
          fecha: '2026-10-14',
          comercio: 'Automercado',
          moneda: 'USD',
          totalOriginal: 2500,
          totalUsd: 2500,
          categoria: 'Alimentación',
          creadoEn: '2026-10-14T10:00:00Z',
          items: [
            ItemGastoModel(descripcion: 'Harina PAN', cantidad: 3, precioUnitario: 100, total: 300, categoria: 'Alimentación'),
            ItemGastoModel(descripcion: 'Café', cantidad: 1, precioUnitario: 500, total: 500, categoria: 'Alimentación'),
          ],
        ),
      );

      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      final inputFinder = find.byType(TextField);
      await tester.enterText(inputFinder, '¿Cuál es el producto que más compré?');
      await tester.pumpAndSettle();

      final sendButtonFinder = find.byIcon(Icons.send);
      await tester.tap(sendButtonFinder);
      await tester.pump();
      await tester.pumpAndSettle();

      expect(fakeGeminiService.callCount, 1);
      final contextData = fakeGeminiService.lastContextData;
      expect(contextData, isNotNull);
      expect(contextData!.containsKey('totales_categoria'), isTrue);
      expect(contextData.containsKey('top_productos_mes'), isTrue);
      expect(contextData.containsKey('ultimas_compras'), isTrue);

      final topProducts = contextData['top_productos_mes'] as List;
      expect(topProducts.length, 2);
      // Ordenado por impacto en USD (Café $5.00 > Harina PAN $3.00)
      expect(topProducts.first['producto'], 'Café');
      expect(topProducts.first['total_usd'], 5.0);
      expect(topProducts[1]['producto'], 'Harina PAN');
      expect(topProducts[1]['cantidad'], 3.0);
      expect(contextData.containsKey('periodo_consultado'), isTrue);
      expect(contextData.containsKey('moneda_principal'), isTrue);

      // Comprobar que no se envió gastos_mes (que consumía miles de tokens redundantes)
      expect(contextData.containsKey('gastos_mes'), isFalse);

      // Comprobar historial acotado: el saludo inicial no se envía y solo viaja la pregunta
      expect(fakeGeminiService.lastMessages!.length, lessThanOrEqualTo(ChatProvider.maxApiMessages));
      expect(fakeGeminiService.lastMessages!.length, 1);
      expect(fakeGeminiService.lastMessages!.single['role'], 'user');
      expect(fakeGeminiService.lastMessages!.single['text'], '¿Cuál es el producto que más compré?');
    });

    testWidgets('preserves chat conversation in ChatProvider across screen rebuilds', (tester) async {
      final sharedChatProvider = ChatProvider();

      // Montar ChatScreen por primera vez
      await tester.pumpWidget(createWidgetUnderTest(chatProvider: sharedChatProvider));
      await tester.pumpAndSettle();

      final inputFinder = find.byType(TextField);
      await tester.enterText(inputFinder, '¿Cómo voy este mes?');
      await tester.pumpAndSettle();

      final sendButtonFinder = find.byIcon(Icons.send);
      await tester.tap(sendButtonFinder);
      await tester.pump();
      await tester.pumpAndSettle();

      expect(find.text('¿Cómo voy este mes?'), findsOneWidget);
      expect(find.text('Respuesta simulada para: ¿Cómo voy este mes?'), findsOneWidget);

      // Simular que el usuario sale de la pantalla desmontando ChatScreen
      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: Text('Pantalla Inicio'))));
      await tester.pumpAndSettle();
      expect(find.text('Pantalla Inicio'), findsOneWidget);
      expect(find.text('¿Cómo voy este mes?'), findsNothing);

      // Simular que el usuario vuelve a entrar a ChatScreen con el mismo ChatProvider
      await tester.pumpWidget(createWidgetUnderTest(chatProvider: sharedChatProvider));
      await tester.pumpAndSettle();

      // Comprobar que la conversación previa se conservó intacta en memoria
      expect(find.text('¿Cómo voy este mes?'), findsOneWidget);
      expect(find.text('Respuesta simulada para: ¿Cómo voy este mes?'), findsOneWidget);
    });

    testWidgets('reset conversation dialog cancels without clearing or confirms and clears', (tester) async {
      final sharedChatProvider = ChatProvider();
      await tester.pumpWidget(createWidgetUnderTest(chatProvider: sharedChatProvider));
      await tester.pumpAndSettle();

      // Enviar un mensaje
      final inputFinder = find.byType(TextField);
      await tester.enterText(inputFinder, 'Hola asistente');
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.send));
      await tester.pump();
      await tester.pumpAndSettle();

      expect(find.text('Hola asistente'), findsOneWidget);

      // Tocar botón de reiniciar conversación en el AppBar
      final resetBtnFinder = find.byKey(const Key('chat_reset_conversation_button'));
      expect(resetBtnFinder, findsOneWidget);
      await tester.tap(resetBtnFinder);
      await tester.pumpAndSettle();

      // Verificar textos del diálogo acordados con César
      expect(find.text('¿Reiniciar conversación?'), findsOneWidget);
      expect(find.text('Se borrará el historial actual del chat y no podrás recuperar la conversación anterior. ¿Deseas empezar de nuevo?'), findsOneWidget);

      // Caso 1: Cancelar
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(find.text('Hola asistente'), findsOneWidget);

      // Caso 2: Confirmar reinicio
      await tester.tap(resetBtnFinder);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('chat_confirm_reset_button')));
      await tester.pumpAndSettle();

      // La conversación vuelve al estado inicial
      expect(find.text('Hola asistente'), findsNothing);
      expect(find.text(ChatProvider.initialGreeting), findsOneWidget);
    });

    testWidgets('excludes tax and IVA items from top_productos_mes in semantic context', (tester) async {
      fakeGastoProvider.gastos.add(
        GastoModel(
          id: 1,
          uuid: 'uuid-tax-1',
          fecha: '2026-10-14',
          comercio: 'Supermercado Central',
          moneda: 'USD',
          totalOriginal: 3500,
          totalUsd: 3500,
          categoria: 'Alimentación',
          creadoEn: '2026-10-14T10:00:00Z',
          items: [
            ItemGastoModel(descripcion: 'Arroz Superior', cantidad: 2, precioUnitario: 100, total: 200, categoria: 'Alimentación'),
            ItemGastoModel(descripcion: 'Impuesto IVA', cantidad: 1, precioUnitario: 32, total: 32, categoria: 'Otros'),
            ItemGastoModel(descripcion: 'IVA 16%', cantidad: 1, precioUnitario: 32, total: 32, categoria: 'Otros'),
          ],
        ),
      );

      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      final inputFinder = find.byType(TextField);
      await tester.enterText(inputFinder, '¿Qué gastos pequeños tengo?');
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.send));
      await tester.pump();
      await tester.pumpAndSettle();

      final contextData = fakeGeminiService.lastContextData;
      expect(contextData, isNotNull);
      final topProducts = contextData!['top_productos_mes'] as List;

      // Debe incluir Arroz Superior pero excluir Impuesto IVA y IVA 16%
      final productNames = topProducts.map((p) => p['producto']).toList();
      expect(productNames, contains('Arroz Superior'));
      expect(productNames, isNot(contains('Impuesto IVA')));
      expect(productNames, isNot(contains('IVA 16%')));
    });

    testWidgets('hides suggestions bar when keyboard opens and restores it when closed', (tester) async {
      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('chat_suggestion_chip_0')), findsOneWidget);

      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(tester.view.reset);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('chat_suggestion_chip_0')), findsNothing);

      tester.view.viewInsets = FakeViewPadding.zero;
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('chat_suggestion_chip_0')), findsOneWidget);
    });

    testWidgets('auto-scrolls to bottom when opening keyboard if near bottom', (tester) async {
      final sharedChatProvider = ChatProvider();
      for (int i = 0; i < 20; i++) {
        sharedChatProvider.addMessage({
          'role': i % 2 == 0 ? 'user' : 'assistant',
          'text': 'Mensaje $i con bastante texto para ocupar espacio vertical en el chat',
        });
      }

      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(createWidgetUnderTest(chatProvider: sharedChatProvider));
      await tester.pumpAndSettle();

      final scrollFinder = find.byType(Scrollable).first;
      final scrollableState = tester.state<ScrollableState>(scrollFinder);
      final maxScroll = scrollableState.position.maxScrollExtent;
      expect(maxScroll, greaterThan(0));

      scrollableState.position.jumpTo(maxScroll);
      await tester.pumpAndSettle();

      final inputFinder = find.byType(TextField);
      await tester.tap(inputFinder);
      await tester.pump();

      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pump();
      await tester.pumpAndSettle();

      final newMaxScroll = scrollableState.position.maxScrollExtent;
      expect(scrollableState.position.pixels, closeTo(newMaxScroll, 1.0));
    });

    testWidgets('preserves scroll position when keyboard opens if user scrolled far up', (tester) async {
      final sharedChatProvider = ChatProvider();
      for (int i = 0; i < 30; i++) {
        sharedChatProvider.addMessage({
          'role': i % 2 == 0 ? 'user' : 'assistant',
          'text': 'Mensaje largo número $i para ocupar suficiente espacio',
        });
      }

      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(createWidgetUnderTest(chatProvider: sharedChatProvider));
      await tester.pumpAndSettle();

      final scrollFinder = find.byType(Scrollable).first;
      final scrollableState = tester.state<ScrollableState>(scrollFinder);
      expect(scrollableState.position.maxScrollExtent, greaterThan(500));

      scrollableState.position.jumpTo(0.0);
      await tester.pumpAndSettle();

      final inputFinder = find.byType(TextField);
      await tester.tap(inputFinder);
      await tester.pump();

      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      await tester.pump();
      await tester.pumpAndSettle();

      expect(scrollableState.position.pixels, lessThan(100.0));
    });

    testWidgets('hides suggestions when nested inside a parent Scaffold that strips MediaQuery viewInsets', (tester) async {
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<GastoProvider>.value(value: fakeGastoProvider),
            ChangeNotifierProvider<SettingsProvider>.value(value: fakeSettingsProvider),
            ChangeNotifierProvider<ChatProvider>(create: (_) => ChatProvider()),
          ],
          child: MaterialApp(
            home: Scaffold(
              body: ChatScreen(
                geminiService: fakeGeminiService,
                dbHelper: fakeDb,
                speechToText: fakeSpeech,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('chat_suggestion_chip_0')), findsOneWidget);

      final inputFinder = find.byKey(const Key('chat_input_textfield'));
      await tester.tap(inputFinder);
      await tester.pump();

      final editableBefore = tester.state<EditableTextState>(find.byType(EditableText));
      expect(tester.testTextInput.isVisible, isTrue);

      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      addTearDown(tester.view.reset);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('chat_suggestion_chip_0')), findsNothing);
      final editableAfter = tester.state<EditableTextState>(find.byType(EditableText));
      expect(identical(editableBefore, editableAfter), isTrue);
      expect(tester.testTextInput.isVisible, isTrue);
    });

    testWidgets('input TextField supports multiline growth up to 5 lines', (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      final inputFinder = find.byKey(const Key('chat_input_textfield'));
      final textField = tester.widget<TextField>(inputFinder);
      expect(textField.minLines, 1);
      expect(textField.maxLines, 5);
      expect(textField.keyboardType, TextInputType.multiline);
      expect(textField.textCapitalization, TextCapitalization.sentences);

      final singleLineHeight = tester.getSize(inputFinder).height;

      await tester.enterText(inputFinder, 'Linea 1\nLinea 2\nLinea 3\nLinea 4');
      await tester.pumpAndSettle();
      final fourLinesHeight = tester.getSize(inputFinder).height;
      expect(fourLinesHeight, greaterThan(singleLineHeight));

      await tester.enterText(inputFinder, 'L1\nL2\nL3\nL4\nL5');
      await tester.pumpAndSettle();
      final fiveLinesHeight = tester.getSize(inputFinder).height;

      await tester.enterText(inputFinder, 'L1\nL2\nL3\nL4\nL5\nL6\nL7\nL8');
      await tester.pumpAndSettle();
      final eightLinesHeight = tester.getSize(inputFinder).height;
      expect(eightLinesHeight, closeTo(fiveLinesHeight, 1.0));
    });

    testWidgets('auto-runs live deep-dive when opened from Dashboard Consultar without artificial user bubble (AI-08)', (tester) async {
      fakeGeminiService.customResponse = {
        'text': 'Aquí tienes el detalle en vivo: en **Unicasa** pagaste **\$ 3,60** frente a **\$ 4,50** en **Farmatodo**.',
      };

      final chatProvider = ChatProvider()
        ..startInsightDeepDive('Pagaste **\$ 4,50** por **Café Molido** en **Farmatodo**, un **25%** más que en **Unicasa**.');

      await tester.pumpWidget(createWidgetUnderTest(chatProvider: chatProvider));
      await tester.pumpAndSettle();

      expect(fakeGeminiService.callCount, 1);
      expect(chatProvider.pendingInsightDeepDive, isNull);
      expect(chatProvider.hasUserMessages, isFalse);
      expect(chatProvider.messages.length, 2);
      expect(chatProvider.messages.first['text'], contains('Sobre el análisis de hoy:'));
      expect(chatProvider.messages.last['text'], contains('Aquí tienes el detalle en vivo'));
      expect(find.textContaining('Aquí tienes el detalle en vivo'), findsOneWidget);
      expect(find.textContaining('**'), findsNothing);
      expect(find.byKey(const Key('chat_copy_message_btn_1')), findsOneWidget);

      // Tocar Copiar en la respuesta del asistente muestra confirmación en SnackBar
      await tester.tap(find.byKey(const Key('chat_copy_message_btn_1')));
      await tester.pump();
      expect(find.text('Mensaje copiado al portapapeles'), findsOneWidget);
      await tester.pumpAndSettle();
    });

    testWidgets('oculta Reportar respuesta en el saludo inicial', (tester) async {
      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      expect(find.text('Reportar respuesta', skipOffstage: false), findsNothing);
    });

    testWidgets('envía el reporte con motivo y comentario', (tester) async {
      final chatProvider = ChatProvider(initialMessages: [
        {'role': 'user', 'text': '¿Cuánto gasté este mes?'},
        {'role': 'assistant', 'text': 'Gastaste más de lo presupuestado.'},
      ]);

      await tester.pumpWidget(createWidgetUnderTest(chatProvider: chatProvider));
      await tester.pumpAndSettle();

      final reportButton = find.text('Reportar respuesta', skipOffstage: false);
      expect(reportButton, findsOneWidget);

      await tester.tap(reportButton);
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('chat_report_reason_Ofensiva')));
      await tester.pump();

      final selectedChip = tester.widget<ChoiceChip>(
        find.byKey(const Key('chat_report_reason_Ofensiva')),
      );
      final unselectedChip = tester.widget<ChoiceChip>(
        find.byKey(const Key('chat_report_reason_Inexacta')),
      );
      expect(selectedChip.selected, isTrue);
      expect(selectedChip.selectedColor, AppColors.surface);
      expect(selectedChip.side?.color, AppColors.primaryDark);
      expect(unselectedChip.selected, isFalse);
      expect(unselectedChip.backgroundColor, AppColors.surface);
      expect(unselectedChip.side?.color, AppColors.border);

      await tester.enterText(
        find.byKey(const Key('chat_report_comment_field')),
        'El monto está mal',
      );

      await tester.tap(find.byKey(const Key('chat_report_submit_button')));
      await tester.pumpAndSettle();

      expect(fakeAiReportService.callCount, 1);
      expect(fakeAiReportService.lastTexto, 'Gastaste más de lo presupuestado.');
      expect(fakeAiReportService.lastMotivo, 'Ofensiva');
      expect(fakeAiReportService.lastComentario, 'El monto está mal');
      expect(
        find.text('Gracias por tu reporte. Lo revisaremos para mejorar el asistente.'),
        findsOneWidget,
      );
    });

    testWidgets('mantiene el diálogo y muestra error si el envío falla', (tester) async {
      fakeAiReportService.shouldFail = true;
      final chatProvider = ChatProvider(initialMessages: [
        {'role': 'user', 'text': 'Hola'},
        {'role': 'assistant', 'text': 'Respuesta de prueba.'},
      ]);

      await tester.pumpWidget(createWidgetUnderTest(chatProvider: chatProvider));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Reportar respuesta', skipOffstage: false));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('chat_report_submit_button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('chat_report_error_text')), findsOneWidget);
      expect(find.text('Enviar reporte'), findsOneWidget);
    });

    testWidgets('Etapa 0: consulta puntual directa evita consultas SQLite de señales ocultas y omite ruido', (tester) async {
      fakeGastoProvider.gastos.add(
        GastoModel(
          id: 1,
          uuid: 'uuid-direct-1',
          fecha: '2026-11-10',
          comercio: 'Panadería Sol',
          moneda: 'USD',
          totalOriginal: 500,
          totalUsd: 500,
          categoria: 'Alimentación',
          creadoEn: '2026-11-10T10:00:00Z',
          items: [
            ItemGastoModel(descripcion: 'Pan', cantidad: 2, precioUnitario: 250, total: 500, categoria: 'Alimentación'),
          ],
        ),
      );

      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), '¿Cuánto gasté en pan?');
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.send));
      await tester.pump();
      await tester.pumpAndSettle();

      expect(fakeDb.getGastosByMonthCalls, 0);
      expect(fakeDb.findPriceHistoryCalls, 0);
      final ctx = fakeGeminiService.lastContextData!;
      expect(ctx.containsKey('contexto_temporal'), isFalse);
      expect(ctx.containsKey('comparativa_mes_anterior'), isFalse);
      expect(ctx.containsKey('diferencias_precios'), isFalse);
      expect(ctx.containsKey('gastos_hormiga'), isFalse);
    });

    testWidgets('Etapa 0: chat normal inyecta comparativa_mes_anterior y contexto_temporal ante consulta comparativa', (tester) async {
      final now = ChatContextBuilder.resolveVenezuelaDate();
      fakeGastoProvider.mockSelectedYear = now.year;
      fakeGastoProvider.mockSelectedMonth = now.month;
      final prevMonth = now.month == 1 ? 12 : now.month - 1;
      final prevYear = now.month == 1 ? now.year - 1 : now.year;
      final curDateStr = '${now.year}-${now.month.toString().padLeft(2, '0')}-01';
      final prevDateStr = '$prevYear-${prevMonth.toString().padLeft(2, '0')}-01';

      fakeDb.prevMonthGastos = [
        GastoModel(
          id: 99,
          uuid: 'uuid-prev-99',
          fecha: prevDateStr,
          comercio: 'Unicasa',
          moneda: 'USD',
          totalOriginal: 12000,
          totalUsd: 12000,
          categoria: 'Alimentación',
          creadoEn: '${prevDateStr}T10:00:00Z',
        ),
      ];
      fakeGastoProvider.gastos.add(
        GastoModel(
          id: 1,
          uuid: 'uuid-cur-1',
          fecha: curDateStr,
          comercio: 'Unicasa',
          moneda: 'USD',
          totalOriginal: 4000,
          totalUsd: 4000,
          categoria: 'Alimentación',
          creadoEn: '${curDateStr}T10:00:00Z',
        ),
      );

      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), '¿Estoy gastando más que el mes pasado?');
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.send));
      await tester.pump();
      await tester.pumpAndSettle();

      expect(fakeDb.getGastosByMonthCalls, 1);
      expect(fakeDb.findPriceHistoryCalls, 0);
      final ctx = fakeGeminiService.lastContextData!;
      expect(ctx.containsKey('contexto_temporal'), isTrue);
      expect(ctx.containsKey('comparativa_mes_anterior'), isTrue);
      expect(ctx.containsKey('resumen_mes_referenciado'), isTrue);
      expect(ctx.containsKey('diferencias_precios'), isFalse);
    });

    testWidgets('Etapa 0: conserva el borrador escrito al salir y volver a ChatScreen y lo limpia al enviar', (tester) async {
      final sharedChatProvider = ChatProvider();
      await tester.pumpWidget(createWidgetUnderTest(chatProvider: sharedChatProvider));
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('chat_input_textfield')), 'Borrador que no debe perderse');
      await tester.pump();
      expect(sharedChatProvider.draftText, 'Borrador que no debe perderse');

      // Desmontar ChatScreen simulando salida a otra pestaña
      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: Text('Inicio'))));
      await tester.pumpAndSettle();

      // Volver a montar ChatScreen con el mismo ChatProvider
      await tester.pumpWidget(createWidgetUnderTest(chatProvider: sharedChatProvider));
      await tester.pumpAndSettle();

      final restoredField = tester.widget<TextField>(find.byKey(const Key('chat_input_textfield')));
      expect(restoredField.controller?.text, 'Borrador que no debe perderse');

      // Al enviar, el borrador se limpia en controlador y en ChatProvider
      await tester.tap(find.byIcon(Icons.send));
      await tester.pump();
      await tester.pumpAndSettle();
      expect(sharedChatProvider.draftText, '');
    });

    testWidgets('Etapa 0: inicio de mes sin gastos actuales igual entrega comparativa_mes_anterior y resumen_mes_referenciado', (tester) async {
      final now = ChatContextBuilder.resolveVenezuelaDate();
      fakeGastoProvider.mockSelectedYear = now.year;
      fakeGastoProvider.mockSelectedMonth = now.month;
      final prevMonth = now.month == 1 ? 12 : now.month - 1;
      final prevYear = now.month == 1 ? now.year - 1 : now.year;
      final prevDateStr = '$prevYear-${prevMonth.toString().padLeft(2, '0')}-20';

      fakeDb.prevMonthGastos = [
        GastoModel(
          id: 201,
          uuid: 'uuid-prev-201',
          fecha: prevDateStr,
          comercio: 'Panadería Sol',
          moneda: 'USD',
          totalOriginal: 300,
          totalUsd: 300,
          categoria: 'Alimentación',
          creadoEn: '${prevDateStr}T10:00:00Z',
        ),
      ];

      await tester.pumpWidget(createWidgetUnderTest());
      await tester.pumpAndSettle();

      await tester.enterText(find.byKey(const Key('chat_input_textfield')), '¿Estoy gastando más que el mes pasado?');
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.send));
      await tester.pump();
      await tester.pumpAndSettle();

      final ctx = fakeGeminiService.lastContextData!;
      expect(ctx['comparativa_mes_anterior'], isNotNull);
      expect(ctx['comparativa_mes_anterior']['mes_anterior_completo_usd'], 3.0);
      expect(ctx['resumen_mes_referenciado'], isNotNull);
      expect(ctx['resumen_mes_referenciado']['gastos_hormiga']['total_usd'], 3.0);
    });

    testWidgets('ChatScreen en ruta independiente respeta SafeArea inferior Edge-to-Edge', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<GastoProvider>.value(value: fakeGastoProvider),
            ChangeNotifierProvider<SettingsProvider>.value(value: fakeSettingsProvider),
            ChangeNotifierProvider<ChatProvider>(create: (_) => ChatProvider()),
          ],
          child: MaterialApp(
            home: MediaQuery(
              data: const MediaQueryData(
                size: Size(360, 800),
                padding: EdgeInsets.only(bottom: 48),
              ),
              child: ChatScreen(
                showBackButton: true,
                geminiService: fakeGeminiService,
                dbHelper: fakeDb,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final inputRect = tester.getRect(find.byKey(const Key('chat_input_textfield')));
      expect(inputRect.bottom, lessThanOrEqualTo(800.0 - 48.0));
    });
  });
}
