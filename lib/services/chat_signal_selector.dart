/// Par inmutable año/mes para consultas históricas bajo demanda en SQLite.
class ChatHistoryTarget {
  final int year;
  final int month;

  const ChatHistoryTarget(this.year, this.month);

  @override
  bool operator ==(Object other) =>
      other is ChatHistoryTarget && other.year == year && other.month == month;

  @override
  int get hashCode => Object.hash(year, month);
}

/// Solicitud determinista de contexto histórico (un mes puntual o rango de meses).
class ChatHistoryRequest {
  /// `'single_month'` o `'month_range'`.
  final String kind;
  final String label;
  final List<ChatHistoryTarget> targets;
  final bool includeComparisonToCurrent;

  const ChatHistoryRequest({
    required this.kind,
    required this.label,
    required this.targets,
    this.includeComparisonToCurrent = false,
  });
}

/// Resultado determinista del selector de señales para el Asistente IA.
/// Decide qué señales locales de SQLite y contexto temporal/histórico deben
/// calcularse y enviarse al Worker según la intención del turno del usuario.
class ChatSignalSelection {
  final bool includeAntExpenses;
  final bool includePrevMonthComparison;
  final bool includePriceFindings;
  final bool includeTemporalContext;
  final bool includeTopComercios;
  final bool includeExpenseCandidates;
  final String intentGroup;
  final ChatHistoryRequest? historyRequest;

  const ChatSignalSelection({
    required this.includeAntExpenses,
    required this.includePrevMonthComparison,
    required this.includePriceFindings,
    required this.includeTemporalContext,
    required this.includeTopComercios,
    this.includeExpenseCandidates = false,
    required this.intentGroup,
    this.historyRequest,
  });

  const ChatSignalSelection.directOrAction({
    this.historyRequest,
    this.includeExpenseCandidates = false,
  })  : includeAntExpenses = false,
        includePrevMonthComparison = false,
        includePriceFindings = false,
        includeTemporalContext = false,
        includeTopComercios = false,
        intentGroup = 'direct_or_action';

  const ChatSignalSelection.all({
    this.intentGroup = 'analysis_or_budget',
    this.historyRequest,
    this.includeExpenseCandidates = false,
  })  : includeAntExpenses = true,
        includePrevMonthComparison = true,
        includePriceFindings = true,
        includeTemporalContext = true,
        includeTopComercios = true;

  const ChatSignalSelection.neutral({
    this.historyRequest,
    this.includeExpenseCandidates = false,
  })  : includeAntExpenses = false,
        includePrevMonthComparison = false,
        includePriceFindings = false,
        includeTemporalContext = true,
        includeTopComercios = false,
        intentGroup = 'neutral';

  bool get needsAnyHiddenSignal =>
      includeAntExpenses || includePrevMonthComparison || includePriceFindings;

  bool get needsHistoricalData => historyRequest != null;

  ChatSignalSelection copyWith({
    bool? includeAntExpenses,
    bool? includePrevMonthComparison,
    bool? includePriceFindings,
    bool? includeTemporalContext,
    bool? includeTopComercios,
    bool? includeExpenseCandidates,
    String? intentGroup,
    ChatHistoryRequest? historyRequest,
  }) {
    return ChatSignalSelection(
      includeAntExpenses: includeAntExpenses ?? this.includeAntExpenses,
      includePrevMonthComparison:
          includePrevMonthComparison ?? this.includePrevMonthComparison,
      includePriceFindings: includePriceFindings ?? this.includePriceFindings,
      includeTemporalContext:
          includeTemporalContext ?? this.includeTemporalContext,
      includeTopComercios: includeTopComercios ?? this.includeTopComercios,
      includeExpenseCandidates:
          includeExpenseCandidates ?? this.includeExpenseCandidates,
      intentGroup: intentGroup ?? this.intentGroup,
      historyRequest: historyRequest ?? this.historyRequest,
    );
  }
}

/// Selector determinista (sin llamadas a LLM) que clasifica la consulta del usuario
/// para inyectar únicamente las señales locales relevantes y evitar ruido o
/// consultas SQLite innecesarias en preguntas directas o registros de gastos.
class ChatSignalSelector {
  static final RegExp _nonWordChars = RegExp(r'[^a-z0-9\s]+');
  static final RegExp _multiSpace = RegExp(r'\s+');

