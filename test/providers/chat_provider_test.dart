import 'package:flutter_test/flutter_test.dart';
import 'package:gastoscan_ai/providers/chat_provider.dart';

void main() {
  group('ChatProvider Tests', () {
    test('initializes with default welcome greeting', () {
      final provider = ChatProvider();
      expect(provider.messages.length, 1);
      expect(provider.messages.first['role'], 'assistant');
      expect(provider.messages.first['text'], ChatProvider.initialGreeting);
      expect(provider.isLoading, isFalse);
      expect(provider.hasUserMessages, isFalse);
    });

    test('initializes with custom initial messages when provided', () {
      final custom = [
        {'role': 'user', 'text': 'Hola'},
        {'role': 'assistant', 'text': 'Saludos'}
      ];
      final provider = ChatProvider(initialMessages: custom);
      expect(provider.messages.length, 2);
      expect(provider.messages.first['text'], 'Hola');
      expect(provider.hasUserMessages, isTrue);
    });

    test('addMessage appends message and notifies listeners', () {
      final provider = ChatProvider();
      int notifyCount = 0;
      provider.addListener(() => notifyCount++);

      provider.addMessage({'role': 'user', 'text': '¿Cuánto gasté hoy?'});

      expect(provider.messages.length, 2);
      expect(provider.messages.last['text'], '¿Cuánto gasté hoy?');
      expect(provider.hasUserMessages, isTrue);
      expect(notifyCount, 1);
    });

    test('setLoading changes isLoading state and notifies listeners', () {
      final provider = ChatProvider();
      int notifyCount = 0;
      provider.addListener(() => notifyCount++);

      provider.setLoading(true);
      expect(provider.isLoading, isTrue);
      expect(notifyCount, 1);

      // Calling with same value does not notify redundantly
      provider.setLoading(true);
      expect(notifyCount, 1);

      provider.setLoading(false);
      expect(provider.isLoading, isFalse);
      expect(notifyCount, 2);
    });

    test('clearConversation resets back to initial greeting and resets loading', () {
      final provider = ChatProvider();
      provider.addMessage({'role': 'user', 'text': 'Mensaje 1'});
      provider.addMessage({'role': 'assistant', 'text': 'Respuesta 1'});
      provider.setDraftText('Borrador pendiente');
      provider.setLoading(true);

      expect(provider.messages.length, 3);
      expect(provider.isLoading, isTrue);
      expect(provider.draftText, 'Borrador pendiente');

      int notifyCount = 0;
      provider.addListener(() => notifyCount++);

      provider.clearConversation();

      expect(provider.messages.length, 1);
      expect(provider.messages.first['text'], ChatProvider.initialGreeting);
      expect(provider.isLoading, isFalse);
      expect(provider.hasUserMessages, isFalse);
      expect(provider.draftText, '');
      expect(notifyCount, 1);
    });

    test('setDraftText persiste el borrador en memoria sin disparar notifyListeners por tecla', () {
      final provider = ChatProvider();
      int notifyCount = 0;
      provider.addListener(() => notifyCount++);

      provider.setDraftText('¿Cuánto gasté en noviembre?');
      expect(provider.draftText, '¿Cuánto gasté en noviembre?');
      expect(notifyCount, 0);

      provider.setDraftText('');
      expect(provider.draftText, '');
      expect(notifyCount, 0);
    });

    test('presentDetailedInsight replaces initial greeting when no user messages exist', () {
      final provider = ChatProvider();
      provider.presentDetailedInsight('Consejo detallado sobre tus compras de Alimentación.');

      expect(provider.messages.length, 1);
      expect(provider.messages.first['role'], 'assistant');
      expect(provider.messages.first['text'], 'Consejo detallado sobre tus compras de Alimentación.');
      expect(provider.hasUserMessages, isFalse);
    });

    test('presentDetailedInsight appends to existing conversation and avoids duplicates', () {
      final provider = ChatProvider();
      provider.addMessage({'role': 'user', 'text': 'Hola'});
      provider.addMessage({'role': 'assistant', 'text': '¿En qué te ayudo?'});

      // ChatProvider arranca con 1 mensaje (initialGreeting) + 2 mensajes = 3; al anexar el insight pasa a 4
      provider.presentDetailedInsight('Detalle ampliado del consejo de Inicio.');
      expect(provider.messages.length, 4);
      expect(provider.messages.last['text'], 'Detalle ampliado del consejo de Inicio.');

      // Si se invoca de nuevo con el mismo texto consecutivo, no lo duplica
      provider.presentDetailedInsight('Detalle ampliado del consejo de Inicio.');
      expect(provider.messages.length, 4);
    });

    test('startInsightDeepDive posts assistant insight without artificial user bubble and sets pending prompt', () {
      final provider = ChatProvider();
      provider.startInsightDeepDive('Pagaste **\$ 4,50** por **Café** en **Farmatodo**.');

      expect(provider.messages.length, 1);
      expect(provider.messages.first['role'], 'assistant');
      expect(provider.messages.first['text'], contains('Sobre el análisis de hoy:'));
      expect(provider.hasUserMessages, isFalse);
      expect(provider.pendingInsightDeepDive, 'Pagaste **\$ 4,50** por **Café** en **Farmatodo**.');

      final consumed = provider.consumePendingInsightDeepDive();
      expect(consumed, 'Pagaste **\$ 4,50** por **Café** en **Farmatodo**.');
      expect(provider.pendingInsightDeepDive, isNull);

      // Simula que llegó la respuesta en vivo del asistente en ChatScreen
      provider.addMessage({
        'role': 'assistant',
        'text': 'Aquí tienes el desglose detallado de tu compra de Café en Farmatodo.',
      });
      expect(provider.messages.length, 2);

      // Si el usuario vuelve a Inicio sin haber interactuado y toca Consultar -> sobre el MISMO consejo,
      // NO debe volver a agregar la burbuja ni volver a activar pendingInsightDeepDive
      provider.startInsightDeepDive('Pagaste **\$ 4,50** por **Café** en **Farmatodo**.');
      expect(provider.messages.length, 2);
      expect(provider.pendingInsightDeepDive, isNull);
    });
  });

  group('ChatProvider.buildApiHistory', () {
    Map<String, dynamic> msg(String role, String text) => {'role': role, 'text': text};

    test('recuerda el dato dado varios turnos atrás (caso reportado)', () {
      final messages = [
        msg('assistant', ChatProvider.initialGreeting),
        msg('user', 'Gasté 12 dólares en harina y café en el Central Madeirense'),
        msg('assistant', '¿Quieres que lo registre?'),
        msg('user', 'como?'),
        msg('assistant', 'Puedo registrarlo como gasto o en tu lista. ¿Qué tienes en mente?'),
        msg('user', 'como gasto'),
        msg('assistant', 'Entendido. ¿Qué compraste, en qué comercio y cuánto pagaste?'),
        msg('user', 'lo que te dije antes'),
      ];

      final history = ChatProvider.buildApiHistory(messages);

      expect(history.length, 7);
      expect(history.first['text'], contains('Central Madeirense'));
      expect(history.last['text'], 'lo que te dije antes');
    });

    test('omite el saludo inicial y los textos vacíos', () {
      final history = ChatProvider.buildApiHistory([
        msg('assistant', ChatProvider.initialGreeting),
        msg('assistant', '   '),
        msg('user', 'Hola'),
      ]);

      expect(history, [
        {'role': 'user', 'text': 'Hola'},
      ]);
    });

    test('respeta el tope de mensajes y conserva el orden cronológico', () {
      final messages = List.generate(30, (i) => msg(i.isEven ? 'user' : 'assistant', 'm$i'));

      final history = ChatProvider.buildApiHistory(messages);

      expect(history.length, ChatProvider.maxApiMessages);
      expect(history.first['text'], 'm10');
      expect(history.last['text'], 'm29');
    });

    test('corta por tamaño sin saltar mensajes intermedios', () {
      final history = ChatProvider.buildApiHistory(
        [
          msg('user', 'antiguo corto'),
          msg('assistant', 'x' * 60),
          msg('user', 'reciente'),
        ],
        maxChars: 50,
      );

      expect(history, [
        {'role': 'user', 'text': 'reciente'},
      ]);
    });

    test('siempre incluye el mensaje más reciente aunque supere el tope de tamaño', () {
      final largo = 'y' * 9000;
      final history = ChatProvider.buildApiHistory([
        msg('user', 'previo'),
        msg('user', largo),
      ]);

      expect(history.length, 1);
      expect(history.single['text'], largo);
    });

    test('conserva un mensaje inicial del asistente (análisis de Consultar)', () {
      final history = ChatProvider.buildApiHistory([
        msg('assistant', 'Sobre el análisis de hoy:\n\nPagaste más por Café.'),
        msg('assistant', 'Desglose detallado.'),
        msg('user', '¿Y cómo lo reduzco?'),
      ]);

      expect(history.length, 3);
      expect(history.first['role'], 'assistant');
      expect(history.first['text'], contains('Sobre el análisis de hoy'));
    });

    test('normaliza roles desconocidos a user', () {
      final history = ChatProvider.buildApiHistory([
        {'role': null, 'text': 'sin rol'},
      ]);

      expect(history.single['role'], 'user');
    });
  });
}
