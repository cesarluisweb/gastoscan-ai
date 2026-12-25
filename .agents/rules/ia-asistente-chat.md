---
trigger: model_decision
description: "Consultar al modificar el Asistente Financiero en Chat, consejos de Inicio (AiInsightService, AiInsightCard, insight_inicio), contexto venezolano (AI-11), edición/borrado asistido (AI-12), descubrimiento (AI-13), ChatSignalSelector o ai-assistant.js."
---

# Inteligencia Artificial: Asistente Financiero, Chat e Inicio

## 1. Desambiguación de Intenciones en Chat (Texto)
- **Matriz Canónica de 4 Casos (Solo Chat):**
  1. *Compra con precio explícito:* invocar `registrar_gasto`.
  2. *Compra en pasado sin precio* (*"Compré 10 kg de queso en Unimarket"*, *"Gasté en la farmacia"*): prohibido invocar funciones o inventar precios; preguntar: *"Entendido, compraste [producto] en [comercio]. Antes de registrarlo, dime: ¿cuánto te costó en total?"* (La tolerancia a precio `0` directo a formulario aplica **solo** a `modo: "dictado_gasto"`, no al chat.)
  3. *Lista de compras explícita* (*"anota en la lista leche"*, *"tengo que comprar pan"*): invocar `agregar_items_lista_compras`.
  4. *Frase neutra ambigua sin precio ni verbo en pasado* (*"anota una harina pan"*, *"queso blanco"*): preguntar *"¿Deseas agregarlo a tu lista de compras o registrarlo como un gasto realizado?"*.
- **Intercepción Defensiva en `chat_screen.dart`:** Si `registrar_gasto` regresa con `gastos` vacío y `total_usd <= 0` (o sin número ni intención clara de gasto), interceptar localmente con la pregunta del Caso 2 o Caso 4 según corresponda.
- **Cotejo Universal con Lista de Compras:** Todo gasto registrado (manual, escáner, voz o chat) contrasta sus productos contra `getPendingShoppingItems()` y marca como comprados los coincidentes.

## 2. Contexto, Historial, Fiscalidad y Voz del Asistente
- **Contexto Compacto y Ventana Acotada:** Prohibido volcar gastos crudos (`toMap()`) o historial ilimitado. Enviar resumen semántico precalculado (`_buildSemanticChatContext` / `ChatContextBuilder` / `ai-assistant.js`) y limitar el historial enviado a `/chat-analyst` a **20 mensajes / 8.000 caracteres** (`ChatProvider.maxApiMessages` / `MAX_CHAT_API_MESSAGES`).
- **Persistencia de Sesión y Borrador:** `ChatProvider` mantiene el historial en memoria durante la sesión y conserva el borrador sin enviar (`draftText` / `sessionStorage`).
- **Tratamiento Fiscal del IVA:** El IVA (16 %) y tributos fiscales son costos legales obligatorios. Prohibido sugerir recortar el IVA o tratarlo como producto o gasto hormiga; filtrar siempre con `DatabaseHelper.isTaxItem`.
- **Prohibición de "Ahorro por Brecha Cambiaria":** `total_usd_bcv` y `total_usdt_p2p` son solo dos lentes del mismo gasto. Prohibido afirmar por iniciativa propia que el usuario "ahorró pagando a BCV en lugar de USDT"; explicar la diferencia solo si lo pregunta.
- **Paridad de Categorías por Ítem:** `totales_categoria`, `totales_categoria_usd` y la comparativa mensual (App y Web) deben prorratear cada gasto según la categoría de sus `items`, nunca por la categoría de cabecera.
- **Voz en 2.ª Persona (Estricto):** Hablar siempre en segunda persona (*"tú"*, *"llevas"*, *"tus compras"*, *"tu presupuesto"*), nunca en primera persona como si fuera el usuario.

## 3. Consejos Dinámicos en Inicio (`AiInsightService`, `AiInsightCard` — `AI-13`)
- **Menú de Candidatos, Razonamiento Oculto y Bifurcación `v1`/`v2`:**
  - El código reúne señales verificadas en `menu_candidatos` (diferencias de precios 60d, gastos hormiga `< $10`, variaciones por categoría con conteo de compras, variación de tasa BCV local, comercios/productos top y descubrimiento).
  - El Worker (`workers/src/index.js`) bifurca `insight_inicio` por `Array.isArray(contextData.menu_candidatos) && contextData.menu_candidatos.length > 0`:
    - *Rama `v1` legacy (APK `1.6.0` sin menú):* `maxOutputTokens: 260`, JSON estricto `{"consejo"}`.
    - *Rama `v2` (con menú):* `maxOutputTokens: 450`, JSON estricto `{"razonamiento", "candidato_id", "consejo"}`.
  - El cliente (`parseStrictDashboardInsightDetailed`) valida estructuralmente que `candidato_id` pertenezca al menú enviado (o tenga prefijo `ve_`) y descarta texto plano degradado o prefijos basura (`Consejo corto:`).