  static final RegExp _shoppingListCue = RegExp(
    r'\b(lista de compras|mi lista|a la lista|en la lista|de la lista|tengo que comprar|falta por comprar|pendiente en mi lista|pendientes en mi lista)\b',
  );

  static final RegExp _shoppingListVerb = RegExp(
    r'^(agrega|agregar|anota|anotar|pon|poner|quita|quitar|elimina|eliminar|borra|borrar|marca|marcar|tacha|tachar|cambia|cambiar|renombra|renombrar)\b',
  );

  static final RegExp _recordExpenseVerb = RegExp(
    r'\b(compre|gaste|pague|acabo de comprar|acabo de pagar|acabo de gastar|registra|registrar)\b',
  );

  static final RegExp _expenseEditDeleteVerb = RegExp(
    r'\b(edita|editar|corrige|corregir|modifica|modificar|cambia|cambiar|cambiale|pasalo|pasala|muevelo|muevela|actualiza|actualizar|borra|borrar|elimina|eliminar|quita|quitar|deshaz|deshacer|equivoc|duplicad)\b',
  );

  static final RegExp _expenseNounCue = RegExp(
    r'\b(gasto|gastos|compra|compras|factura|facturas|recibo|recibos|ticket|comprobante|pago|pagos|categoria|monto|precio|fecha|comercio)\b',
  );

  /// Detecta si el mensaje tiene intención de editar o borrar un gasto existente (AI-12).
  static bool detectsExpenseEditOrDeleteIntent(String rawMessage) {
    final normalized = normalizeText(rawMessage);
    if (normalized.isEmpty) return false;
    if (_shoppingListCue.hasMatch(normalized)) return false;
    if (!_expenseEditDeleteVerb.hasMatch(normalized)) return false;
    // Evitar confundir "borra leche" (lista de compras corta sin referencia de gasto/monto/fecha)
    // con "borra el gasto de Farmatodo", "borra el café de $3", "cambia la compra de ayer a Salud".
    final hasExpenseNoun = _expenseNounCue.hasMatch(normalized);
    final hasMoneyOrDate = RegExp(r'\d+|ayer|antier|hoy|lunes|martes|miercoles|jueves|viernes|sabado|domingo|enero|febrero|marzo|abril|mayo|junio|julio|agosto|septiembre|octubre|noviembre|diciembre|mes pasado|reciente|ultimo|ultima').hasMatch(normalized);
    final hasEditOnlyVerb = RegExp(r'\b(edita|editar|corrige|corregir|modifica|modificar|cambiale|pasalo|pasala|muevelo|muevela|actualiza|actualizar|equivoc|duplicad)\b').hasMatch(normalized);
    return hasExpenseNoun || hasMoneyOrDate || hasEditOnlyVerb;
  }

  static final RegExp _questionCue = RegExp(
    r'^(cuanto|cuantos|cuanta|cuantas|que|cual|cuales|donde|como|cuando|por que|estoy|voy|me alcanza|he gastado|llevo)\b',
  );

  static final RegExp _directLookupPattern = RegExp(
    r'^(cuanto|cuanta)\s+(gaste|he gastado|llevo gastado|llevo|pague|compre)\s+(en|de|por)\b',
  );

  static final RegExp _prevMonthPattern = RegExp(
    r'\b(mes pasado|mes anterior|mes previo|meses anteriores|respecto al mes|frente al mes|comparar|comparativa|comparacion|evolucion|mas que antes|menos que antes|mas que el mes|menos que el mes|he gastado mas|gastando mas|gastando menos|aumentando|aumentado|suelo comprar cada mes|aun no he comprado)\b',
  );

  static final RegExp _pricesPattern = RegExp(
    r'\b(mas barato|mas barata|mas caro|mas cara|precio|precios|subido de precio|subieron de precio|subio de precio|aumento de precio|aumentaron de precio|donde comprar|donde me salio|donde consigo|mejor precio|mejores precios|comparador|inflacion|comercios|comercio mas barato|supermercado mas barato)\b',
  );

