import test from 'node:test';
import assert from 'node:assert/strict';
import {
    INITIAL_CHAT_GREETING,
    DEFAULT_CHAT_SUGGESTIONS,
    getVenezuelaTodayIso,
    getDefaultExpenseDateForMonth,
    parseExtractionDate,
    resolveSpokenExpenseDate,
    buildSavingsHealthInBudgetCurrency,
    buildTemporalContext,
    selectChatSignals,
    buildSemanticChatContext,
    isShoppingListQuery,
    prepareChatExtractions,
    createExtractionQueue,
    transitionExtractionItem,
    sliceRecentChatMessages,
    escapeHtml,
    formatAssistantMessageHtml,
    mapChatHttpError,
    detectsExpenseEditOrDeleteIntent,
    evaluateExpenseEditComplexity,
    buildUpdatedExpenseForChat,
    buildExpenseActionProposal,
    isExpenseStillFresh,
    versionTokenForExpense,
} from '../src/lib/ai-assistant.js';

const LIVE_RATES = { usd: 50.0, eur: 54.0, usdt: 58.0 };

test('getVenezuelaTodayIso y getDefaultExpenseDateForMonth usan calendario VET (UTC-4)', () => {
    // 2026-11-21T01:30:00Z en UTC ya es 21 de noviembre, pero en Caracas (UTC-4) es 20 de noviembre 21:30
    const lateEveningUtc = new Date('2026-11-21T01:30:00.000Z');
    assert.equal(getVenezuelaTodayIso(lateEveningUtc), '2026-11-20');

    // Mes actual devuelve hoy; febrero acota día 31 al 28
    assert.equal(
        getDefaultExpenseDateForMonth({ selectedYear: 2026, selectedMonth: 11, todayCaracasIso: '2026-11-20' }),
        '2026-11-20'
    );
    assert.equal(
        getDefaultExpenseDateForMonth({ selectedYear: 2026, selectedMonth: 2, todayCaracasIso: '2026-03-31' }),
        '2026-02-28'
    );
});

test('parseExtractionDate y resolveSpokenExpenseDate resuelven ayer, antier, hace X días, DD/MM/YYYY y neutralizan futuro', () => {
    const today = '2026-11-20';
    assert.equal(parseExtractionDate('03/11/2026', today), '2026-11-03');
    assert.equal(parseExtractionDate('03-11-26', today), '2026-11-03');
    assert.equal(parseExtractionDate('2026-11-03', today), '2026-11-03');

    assert.equal(resolveSpokenExpenseDate('Ayer compré pan en 5$', '2026-10-01', today), '2026-11-19');
    assert.equal(resolveSpokenExpenseDate('Antier pagué el agua', '2026-11-20', today), '2026-11-18');
    assert.equal(resolveSpokenExpenseDate('Hace 3 días gasté 10$', '2026-11-20', today), '2026-11-17');
    assert.equal(resolveSpokenExpenseDate('Hace dos días compré café', '2026-11-20', today), '2026-11-18');
    // Sin referencia temporal -> siempre hoy (neutraliza alucinación del modelo)
    assert.equal(resolveSpokenExpenseDate('Compré queso en 8$', '2025-04-12', today), '2026-11-20');
    // Referencia de calendario sin año explícito -> fuerza año actual
    assert.equal(resolveSpokenExpenseDate('El 5 de noviembre gasté 20$', '2025-11-05', today), '2026-11-05');
    // Fecha futura -> bloqueada y devuelta como hoy
    assert.equal(resolveSpokenExpenseDate('El 25 de noviembre compré harina', '2026-11-25', today), '2026-11-20');
});

