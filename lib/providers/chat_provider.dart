import 'package:flutter/foundation.dart';

/// Provider que mantiene en memoria la conversación del asistente IA
/// durante toda la sesión activa de la app.
class ChatProvider with ChangeNotifier {
  static const String initialGreeting =
      '¡Hola! Puedo analizar tus finanzas, darte consejos para ahorrar, registrar gastos o agregar productos a tu lista de compras. ¿Por dónde empezamos?';

  /// Tope de mensajes de historial enviados a `/chat-analyst` (el Worker acepta hasta 50).
  static const int maxApiMessages = 20;

  /// Tope aproximado de caracteres del historial enviado a `/chat-analyst`.
  static const int maxApiChars = 8000;

  /// Construye el historial que se envía a la IA con ventana acotada por cantidad y tamaño.
  ///
  /// Recorre desde el mensaje más reciente hacia atrás y se detiene al llegar a
  /// [maxMessages] o al superar [maxChars]. El mensaje más reciente siempre se incluye.
  /// Omite el saludo inicial y los textos vacíos. Conserva el orden cronológico.
  static List<Map<String, String>> buildApiHistory(
    List<Map<String, dynamic>> messages, {
    int maxMessages = maxApiMessages,
    int maxChars = maxApiChars,
  }) {
    final selected = <Map<String, String>>[];
    var usedChars = 0;

    for (var i = messages.length - 1; i >= 0; i--) {
      if (selected.length >= maxMessages) break;

      final text = messages[i]['text']?.toString().trim() ?? '';
      if (text.isEmpty || text == initialGreeting) continue;

      if (selected.isNotEmpty && usedChars + text.length > maxChars) break;

      final role = messages[i]['role']?.toString() == 'assistant' ? 'assistant' : 'user';
      selected.add({'role': role, 'text': text});
      usedChars += text.length;
    }

    return selected.reversed.toList();
  }

  final List<Map<String, dynamic>> _messages = [];
  bool _isLoading = false;
  String? _pendingInsightDeepDive;
  String? _lastDeepDivedInsight;
  String _draftText = '';

  ChatProvider({List<Map<String, dynamic>>? initialMessages}) {
    if (initialMessages != null && initialMessages.isNotEmpty) {
      _messages.addAll(initialMessages);
    } else {
      _resetToInitialGreeting();
    }
  }

  List<Map<String, dynamic>> get messages => List.unmodifiable(_messages);
  bool get isLoading => _isLoading;
  bool get hasUserMessages => _messages.any((m) => m['role'] == 'user');
  String? get pendingInsightDeepDive => _pendingInsightDeepDive;
  String? get lastDeepDivedInsight => _lastDeepDivedInsight;
  String get draftText => _draftText;

  /// Persiste el borrador escrito en el campo de entrada durante la sesión activa
  /// sin notificar listeners por cada pulsación de tecla.
  void setDraftText(String text) {
    _draftText = text;
  }

  void _resetToInitialGreeting() {
    _messages.clear();
    _messages.add({
      'role': 'assistant',
      'text': initialGreeting,
    });
  }

  void addMessage(Map<String, dynamic> message) {
    _messages.add(message);
    notifyListeners();
  }

  /// Actualiza un mensaje existente in-place (p. ej. estado de tarjetas interactivas AI-12).
  void updateMessageAt(int index, Map<String, dynamic> updatedMessage) {
    if (index < 0 || index >= _messages.length) return;
    _messages[index] = updatedMessage;
    notifyListeners();
  }

  /// Presenta en el chat un consejo como mensaje del asistente (sin disparar llamada en vivo).
  void presentDetailedInsight(String detailedInsight) {
    final clean = detailedInsight.trim();
    if (clean.isEmpty) return;

    if (_messages.isNotEmpty && _messages.last['text'] == clean) {
      return;
    }

    if (!hasUserMessages &&
        _messages.length == 1 &&
        _messages.first['text'] == initialGreeting) {
      _messages[0] = {
        'role': 'assistant',
        'text': clean,
      };
    } else {
      _messages.add({
        'role': 'assistant',
        'text': clean,
      });
    }
    notifyListeners();
  }

  /// Inicia una profundización en vivo desde el botón `Consultar ->` de Inicio.
  /// Es idempotente para el mismo consejo: si el usuario ya abrió `Consultar ->` para
  /// este consejo, regresó a Inicio sin interactuar y vuelve a tocar `Consultar ->`,
  /// NO vuelve a agregar burbujas ni vuelve a disparar la petición a Gemini.
  void startInsightDeepDive(String insightText) {
    final clean = insightText.trim();
    if (clean.isEmpty) return;

    final introBubble = 'Sobre el análisis de hoy:\n\n$clean';
    final alreadyHasIntro = _messages.any((m) => m['text'] == introBubble);

    if (_lastDeepDivedInsight == clean && alreadyHasIntro) {
      return;
    }

    if (!alreadyHasIntro) {
      if (!hasUserMessages &&
          _messages.length == 1 &&
          _messages.first['text'] == initialGreeting) {
        _messages[0] = {
          'role': 'assistant',
          'text': introBubble,
        };
      } else {
        _messages.add({
          'role': 'assistant',
          'text': introBubble,
        });
      }
    }

    _lastDeepDivedInsight = clean;
    _pendingInsightDeepDive = clean;
    notifyListeners();
  }

  /// Consume el consejo pendiente de profundización en vivo (solo se dispara una vez).
  String? consumePendingInsightDeepDive() {
    final pending = _pendingInsightDeepDive;
    _pendingInsightDeepDive = null;
    return pending;
  }

  void setLoading(bool loading) {
    if (_isLoading != loading) {
      _isLoading = loading;
      notifyListeners();
    }
  }

  void clearConversation() {
    _resetToInitialGreeting();
    _isLoading = false;
    _pendingInsightDeepDive = null;
    _lastDeepDivedInsight = null;
    _draftText = '';
    notifyListeners();
  }
}