  static final RegExp _productPriceWord = RegExp(
    r'\b(caro|cara|barato|barata|subio|bajo|comercio|tienda|donde|mejor|costo|costaba|costara|cuesta|costar|valia|vale)\b',
  );

  static final RegExp _antExpensesPattern = RegExp(
    r'\b(hormiga|gastos pequenos|gasto pequeno|compras pequenas|compra pequena|fuga|fugas|chucheria|chucherias|snack|snacks|menores a|pocos dolares|sumando mas de lo que parece|gastos chiquitos)\b',
  );

  static final RegExp _fullAnalysisPattern = RegExp(
    r'\b(ahorrar|ahorro|reducir|recortar|presupuesto|ritmo|en que se me va|en que se me esta yendo|se me fue el dinero|alcanza|alcanzara|proyeccion|cierro el mes|cerrar el mes|resumen|diagnostico|consejo|consejos|recomendacion|recomendaciones|como voy|organizar mis gastos|planificar|planificacion|fin de mes|dias o momentos del mes|suelo gastar mas|sin afectar lo esencial|compromet[a-z]*|estirar mi dinero|estirar el presupuesto)\b',
  );

  static final RegExp _shortFollowupCue = RegExp(
    r'^(y\s+)?(por que|porque|dime mas|cuentame mas|explica|explicame|detalla|detallalo|cuales|cual|como asi|y eso|y el resto|mas detalle|a que se debe|donde|cuanto fue|que mas|y ahora)\b',
  );

  static final RegExp _verificationCue = RegExp(
    r'\b(en serio|seguro|segura|de verdad|revisar|revisa|verifica|verificar|confirmar|confirma|dudo|no creo|esta bien|es correcto|cual factura|que factura|de donde salio|de donde sacaste)\b',
  );

  static final RegExp _lastNMonthsPattern = RegExp(
    r'\bultimos?\s+(\d+|dos|tres|cuatro|cinco|seis|siete|ocho|nueve|diez|once|doce)\s+meses\b',
  );

  static final RegExp _monthsAgoPattern = RegExp(
    r'\bhace\s+(\d+|un|uno|dos|tres|cuatro|cinco|seis|siete|ocho|nueve|diez|once|doce)\s+mes(?:es)?\b',
  );

  static final RegExp _trimestrePattern = RegExp(r'\bultimo\s+trimestre\b');
  static final RegExp _semestrePattern = RegExp(r'\bultimo\s+semestre\b');

  static final RegExp _thisYearPattern = RegExp(
    r'\b(todo el ano|este ano|en el ano|lo que va de ano|lo que va del ano|durante el ano|en lo que va del ano)\b',
  );

  static final RegExp _lastYearPattern = RegExp(
    r'\b(ano pasado|ano anterior)\b',
  );

  static final RegExp _multiMonthGenericPattern = RegExp(
    r'\b(todos los meses|mes a mes|por meses|historial completo|historico|meses anteriores|ultimos meses)\b',
  );

  static final RegExp _prevMonthRefPattern = RegExp(
    r'\b(mes pasado|mes anterior|mes previo|pasado mes|respecto al mes|frente al mes|mas que el mes|menos que el mes|suelo comprar cada mes|aun no he comprado)\b',
  );

  static final RegExp _twoMonthsAgoPattern = RegExp(
    r'\b(mes antepasado|antepasado)\b',
  );

  static final RegExp _explicitYearPattern = RegExp(r'\b(20\d{2})\b');

  static const Map<String, int> _wordNumbers = {
    'un': 1,
    'uno': 1,
    'dos': 2,
    'tres': 3,
    'cuatro': 4,
    'cinco': 5,
    'seis': 6,
    'siete': 7,
    'ocho': 8,
    'nueve': 9,
    'diez': 10,
    'once': 11,
    'doce': 12,
  };

  static const Map<String, int> _spanishMonths = {
    'enero': 1,
    'febrero': 2,
    'marzo': 3,
    'abril': 4,
    'mayo': 5,
    'junio': 6,
    'julio': 7,
    'agosto': 8,
    'septiembre': 9,
    'setiembre': 9,
    'octubre': 10,
    'noviembre': 11,
    'diciembre': 12,
  };