test('buildSemanticChatContext calcula salud en moneda del presupuesto (VES) y excluye impuestos con isTaxItem', () => {
    const gastos = [
        {
            fecha: '2026-11-10',
            comercio: 'Excelsior Gama',
            categoria: 'Alimentación',
            moneda: 'VES',
            total_original: 100000, // Bs. 1.000,00
            total_usd: 2000,        // $20,00
            total_usdt: 1724,       // 17,24 USDT
            tasa_cambio: 50.0,
            tasa_usdt: 58.0,
            tasa_eur: 54.0,
            items: [
                { descripcion: 'Harina PAN', cantidad: 2, total: 50000 },
                { descripcion: 'IVA 16%', cantidad: 1, total: 16000 },
                { descripcion: 'IVA 8%', cantidad: 1, total: 8000 },
                { descripcion: 'Impuesto', cantidad: 1, total: 5000 },
                { descripcion: 'Tax', cantidad: 1, total: 5000 },
                { descripcion: 'Queso blanco', cantidad: 1, total: 16000 },
            ],
        },
        {
            // Documento sin fecha (comprueba comparador defensivo en ultimas_compras)
            comercio: 'Farmatodo',
            categoria: 'Salud',
            moneda: 'USD',
            total_original: 1000, // $10,00
            total_usd: 1000,
            total_usdt: 1000,
            tasa_cambio: 50.0,
            items: [{ descripcion: 'Acetaminofen', cantidad: 1, total: 1000 }],
        },
    ];

    const presupuesto = {
        general: 5000,     // Bs. 5.000
        meta_ahorro: 1000, // Bs. 1.000 -> límite = Bs. 4.000
        moneda: 'VES',
        categorias: { Alimentación: 3000 },
    };

    // Aunque el usuario esté mirando el lente USD en el panel, la salud de ahorro DEBE ir en VES
    const { snapshot } = buildSavingsHealthInBudgetCurrency({
        gastos,
        presupuesto,
        liveRates: LIVE_RATES,
        selectedYear: 2026,
        selectedMonth: 11,
        todayCaracasIso: '2026-11-15',
    });
    assert.equal(snapshot.limiteParaGastar, 4000);
    // sumVes = 1000 (VES) + 10 * 50 (USD) = 1500 Bs -> proyectado a 30 días desde día 15 = 3000 Bs
    assert.equal(snapshot.gastoAcumulado, 1500);
    assert.equal(snapshot.gastoProyectadoFinDeMes, 3000);
    assert.equal(snapshot.status, 'protegida');

    const ctx = buildSemanticChatContext({
        gastos,
        presupuesto,
        liveRates: LIVE_RATES,
        selectedYear: 2026,
        selectedMonth: 11,
        todayCaracasIso: '2026-11-15',
    });

    assert.equal(ctx.moneda_principal, 'VES');
    assert.equal(ctx.moneda_presupuesto, 'VES');
    assert.equal(ctx.periodo_consultado, '2026-11');
    assert.equal('brecha_capturada' in ctx, false);
    assert.equal(ctx.total_usd, 30);
    assert.equal(ctx.total_usd_bcv, 30);
    assert.equal(ctx.total_ves, 1500);
    assert.equal(ctx.limite_para_gastar, 4000);
    // Con solo 2 gastos en el mes, la proyección debe bloquearse (pocos_gastos)
    assert.equal(ctx.gasto_proyectado_fin_mes, null);
    assert.equal(ctx.contexto_temporal.proyeccion_confiable, false);
    assert.equal(ctx.contexto_temporal.motivo_sin_proyeccion, 'pocos_gastos');
    assert.equal(ctx.lista_compras, null);
    assert.equal(ctx.lista_compras_disponible, false);

    // Verificar exclusión de IVA 16%, IVA 8%, Impuesto y Tax en top_productos_mes
    // Ordenado por total_usd DESC (Harina PAN $10 cant 2 -> Acetaminofen $10 cant 1 -> Queso blanco $3.20)
    const nombresTop = ctx.top_productos_mes.map((p) => p.producto);
    assert.deepEqual(nombresTop, ['Harina PAN', 'Acetaminofen', 'Queso blanco']);
    // Verificar prorrateo USD de Harina PAN: (50000 / 100000) * 20 = $10.00
    assert.equal(ctx.top_productos_mes[0].total_usd, 10);
    // Verificar top_comercios
    assert.equal(ctx.top_comercios[0].comercio, 'Excelsior Gama');
    // Verificar 7 campos exactos en ultimas_compras
    assert.deepEqual(Object.keys(ctx.ultimas_compras[0]), [
        'fecha',
        'comercio',
        'categoria',
        'moneda',
        'monto_original',
        'total_usd',
        'total_usdt',
    ]);
});

test('isShoppingListQuery NO intercepta ninguna de las 3 sugerencias iniciales web, pero sí intercepta lista de compras', () => {
    assert.equal(DEFAULT_CHAT_SUGGESTIONS.length, 3);
    for (const s of DEFAULT_CHAT_SUGGESTIONS) {
        assert.equal(
            isShoppingListQuery(s.label),
            false,
            `El chip "${s.label}" no debe activar el aviso de lista de compras`
        );
    }
    assert.equal(isShoppingListQuery('Anota leche en mi lista de compras'), true);
    assert.equal(isShoppingListQuery('¿Qué tengo en mi lista?'), true);
    assert.equal(isShoppingListQuery('cualquier texto', 'agregar_items_lista_compras'), true);
});