- **Sensibilidad en `Salud` y Categorías Episódicas:**
  - `Salud` es no discrecional: **jamás** entra como `categoria_con_ahorro`, nunca se celebra su baja ni se sugiere recortar farmacia o consultas (solo tono neutro).
  - Categorías episódicas (`Educación`, `Hogar`, `Ropa`, `Otros`) exigen `>= 2` compras en ambos meses para calificar como ahorro real.
- **Variación de Tasa BCV Local:** Derivar `computeBcvRateShift` solo desde `gastos.tasa_cambio` en compras `VES`/`USD` (excluyendo `EUR`) con `>= 5` días de separación y variación `>= 4 %`.
- **Cierre Coherente y Deep-Dive (`Consultar ->`):**
  - Las preguntas de cierre en `insight_inicio` (máx. 10 palabras) deben ser ofertas de análisis respondibles con datos (*"¿Vemos..."*, *"¿Revisamos..."*), nunca preguntas sobre planes futuros personales.
  - `ChatProvider.startInsightDeepDive` (`_lastDeepDivedInsight`) evita duplicados, y `ChatScreen._runInsightDeepDive` refuerza 2.ª persona y envía `origen_consulta: "insight_deep_dive"`.
- **Caché `v4`, Cuota Diaria y Descubrimiento (`FeatureDiscoveryService`):**
  - Claves de contenido `v4` (`prefTextKey`, `prefSignatureKey`, `prefYearMonthKey`, `prefCachedDateKey`, `prefCandidateIdKey`, `prefRecentHistoryKey` FIFO de 3 entradas) separadas de los contadores de cuota diaria (`prefLastFetchDateKey` + `prefFetchCountKey`, tope **3 llamadas/día** con `>= 3` gastos).
  - *Excepción usuario nuevo (descubrimiento):* con `>= 2` gastos y descubrimiento elegible (`disc_escaner`, `disc_voz`, `disc_lista_compras`), permite **1 llamada/día** sin purgar por bajar de 3 gastos.
  - `FeatureDiscoveryService` ejecuta backfill inicial (escáner/lista/veteranos `>= 20` gastos), aplica enfriamiento de **7 días** y compone la firma (`buildContextSignature`) con la máscara de funciones usadas para invalidar en cuanto se usa la función.
  - En `DashboardScreen`: filtrar caché y señales por clave vigente en `build` (sin `setState` ni `SharedPreferences` en `build`), proteger concurrencia con `requestId`/época y debounce de 3 s. Renderizar negritas reales (`Text.rich`) y limpiar Markdown al copiar.

## 4. Selector Determinista, Historial y Contexto Venezolano (`AI-11`)
- **Etapa 0 (Inteligencia local):** Calcular señales una sola vez (`ChatContextBuilder`/`AiInsightService`; `ai-assistant.js` en Web) y seleccionarlas deterministamente (`ChatSignalSelector`). Cargar `resumen_mes_referenciado` y `resumen_rango_historico` bajo demanda, mantener `comparativa_mes_anterior` al inicio de mes, usar hora `UTC-4` y respetar `proyeccion_confiable` sin asumir quincenas fijas.
- **Etapa 1 (Contexto venezolano estructurado):** Mantener en `workers/src/venezuela_context.js` el catálogo corto (`id` `ve_*`, `hecho`, `orientacion`, `fuente`, `vigente_hasta`; sin bonos ni montos legales; Carnaval y Semana Santa por Pascua). Si el usuario ya tiene compras, conectar el hito estacional con un dato real del JSON. Inyectar en `insight_inicio` v2 y en `Consultar ->` (`origen_consulta: "insight_deep_dive"`).

## 5. Edición y Borrado Asistido desde el Chat (`AI-12`)
- **Nunca Silencioso:** `proponer_edicion_gasto` y `proponer_borrado_gasto` solo muestran tarjeta interactiva de confirmación (`Aplicar`/`Eliminar`, `Abrir gasto`, `Cancelar`). Prohibido mutar SQLite o Firestore al recibir el `functionCall`.
- **Pool Pre-Resuelto y Derivación Determinista:** Pre-resolver localmente hasta 10 `gastos_candidatos` (rechazar cualquier `gasto_id` ausente; ante 2–5 coincidencias usar `gasto_ids_candidatos` sin nueva llamada a Gemini). El cliente deriva a `ReviewExpenseScreen` / `#modal-expense` ante cambio de moneda/tasa, monto con IVA desglosado o `> 1` ítem, o categorías mixtas.
- **Tasas Históricas, Vigencia y Deshacer:** Conservar siempre `tasaCambio`/`tasaUsdt`/`tasaEur` originales al editar en tarjeta, validar `actualizadoEn` (*stale check*) antes de escribir y ofrecer **Deshacer** tras confirmar.