  static final RegExp _namedMonthPattern = RegExp(
    r'\b(enero|febrero|marzo|abril|mayo|junio|julio|agosto|septiembre|setiembre|octubre|noviembre|diciembre)(?:\s+(?:de\s+)?(20\d{2}))?\b',
  );

  /// Normaliza texto en español siguiendo el orden canónico del proyecto:
  /// primero mapea diacríticos latinos y luego limpia signos de puntuación.
  static String normalizeText(String input) {
    final lower = input.trim().toLowerCase();
    if (lower.isEmpty) return '';
    final noAccents = lower
        .replaceAll('á', 'a')
        .replaceAll('é', 'e')
        .replaceAll('í', 'i')
        .replaceAll('ó', 'o')
        .replaceAll('ú', 'u')
        .replaceAll('ü', 'u')
        .replaceAll('ñ', 'n')
        .replaceAll('ç', 'c');
    return noAccents
        .replaceAll(_nonWordChars, ' ')
        .replaceAll(_multiSpace, ' ')
        .trim();
  }

  static ChatHistoryTarget _shiftMonth(int year, int month, int deltaMonths) {
    final total = (year * 12 + (month - 1)) + deltaMonths;
    final y = total ~/ 12;
    final m = (total % 12) + 1;
    return ChatHistoryTarget(y, m);
  }

  static int? _parseSmallNumber(String raw) {
    final numeric = int.tryParse(raw);
    if (numeric != null) return numeric;
    return _wordNumbers[raw];
  }