test('prepareChatExtractions: EUR + BS_USDT fuerza BS_BCV y usa tasa EUR, inferencia de método, repregunta y múltiples comercios', () => {
    const today = '2026-11-20';

    // 1. I1: EUR con BS_USDT -> fuerza BS_BCV y usa liveRates.eur (54.0)
    const eurRes = prepareChatExtractions({
        callArgs: {
            comercio: 'Zara',
            moneda: 'EUR',
            monto_original: 40,
            total_usd: 43.2,
            metodo_liquidacion: 'BS_USDT',
            categoria: 'Ropa',
            items: [{ descripcion: 'Camisa blanca', cantidad: 2, precio_unitario: 20 }],
        },
        rawUserText: 'Pagué 40 euros en Zara a paralelo',
        liveRates: LIVE_RATES,
        todayCaracasIso: today,
    });
    assert.equal(eurRes.type, 'extractions');
    assert.equal(eurRes.prefills[0].moneda, 'EUR');
    assert.equal(eurRes.prefills[0].metodoLiquidacion, 'BS_BCV');
    assert.equal(eurRes.prefills[0].tasaCambioDetectada, 54.0);
    assert.equal(eurRes.prefills[0].items[0].precio, '20.00');
    assert.equal(eurRes.prefills[0].items[0].total, '40.00');

    // 2. I5: Inferencia de método desde texto ("pago móvil" -> BS_BCV) y clasificación automática de ítem
    const pagoMovilRes = prepareChatExtractions({
        callArgs: {
            comercio: 'Farmatodo',
            moneda: 'USD',
            monto_original: 12,
            total_usd: 12,
            categoria: 'Otros',
            items: [{ descripcion: 'Acetaminofen 500mg', cantidad: 1, precio_unitario: 12 }],
        },
        rawUserText: 'Gasté 12 dólares en Farmatodo por pago móvil',
        liveRates: LIVE_RATES,
        todayCaracasIso: today,
    });
    assert.equal(pagoMovilRes.prefills[0].metodoLiquidacion, 'BS_BCV');
    assert.equal(pagoMovilRes.prefills[0].items[0].categoria, 'Salud');

    // 3. I5: Repregunta cuando falta precio en compra pasada
    const noPriceRes = prepareChatExtractions({
        callArgs: {
            comercio: 'New Market',
            monto_original: 0,
            total_usd: 0,
            items: [{ descripcion: 'Queso', cantidad: 1 }],
        },
        rawUserText: 'Compré queso en New Market',
        liveRates: LIVE_RATES,
        todayCaracasIso: today,
    });
    assert.equal(noPriceRes.type, 'clarification');
    assert.match(noPriceRes.clarificationText, /cuánto te costó en total/i);

    // 4. I5: Múltiples comercios en args.gastos (3 compras)
    const multiRes = prepareChatExtractions({
        callArgs: {
            gastos: [
                { comercio: 'Farmatodo', moneda: 'USD', monto_original: 10, categoria: 'Salud', items: [{ descripcion: 'Ibuprofeno', cantidad: 1, precio_unitario: 10 }] },
                { comercio: 'Panadería', moneda: 'VES', monto_original: 250, categoria: 'Alimentación', items: [{ descripcion: 'Pan campesino', cantidad: 2, precio_unitario: 125 }] },
                { comercio: 'Estación de Servicio', moneda: 'USD', monto_original: 15, categoria: 'Transporte', items: [{ descripcion: 'Gasolina', cantidad: 1, precio_unitario: 15 }] },
            ],
        },
        rawUserText: 'Ayer compré en Farmatodo, Panadería y gasolina',
        liveRates: LIVE_RATES,
        todayCaracasIso: today,
    });
    assert.equal(multiRes.type, 'extractions');
    assert.equal(multiRes.prefills.length, 3);
    assert.equal(multiRes.prefills[0].fecha, '2026-11-19');
    assert.equal(multiRes.prefills[1].moneda, 'VES');
    assert.equal(multiRes.prefills[1].items[0].precio, '125.00');
    assert.equal(multiRes.prefills[1].items[0].total, '250.00');
});

test('B2: Máquina de estados de cola de compras distingue save de close_without_save, guardar 2 de 3 y descartar 1 de 2', () => {
    const prefills = [
        { __isExpensePrefill: true, comercio: 'Comercio 1', totalOriginalFixed: '10.00' },
        { __isExpensePrefill: true, comercio: 'Comercio 2', totalOriginalFixed: '20.00' },
        { __isExpensePrefill: true, comercio: 'Comercio 3', totalOriginalFixed: '30.00' },
    ];
    let queue = createExtractionQueue(prefills, 'msg1');
    assert.equal(queue.length, 3);
    assert.equal(queue[0].status, 'pending');

    // Abrir la compra 2 de 3 y guardarla
    ({ queue } = transitionExtractionItem(queue, 'msg1_2', 'open'));
    assert.equal(queue[1].status, 'opened');

    let nextPendingItem;
    ({ queue, nextPendingItem } = transitionExtractionItem(queue, 'msg1_2', 'save', { gastoId: 'g-2' }));
    assert.equal(queue[1].status, 'saved');
    assert.equal(queue[1].savedGastoId, 'g-2');
    assert.equal(nextPendingItem.id, 'msg1_1');

    // Doble guarda B2: cerrar el modal después de guardar NO debe revertir 'saved' a 'pending'
    ({ queue } = transitionExtractionItem(queue, 'msg1_2', 'close_without_save'));
    assert.equal(queue[1].status, 'saved');

    // Abrir la compra 1 y cerrarla sin guardar -> vuelve a 'pending'
    ({ queue } = transitionExtractionItem(queue, 'msg1_1', 'open'));
    assert.equal(queue[0].status, 'opened');
    ({ queue } = transitionExtractionItem(queue, 'msg1_1', 'close_without_save'));
    assert.equal(queue[0].status, 'pending');

    // Descartar la compra 1 -> pasa a 'discarded' y sugiere la compra 3
    ({ queue, nextPendingItem } = transitionExtractionItem(queue, 'msg1_1', 'discard'));
    assert.equal(queue[0].status, 'discarded');
    assert.equal(nextPendingItem.id, 'msg1_3');
});

test('B3: sliceRecentChatMessages conserva contrato exacto { role: user|assistant, text } para el Worker', () => {
    const history = [
        { role: 'assistant', text: 'Hola', extraField: 'ignore' },
        { role: 'user', text: 'Uno' },
        { role: 'assistant', text: 'Dos' },
        { role: 'user', text: 'Tres' },
        { role: 'assistant', text: 'Cuatro' },
        { role: 'user', text: 'Cinco' },
    ];
    const sliced = sliceRecentChatMessages(history, 5);
    assert.equal(sliced.length, 5);
    assert.deepEqual(Object.keys(sliced[0]), ['role', 'text']);
    assert.equal(sliced[0].role, 'user');
    assert.equal(sliced[0].text, 'Uno');
    assert.equal(sliced[1].role, 'assistant');
    assert.equal(sliced[1].text, 'Dos');
    assert.equal('content' in sliced[1], false);
});

test('B3b: sliceRecentChatMessages usa tope por defecto de 20 mensajes / 8000 chars y omite saludo inicial', () => {
    const history = [
        { role: 'assistant', text: INITIAL_CHAT_GREETING },
        { role: 'assistant', text: '   ' },
        { role: 'user', text: 'Gasté 12 dólares en harina y café en el Central Madeirense' },
        { role: 'assistant', text: '¿Quieres que lo registre?' },
        { role: 'user', text: 'como?' },
        { role: 'assistant', text: 'Puedo registrarlo como gasto o en tu lista.' },
        { role: 'user', text: 'como gasto' },
        { role: 'assistant', text: '¿Qué compraste y cuánto pagaste?' },
        { role: 'user', text: 'lo que te dije antes' },
    ];
    const sliced = sliceRecentChatMessages(history);
    assert.equal(sliced.length, 7);
    assert.match(sliced[0].text, /Central Madeirense/);
    assert.equal(sliced[sliced.length - 1].text, 'lo que te dije antes');

    // Respeta tope de 20 mensajes
    const longHistory = Array.from({ length: 30 }, (_, i) => ({
        role: i % 2 === 0 ? 'user' : 'assistant',
        text: `m${i}`,
    }));
    const capped = sliceRecentChatMessages(longHistory);
    assert.equal(capped.length, 20);
    assert.equal(capped[0].text, 'm10');
    assert.equal(capped[19].text, 'm29');

    // Corta por tamaño sin saltar mensajes intermedios y siempre incluye el más reciente
    const byChars = sliceRecentChatMessages(
        [
            { role: 'user', text: 'antiguo corto' },
            { role: 'assistant', text: 'x'.repeat(60) },
            { role: 'user', text: 'reciente' },
        ],
        20,
        50
    );
    assert.deepEqual(byChars, [{ role: 'user', text: 'reciente' }]);

    const hugeLast = 'y'.repeat(9000);
    const oversized = sliceRecentChatMessages([
        { role: 'user', text: 'previo' },
        { role: 'user', text: hugeLast },
    ]);
    assert.equal(oversized.length, 1);
    assert.equal(oversized[0].text, hugeLast);
});

test('Seguridad XSS en texto del asistente, comercio e ítems y mapeo de errores HTTP', () => {
    const xssPayload = '<script>alert(1)</script>**Seguro**<img src=x onerror=alert(2)>';
    const html = formatAssistantMessageHtml(xssPayload);
    assert.equal(html.includes('<script>'), false);
    assert.equal(html.includes('<img'), false);
    assert.equal(html.includes('&lt;script&gt;'), true);
    assert.equal(html.includes('<strong class="font-bold text-slate-900">Seguro</strong>'), true);

    assert.equal(escapeHtml('Farmatodo <img onerror=1>'), 'Farmatodo &lt;img onerror=1&gt;');

    // Errores HTTP: 401, 413, 429 diario vs ráfaga, 502/503, 504 y timeout
    assert.match(mapChatHttpError(401), /sesión/i);
    assert.match(mapChatHttpError(413), /tamaño/i);
    assert.match(
        mapChatHttpError(429, { dailyLimitReached: true }),
        /50 consultas compartidas/i
    );
    assert.match(
        mapChatHttpError(429, { dailyLimitReached: false }),
        /muy rápido/i
    );
    assert.match(mapChatHttpError(503), /alta demanda/i);
    assert.match(mapChatHttpError(504), /conexión/i);
    assert.match(mapChatHttpError(0, null, { isAbort: true }), /45 s/i);
});