  /// Detecta si el mensaje referencia un mes pasado puntual o un rango de meses.
  /// Retorna `null` cuando la consulta corresponde únicamente al mes activo.
  static ChatHistoryRequest? detectHistoryRequest({
    required String normalizedMessage,
    required int referenceYear,
    required int referenceMonth,
  }) {
    if (normalizedMessage.isEmpty) return null;

    // 1. Rangos explícitos: "últimos N meses", trimestre, semestre
    final lastNMatch = _lastNMonthsPattern.firstMatch(normalizedMessage);
    if (lastNMatch != null) {
      final rawN = _parseSmallNumber(lastNMatch.group(1) ?? '');
      if (rawN != null && rawN >= 2) {
        final count = rawN.clamp(2, 12);
        final targets = List.generate(
          count,
          (i) => _shiftMonth(referenceYear, referenceMonth, -i),
        );
        return ChatHistoryRequest(
          kind: 'month_range',
          label: 'ultimos_${count}_meses',
          targets: targets,
        );
      }
    }

    if (_trimestrePattern.hasMatch(normalizedMessage)) {
      return ChatHistoryRequest(
        kind: 'month_range',
        label: 'ultimos_3_meses',
        targets: List.generate(
          3,
          (i) => _shiftMonth(referenceYear, referenceMonth, -i),
        ),
      );
    }

    if (_semestrePattern.hasMatch(normalizedMessage)) {
      return ChatHistoryRequest(
        kind: 'month_range',
        label: 'ultimos_6_meses',
        targets: List.generate(
          6,
          (i) => _shiftMonth(referenceYear, referenceMonth, -i),
        ),
      );
    }

    // 2. Año completo o año pasado
    if (_lastYearPattern.hasMatch(normalizedMessage)) {
      final targetYear = referenceYear - 1;
      return ChatHistoryRequest(
        kind: 'month_range',
        label: 'anio_$targetYear',
        targets: List.generate(12, (i) => ChatHistoryTarget(targetYear, 12 - i)),
      );
    }

    if (_thisYearPattern.hasMatch(normalizedMessage)) {
      final targets = List.generate(
        referenceMonth,
        (i) => ChatHistoryTarget(referenceYear, referenceMonth - i),
      );
      return ChatHistoryRequest(
        kind: 'month_range',
        label: 'anio_$referenceYear',
        targets: targets,
      );
    }

    // 3. Meses nombrados explícitamente ("noviembre", "octubre y noviembre", "en agosto 2025")
    final namedMatches = _namedMonthPattern.allMatches(normalizedMessage).toList();
    if (namedMatches.isNotEmpty) {
      final resolvedTargets = <ChatHistoryTarget>[];
      for (final m in namedMatches) {
        final monthName = m.group(1)!;
        final monthNum = _spanishMonths[monthName]!;
        final explicitYear =
            m.group(2) != null ? int.tryParse(m.group(2)!) : null;
        final int targetYear;
        if (explicitYear != null) {
          targetYear = explicitYear;
        } else {
          targetYear =
              monthNum > referenceMonth ? referenceYear - 1 : referenceYear;
        }
        final target = ChatHistoryTarget(targetYear, monthNum);
        if (!resolvedTargets.contains(target)) {
          resolvedTargets.add(target);
        }
      }

      if (resolvedTargets.length >= 2) {
        resolvedTargets.sort((a, b) {
          final byYear = b.year.compareTo(a.year);
          return byYear != 0 ? byYear : b.month.compareTo(a.month);
        });
        return ChatHistoryRequest(
          kind: 'month_range',
          label: 'meses_seleccionados',
          targets: resolvedTargets.take(12).toList(),
        );
      }

      final single = resolvedTargets.first;
      if (single.year != referenceYear || single.month != referenceMonth) {
        final prev = _shiftMonth(referenceYear, referenceMonth, -1);
        final isPrevMonth = single == prev;
        return ChatHistoryRequest(
          kind: 'single_month',
          label:
              '${single.year}-${single.month.toString().padLeft(2, '0')}',
          targets: [single],
          includeComparisonToCurrent: isPrevMonth,
        );
      }
    }

    // 4. Referencia relativa: "hace N meses" / "mes antepasado"
    final monthsAgoMatch = _monthsAgoPattern.firstMatch(normalizedMessage);
    if (monthsAgoMatch != null) {
      final n = _parseSmallNumber(monthsAgoMatch.group(1) ?? '');
      if (n != null && n >= 1) {
        final clamped = n.clamp(1, 12);
        final target = _shiftMonth(referenceYear, referenceMonth, -clamped);
        return ChatHistoryRequest(
          kind: 'single_month',
          label: clamped == 1 ? 'mes_anterior' : 'hace_${clamped}_meses',
          targets: [target],
          includeComparisonToCurrent: clamped == 1,
        );
      }
    }

    if (_twoMonthsAgoPattern.hasMatch(normalizedMessage)) {
      return ChatHistoryRequest(
        kind: 'single_month',
        label: 'hace_2_meses',
        targets: [_shiftMonth(referenceYear, referenceMonth, -2)],
      );
    }

    // 5. Referencia directa al mes anterior ("mes pasado", "mes anterior", etc.)
    if (_prevMonthRefPattern.hasMatch(normalizedMessage)) {
      return ChatHistoryRequest(
        kind: 'single_month',
        label: 'mes_anterior',
        targets: [_shiftMonth(referenceYear, referenceMonth, -1)],
        includeComparisonToCurrent: true,
      );
    }

    // 6. Rango genérico ("mes a mes", "historial completo", "últimos meses")
    if (_multiMonthGenericPattern.hasMatch(normalizedMessage)) {
      return ChatHistoryRequest(
        kind: 'month_range',
        label: 'ultimos_6_meses',
        targets: List.generate(
          6,
          (i) => _shiftMonth(referenceYear, referenceMonth, -i),
        ),
      );
    }

    // 7. Año explícito sin mes ("en 2025", "en 2026")
    final yearMatch = _explicitYearPattern.firstMatch(normalizedMessage);
    if (yearMatch != null) {
      final explicitYear = int.tryParse(yearMatch.group(1) ?? '');
      if (explicitYear != null &&
          explicitYear >= 2020 &&
          explicitYear <= referenceYear) {
        final maxMonth = explicitYear == referenceYear ? referenceMonth : 12;
        return ChatHistoryRequest(
          kind: 'month_range',
          label: 'anio_$explicitYear',
          targets: List.generate(
            maxMonth,
            (i) => ChatHistoryTarget(explicitYear, maxMonth - i),
          ),
        );
      }
    }

    return null;
  }