test('AI-11 Etapa 0 Web: paridad de selector, proyección confiable, normalización AI-06 y cero brecha_capturada', () => {
    // 1. Selector determinista
    const directSel = selectChatSignals({ currentMessage: '¿Cuánto gasté en pan?' });
    assert.equal(directSel.intentGroup, 'direct_or_action');
    assert.equal(directSel.includeTemporalContext, false);
    assert.equal(directSel.includeTopComercios, false);

    const followupSel = selectChatSignals({
        currentMessage: '¿y por qué?',
        previousUserMessage: '¿Estoy gastando más que el mes pasado?',
    });
    assert.equal(followupSel.intentGroup, 'followup_inherited');
    assert.equal(followupSel.includePrevMonthComparison, true);
    assert.equal(followupSel.includeTemporalContext, true);

    // 2. Normalización AI-06 (legada (G) + IVA 16% vs imputada) + proyección confiable con >= 3 gastos
    const gastos = [
        {
            fecha: '2026-11-05',
            comercio: 'Unicasa',
            categoria: 'Alimentación',
            moneda: 'USD',
            total_original: 1160,
            total_usd: 1160,
            total_usdt: 1160,
            items: [
                { descripcion: 'Harina PAN (G)', cantidad: 1, total: 1000 },
                { descripcion: 'IVA 16%', cantidad: 1, total: 160 },
            ],
        },
        {
            fecha: '2026-11-10',
            comercio: 'Farmatodo',
            categoria: 'Alimentación',
            moneda: 'USD',
            total_original: 1160,
            total_usd: 1160,
            total_usdt: 1160,
            items: [
                { descripcion: 'Harina PAN', cantidad: 1, total: 1160, base_imponible_original: 1000 },
            ],
        },
        {
            fecha: '2026-11-12',
            comercio: 'Automercado',
            categoria: 'Alimentación',
            moneda: 'USD',
            total_original: 3680,
            total_usd: 3680,
            total_usdt: 3680,
            items: [
                { descripcion: 'Carne de res', cantidad: 1, total: 3680 },
            ],
        },
    ];

    const presupuesto = { general: 300, meta_ahorro: 50, moneda: 'USD', categorias: {} };

    // Día 15 con 3 gastos -> proyección confiable = (60 / 15) * 30 = 120
    const ctxReliable = buildSemanticChatContext({
        gastos,
        presupuesto,
        liveRates: LIVE_RATES,
        selectedYear: 2026,
        selectedMonth: 11,
        todayCaracasIso: '2026-11-15',
        currentMessage: '¿Cómo voy con mi presupuesto este mes?',
    });
    assert.equal('brecha_capturada' in ctxReliable, false);
    assert.equal(ctxReliable.gasto_proyectado_fin_mes, 120);
    assert.equal(ctxReliable.contexto_temporal.proyeccion_confiable, true);
    assert.equal(ctxReliable.contexto_temporal.motivo_sin_proyeccion, null);
    // Ordenado por total_usd DESC: Carne ($36.80) > Harina PAN unificada ($23.20)
    assert.equal(ctxReliable.top_productos_mes[0].producto, 'Carne de res');
    assert.equal(ctxReliable.top_productos_mes[1].producto, 'Harina PAN');
    assert.equal(ctxReliable.top_productos_mes[1].total_usd, 23.2);
    assert.equal(ctxReliable.top_productos_mes[1].cantidad, 2);

    // Consulta puntual -> omite contexto_temporal y top_comercios
    const ctxDirect = buildSemanticChatContext({
        gastos,
        presupuesto,
        liveRates: LIVE_RATES,
        selectedYear: 2026,
        selectedMonth: 11,
        todayCaracasIso: '2026-11-15',
        currentMessage: '¿Cuánto gasté en pan?',
    });
    assert.equal('contexto_temporal' in ctxDirect, false);
    assert.equal('top_comercios' in ctxDirect, false);

    // Día 2 -> inicio_de_mes; mes pasado -> mes_cerrado
    const tInicio = buildTemporalContext({
        selectedYear: 2026,
        selectedMonth: 11,
        cantidadComprasMes: 5,
        snapshot: { gastoAcumulado: 200 },
        monedaPresupuesto: 'USD',
        todayCaracasIso: '2026-11-02',
    });
    assert.equal(tInicio.proyeccion_confiable, false);
    assert.equal(tInicio.motivo_sin_proyeccion, 'inicio_de_mes');
    assert.equal(tInicio.gasto_proyectado_fin_mes, null);

    const tCerrado = buildTemporalContext({
        selectedYear: 2026,
        selectedMonth: 10,
        cantidadComprasMes: 10,
        snapshot: { gastoAcumulado: 250 },
        monedaPresupuesto: 'USD',
        todayCaracasIso: '2026-11-21',
    });
    assert.equal(tCerrado.es_mes_actual, false);
    assert.equal(tCerrado.motivo_sin_proyeccion, 'mes_cerrado');
    assert.equal(tCerrado.gasto_proyectado_fin_mes, null);
});