  /// Selecciona deterministamente las señales necesarias para el turno actual.
  static ChatSignalSelection select({
    required String currentMessage,
    String? previousUserMessage,
    String? activeInsightContext,
    bool forceAllSignals = false,
    Iterable<String> knownProductNames = const [],
    int? referenceYear,
    int? referenceMonth,
  }) {
    final nowVet = DateTime.now().toUtc().subtract(const Duration(hours: 4));
    final refY = referenceYear ?? nowVet.year;
    final refM = referenceMonth ?? nowVet.month;

    if (forceAllSignals) {
      return ChatSignalSelection.all(
        historyRequest: ChatHistoryRequest(
          kind: 'single_month',
          label: 'mes_anterior',
          targets: [_shiftMonth(refY, refM, -1)],
          includeComparisonToCurrent: true,
        ),
      );
    }

    final normalized = normalizeText(currentMessage);
    if (normalized.isEmpty) {
      return const ChatSignalSelection.neutral();
    }

    final currentHistory = detectHistoryRequest(
      normalizedMessage: normalized,
      referenceYear: refY,
      referenceMonth: refM,
    );

    final wordCount = normalized.split(' ').length;
    final bool isShortFollowup =
        wordCount <= 5 && _shortFollowupCue.hasMatch(normalized);
    final bool isVerificationFollowup =
        wordCount <= 25 && _verificationCue.hasMatch(normalized);
    final bool isExplicitAction = _shoppingListCue.hasMatch(normalized) ||
        _shoppingListVerb.hasMatch(normalized) ||
        (!currentMessage.contains('?') &&
            !_questionCue.hasMatch(normalized) &&
            _recordExpenseVerb.hasMatch(normalized));

    // Repreguntas cortas o de verificación heredan la intención del turno previo del usuario
    if (!isExplicitAction &&
        (isShortFollowup || isVerificationFollowup) &&
        previousUserMessage != null &&
        previousUserMessage.trim().isNotEmpty) {
      final prevNorm = normalizeText(previousUserMessage);
      final prevHistory = detectHistoryRequest(
        normalizedMessage: prevNorm,
        referenceYear: refY,
        referenceMonth: refM,
      );
      final prevSelection = _classifyNormalized(
        prevNorm,
        rawMessage: previousUserMessage,
        knownProductNames: knownProductNames,
        historyRequest: currentHistory ?? prevHistory,
      );
      if (prevSelection.needsAnyHiddenSignal || prevSelection.needsHistoricalData) {
        return prevSelection.copyWith(
          intentGroup: 'followup_inherited',
          historyRequest: currentHistory ?? prevSelection.historyRequest,
        );
      }
    }

    // Repregunta o verificación dentro de una conversación iniciada desde un análisis de Inicio
    if (!isExplicitAction &&
        (isShortFollowup || isVerificationFollowup) &&
        activeInsightContext != null &&
        activeInsightContext.trim().isNotEmpty) {
      return ChatSignalSelection.all(
        historyRequest: currentHistory ??
            ChatHistoryRequest(
              kind: 'single_month',
              label: 'mes_anterior',
              targets: [_shiftMonth(refY, refM, -1)],
              includeComparisonToCurrent: true,
            ),
      ).copyWith(intentGroup: 'followup_inherited');
    }

    return _classifyNormalized(
      normalized,
      rawMessage: currentMessage,
      knownProductNames: knownProductNames,
      historyRequest: currentHistory,
    );
  }