test('AI-11 Etapa 0 Web: historial multi-mes, rangos y comparativa siempre activa el 4 de diciembre', () => {
    const allGastos = [
        {
            fecha: '2026-11-12',
            comercio: 'Panadería Sol',
            categoria: 'Alimentación',
            moneda: 'USD',
            total_original: 600,
            total_usd: 600,
            total_usdt: 600,
            items: [{ descripcion: 'Pan', cantidad: 1, total: 600 }],
        },
        {
            fecha: '2026-11-22',
            comercio: 'Unicasa',
            categoria: 'Alimentación',
            moneda: 'USD',
            total_original: 8000,
            total_usd: 8000,
            total_usdt: 8000,
            items: [{ descripcion: 'Mercado', cantidad: 1, total: 8000 }],
        },
        {
            fecha: '2026-10-15',
            comercio: 'Farmatodo',
            categoria: 'Salud',
            moneda: 'USD',
            total_original: 5000,
            total_usd: 5000,
            total_usdt: 5000,
            items: [{ descripcion: 'Medicina', cantidad: 1, total: 5000 }],
        },
    ];

    // 1. El 4 de diciembre con $0 en diciembre: "¿Estoy gastando más que el mes pasado?"
    const ctxPrev = buildSemanticChatContext({
        gastos: [],
        allGastos,
        presupuesto: { general: 300, meta_ahorro: 50, moneda: 'USD', categorias: {} },
        liveRates: LIVE_RATES,
        selectedYear: 2026,
        selectedMonth: 12,
        todayCaracasIso: '2026-12-04',
        currentMessage: '¿Estoy gastando más que el mes pasado?',
    });
    assert.ok(ctxPrev.comparativa_mes_anterior);
    assert.equal(ctxPrev.comparativa_mes_anterior.actual_a_la_fecha_usd, 0);
    assert.equal(ctxPrev.comparativa_mes_anterior.mes_anterior_completo_usd, 86);
    assert.ok(ctxPrev.resumen_mes_referenciado);
    assert.equal(ctxPrev.resumen_mes_referenciado.periodo, '2026-11');
    assert.equal(ctxPrev.resumen_mes_referenciado.gastos_hormiga.total_usd, 6);

    // 2. Rango: "¿Cuánto gasté en los últimos 3 meses?"
    const ctxRange = buildSemanticChatContext({
        gastos: [],
        allGastos,
        presupuesto: { general: 300, meta_ahorro: 50, moneda: 'USD', categorias: {} },
        liveRates: LIVE_RATES,
        selectedYear: 2026,
        selectedMonth: 12,
        todayCaracasIso: '2026-12-04',
        currentMessage: '¿Cuánto gasté en los últimos 3 meses?',
    });
    assert.ok(ctxRange.resumen_rango_historico);
    assert.equal(ctxRange.resumen_rango_historico.rango, 'ultimos_3_meses');
    assert.equal(ctxRange.resumen_rango_historico.total_acumulado_usd, 136);
    assert.equal(ctxRange.resumen_rango_historico.desglose_mensual.length, 3);

    // 3. Consulta puntual del mes actual NO carga historial
    const ctxDirect = buildSemanticChatContext({
        gastos: [],
        allGastos,
        presupuesto: { general: 300, meta_ahorro: 50, moneda: 'USD', categorias: {} },
        liveRates: LIVE_RATES,
        selectedYear: 2026,
        selectedMonth: 12,
        todayCaracasIso: '2026-12-04',
        currentMessage: '¿Cuánto gasté en pan?',
    });
    assert.equal('resumen_mes_referenciado' in ctxDirect, false);
    assert.equal('resumen_rango_historico' in ctxDirect, false);

    // 4. Registro de compra con mes "diciembre" NO dispara historial ni analysis_or_budget
    const selDicRecord = selectChatSignals({
        currentMessage: 'El 3 de diciembre compré harina en 5$',
        referenceYear: 2027,
        referenceMonth: 1,
    });
    assert.equal(selDicRecord.intentGroup, 'direct_or_action');
    assert.equal(selDicRecord.historyRequest, null);
});

test('buildSemanticChatContext unifica Newmarket y New Market y prorratea totales_categoria por ítems', () => {
    const gastos = [
        {
            fecha: '2026-11-10',
            comercio: 'Newmarket',
            categoria: 'Alimentación',
            moneda: 'USD',
            total_original: 3000,
            total_usd: 3000,
            items: [
                { descripcion: 'Pollo', cantidad: 1, total: 2000, categoria: 'Alimentación' },
                { descripcion: 'Champú', cantidad: 1, total: 1000, categoria: 'Higiene' },
            ],
        },
        {
            fecha: '2026-11-18',
            comercio: 'NEWMARKET, C.A. J-40123456-7',
            categoria: 'Alimentación',
            moneda: 'USD',
            total_original: 2500,
            total_usd: 2500,
            items: [
                { descripcion: 'Queso', cantidad: 1, total: 2500, categoria: 'Alimentación' },
            ],
        },
        {
            fecha: '2026-11-24',
            comercio: 'New Market',
            categoria: 'Alimentación',
            moneda: 'USD',
            total_original: 2480,
            total_usd: 2480,
            items: [
                { descripcion: 'Pan', cantidad: 1, total: 2480, categoria: 'Alimentación' },
            ],
        },
    ];

    const ctx = buildSemanticChatContext({
        gastos,
        presupuesto: { general: 550, meta_ahorro: 50, moneda: 'USD', categorias: {} },
        liveRates: LIVE_RATES,
        selectedYear: 2026,
        selectedMonth: 11,
        todayCaracasIso: '2026-11-25',
    });

    assert.equal(ctx.top_comercios.length, 1);
    assert.equal(ctx.top_comercios[0].comercio, 'Newmarket');
    assert.equal(ctx.top_comercios[0].visitas, 3);
    assert.equal(ctx.top_comercios[0].total_usd, 79.8);
    assert.equal(ctx.ultimas_compras.every((u) => u.comercio === 'Newmarket'), true);
    assert.equal(ctx.totales_categoria['Alimentación'], 69.8);
    assert.equal(ctx.totales_categoria['Higiene'], 10);
});

test('registrar_gasto con varios ítems sin precio_unitario mantiene 0.00 y hereda categoría en Otros artículos', () => {
    const result = prepareChatExtractions({
        callArgs: {
            comercio: 'La Colonial',
            fecha: '2026-12-09',
            moneda: 'USD',
            monto_original: 22.4,
            total_usd: 22.4,
            categoria: 'Alimentación',
            items: [
                { descripcion: 'Tomate', cantidad: 1 },
                { descripcion: 'Naranjas', cantidad: 3 },
                { descripcion: 'Otros artículos', cantidad: 1 },
            ],
        },
        rawUserText: 'Compré tomate, 3 naranjas y otras cosas en La Colonial por 22.40 dólares',
        liveRates: LIVE_RATES,
        todayCaracasIso: '2026-12-09',
    });

    assert.equal(result.type, 'extractions');
    const prefills = result.prefills;
    assert.equal(prefills.length, 1);
    assert.equal(prefills[0].totalOriginal, 22.4);
    assert.equal(prefills[0].items.length, 3);
    assert.equal(prefills[0].items[0].precio, '0.00');
    assert.equal(prefills[0].items[1].precio, '0.00');
    assert.equal(prefills[0].items[2].descripcion, 'Otros artículos');
    assert.equal(prefills[0].items[2].precio, '0.00');
    assert.equal(prefills[0].items[2].categoria, 'Alimentación');
});

test('buildSemanticChatContext excluye ítems en 0 y Otros artículos de top_productos_mes', () => {
    const gastos = [
        {
            fecha: '2026-12-09',
            comercio: 'La Colonial',
            categoria: 'Alimentación',
            moneda: 'USD',
            total_original: 2240,
            total_usd: 2240,
            items: [
                { descripcion: 'Tomate', cantidad: 1, total: 0, categoria: 'Alimentación' },
                { descripcion: 'Otros artículos', cantidad: 1, total: 0, categoria: 'Alimentación' },
            ],
        },
        {
            fecha: '2026-12-08',
            comercio: 'Farmatodo',
            categoria: 'Salud',
            moneda: 'USD',
            total_original: 850,
            total_usd: 850,
            items: [
                { descripcion: 'Acetaminofén', cantidad: 1, total: 850, categoria: 'Salud' },
            ],
        },
    ];

    const ctx = buildSemanticChatContext({
        gastos,
        presupuesto: { general: 300, meta_ahorro: 0, moneda: 'USD', categorias: {} },
        liveRates: LIVE_RATES,
        selectedYear: 2026,
        selectedMonth: 12,
        todayCaracasIso: '2026-12-10',
    });

    assert.equal(ctx.top_productos_mes.length, 1);
    assert.equal(ctx.top_productos_mes[0].producto, 'Acetaminofén');
    assert.equal(ctx.totales_categoria['Alimentación'], 22.4);
});

test('selectChatSignals conserva diferencias_precios al repreguntar/dudar tras análisis de Inicio y respeta acciones explícitas', () => {
    const selFollowup = selectChatSignals({
        currentMessage: 'En serio? No creo que el medio cartón costará 1,24$. Puedes revisar?',
        activeInsightContext: 'El precio del Huevo Medio Cartón (E) subió un 100% en 60 días.',
        knownProductNames: ['Huevo Medio Cartón (E)'],
        referenceYear: 2026,
        referenceMonth: 12,
    });
    assert.equal(selFollowup.includePriceFindings, true);
    assert.equal(selFollowup.intentGroup, 'followup_inherited');

    const selPartial = selectChatSignals({
        currentMessage: 'No creo que el medio cartón costará 1,24$.',
        knownProductNames: ['Huevo Medio Cartón (E)'],
        referenceYear: 2026,
        referenceMonth: 12,
    });
    assert.equal(selPartial.includePriceFindings, true);
    assert.equal(selPartial.intentGroup, 'prices');

    const selAction = selectChatSignals({
        currentMessage: 'Agrega leche a la lista de compras',
        activeInsightContext: 'El precio del Huevo Medio Cartón (E) subió un 100% en 60 días.',
        referenceYear: 2026,
        referenceMonth: 12,
    });
    assert.equal(selAction.includePriceFindings, false);
    assert.equal(selAction.intentGroup, 'direct_or_action');
});