  static ChatSignalSelection _classifyNormalized(
    String normalized, {
    required String rawMessage,
    required Iterable<String> knownProductNames,
    ChatHistoryRequest? historyRequest,
  }) {
    if (normalized.isEmpty) {
      return ChatSignalSelection.neutral(historyRequest: historyRequest);
    }

    final bool hasQuestionMark = rawMessage.contains('?');
    final bool isQuestion = hasQuestionMark || _questionCue.hasMatch(normalized);

    final bool wantsPrevMonth = _prevMonthPattern.hasMatch(normalized) ||
        (historyRequest?.includeComparisonToCurrent ?? false);
    final bool wantsPrices = _pricesPattern.hasMatch(normalized) ||
        _mentionsKnownProductWithPriceCue(normalized, knownProductNames);
    final bool wantsAnt = _antExpensesPattern.hasMatch(normalized);
    final bool wantsFullAnalysis = _fullAnalysisPattern.hasMatch(normalized);
    final bool hasHistoricalScope = historyRequest != null;
    final bool hasAnalyticalCue = wantsPrevMonth ||
        wantsPrices ||
        wantsAnt ||
        wantsFullAnalysis ||
        hasHistoricalScope;

    // 0. Edición o borrado asistido de gasto existente (AI-12) -> inyectar candidatos locales
    if (detectsExpenseEditOrDeleteIntent(rawMessage)) {
      return ChatSignalSelection.directOrAction(
        historyRequest: historyRequest,
        includeExpenseCandidates: true,
      );
    }

    // 1. Lista de compras o registro directo de gastos -> 0 señales ocultas ni ruido
    if (!hasAnalyticalCue) {
      if (_shoppingListCue.hasMatch(normalized) ||
          _shoppingListVerb.hasMatch(normalized)) {
        return const ChatSignalSelection.directOrAction();
      }
      if (_directLookupPattern.hasMatch(normalized)) {
        return const ChatSignalSelection.directOrAction();
      }
      if (!isQuestion && _recordExpenseVerb.hasMatch(normalized)) {
        return const ChatSignalSelection.directOrAction();
      }
    }

    // Si es un registro explícito en pasado con fecha ("ayer compré...", "el 3 de noviembre compré pan en 5$"),
    // no cargar resúmenes históricos salvo que sea una pregunta.
    if (!isQuestion &&
        _recordExpenseVerb.hasMatch(normalized) &&
        !_prevMonthPattern.hasMatch(normalized) &&
        !wantsPrices &&
        !wantsAnt &&
        !wantsFullAnalysis) {
      return const ChatSignalSelection.directOrAction();
    }

    // 2. Análisis general, ahorro, presupuesto o ritmo
    if (wantsFullAnalysis) {
      return ChatSignalSelection.all(historyRequest: historyRequest);
    }

    // 3. Señales analíticas específicas (combinables) o consulta histórica
    if (wantsPrevMonth || wantsPrices || wantsAnt || historyRequest != null) {
      final String group;
      if (historyRequest != null && !wantsPrices && !wantsAnt) {
        group = historyRequest.kind == 'month_range'
            ? 'historical_range'
            : 'prev_month';
      } else if (wantsPrevMonth && !wantsPrices && !wantsAnt) {
        group = 'prev_month';
      } else if (wantsPrices && !wantsPrevMonth && !wantsAnt) {
        group = 'prices';
      } else if (wantsAnt && !wantsPrevMonth && !wantsPrices) {
        group = 'ant_expenses';
      } else {
        group = 'analysis_or_budget';
      }

      return ChatSignalSelection(
        includeAntExpenses: wantsAnt,
        includePrevMonthComparison: wantsPrevMonth,
        includePriceFindings: wantsPrices,
        includeTemporalContext: wantsPrevMonth || hasHistoricalScope,
        includeTopComercios: wantsPrices,
        intentGroup: group,
        historyRequest: historyRequest,
      );
    }

    // 4. Consulta neutra no clasificada
    return const ChatSignalSelection.neutral();
  }

  static bool _mentionsKnownProductWithPriceCue(
    String normalizedMessage,
    Iterable<String> knownProductNames,
  ) {
    if (!_productPriceWord.hasMatch(normalizedMessage)) return false;
    for (final rawName in knownProductNames) {
      final normProd = normalizeText(rawName);
      if (normProd.length < 4) continue;
      if (normalizedMessage.contains(normProd)) {
        return true;
      }
      // Coincidencia parcial segura: sub-frase contigua de 2 palabras (>= 8 chars)
      // ej. "huevo medio carton" coincide con "medio carton"
      final tokens = normProd.split(' ').where((t) => t.length >= 2).toList();
      if (tokens.length >= 2) {
        for (int i = 0; i < tokens.length - 1; i++) {
          final bigram = '${tokens[i]} ${tokens[i + 1]}';
          if (bigram.length >= 8 && normalizedMessage.contains(bigram)) {
            return true;
          }
        }
      }
    }
    return false;
  }
}