test('AI-12 web: detecta intención de edición/borrado sin confundir lista de compras', () => {
    assert.equal(detectsExpenseEditOrDeleteIntent('Cambia el gasto de Farmatodo de ayer a $18,50'), true);
    assert.equal(detectsExpenseEditOrDeleteIntent('Borra el café de $3 que anoté hoy'), true);
    assert.equal(detectsExpenseEditOrDeleteIntent('Borra leche de mi lista de compras'), false);
    assert.equal(detectsExpenseEditOrDeleteIntent('¿Cuánto gasté este mes?'), false);

    const sel = selectChatSignals({
        currentMessage: 'Elimina la compra de Farmatodo de noviembre',
        referenceYear: 2026,
        referenceMonth: 12,
    });
    assert.equal(sel.includeExpenseCandidates, true);
    assert.ok(sel.historyRequest);
});

test('AI-12 web: evalúa complejidad fiscal/ítems y conserva tasas históricas al editar monto', () => {
    const simpleGasto = {
        id: 'doc-1',
        uuid: 'u-1',
        fecha: '2026-12-21',
        comercio: 'Farmatodo',
        moneda: 'USD',
        total_original: 1500,
        total_usd: 1500,
        total_usdt: 1200,
        tasa_cambio: 51.2,
        tasa_usdt: 64.0,
        categoria: 'Higiene',
        creado_en: '2026-12-21T10:00:00.000Z',
        items: [{ descripcion: 'Jabón', cantidad: 1, precio_unitario: 1500, total: 1500, categoria: 'Higiene' }],
    };

    const compSimple = evaluateExpenseEditComplexity(simpleGasto, { nuevoMonto: 18.5, nuevaCategoria: 'Salud' });
    assert.equal(compSimple.requiresFullReview, false);

    const updated = buildUpdatedExpenseForChat(simpleGasto, { nuevoMonto: 18.5, nuevaCategoria: 'Salud' });
    assert.equal(updated.total_original, 1850);
    assert.equal(updated.total_usd, 1850);
    assert.equal(updated.tasa_cambio, 51.2);
    assert.equal(updated.tasa_usdt, 64.0);
    assert.equal(updated.categoria, 'Salud');
    assert.equal(updated.items[0].categoria, 'Salud');
    assert.equal(updated.items[0].total, 1850);

    const complexGasto = {
        ...simpleGasto,
        items: [
            { descripcion: 'Arroz', cantidad: 1, precio_unitario: 500, total: 500, categoria: 'Alimentación' },
            { descripcion: 'IVA 16%', cantidad: 1, precio_unitario: 80, total: 80, categoria: 'Alimentación' },
        ],
    };
    const compIva = evaluateExpenseEditComplexity(complexGasto, { nuevoMonto: 10 });
    assert.equal(compIva.requiresFullReview, true);

    const mixedCats = {
        ...simpleGasto,
        items: [
            { descripcion: 'Arroz', cantidad: 1, precio_unitario: 500, total: 500, categoria: 'Alimentación' },
            { descripcion: 'Champú', cantidad: 1, precio_unitario: 1000, total: 1000, categoria: 'Higiene' },
        ],
    };
    const compMixed = evaluateExpenseEditComplexity(mixedCats, { nuevaCategoria: 'Salud' });
    assert.equal(compMixed.requiresFullReview, true);
});

test('AI-12 web: resuelve candidatos ambiguos, rechaza IDs alucinados y valida vigencia', () => {
    const g1 = {
        id: 'd1', uuid: 'u-1', fecha: '2026-12-21', comercio: 'Farmatodo', moneda: 'USD',
        total_original: 1500, total_usd: 1500, tasa_cambio: 51.2, categoria: 'Higiene',
        creado_en: '2026-12-21T10:00:00.000Z', actualizado_en: '2026-12-21T10:05:00.000Z',
        items: [{ descripcion: 'Jabón', cantidad: 1, precio_unitario: 1500, total: 1500, categoria: 'Higiene' }],
    };
    const g2 = { ...g1, id: 'd2', uuid: 'u-2', fecha: '2026-12-18', total_original: 620, total_usd: 620 };

    // ID alucinado -> null
    assert.equal(
        buildExpenseActionProposal({
            callName: 'proponer_borrado_gasto',
            args: { gasto_id: 'inventado-99' },
            candidatesPool: [g1, g2],
        }),
        null
    );

    // Ambigüedad -> selecting
    const amb = buildExpenseActionProposal({
        callName: 'proponer_borrado_gasto',
        args: { gasto_ids_candidatos: ['u-1', 'u-2'] },
        candidatesPool: [g1, g2],
    });
    assert.equal(amb.status, 'selecting');
    assert.equal(amb.candidates.length, 2);

    // Vigencia (stale check)
    const token = versionTokenForExpense(g1);
    assert.equal(isExpenseStillFresh(g1, token), true);
    assert.equal(isExpenseStillFresh({ ...g1, actualizado_en: '2026-12-21T11:00:00.000Z' }, token), false);
    assert.equal(isExpenseStillFresh({ ...g1, eliminado_en: '2026-12-21T12:00:00.000Z' }, token), false);
});
