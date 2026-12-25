# DOC: Asistente Inteligente en Inicio (`AI-13` Fases 1–3 + `AI-11 Etapa 1`)

## 1. Resumen del Cambio
Evolución de `insight_inicio` desde una plantilla rígida con etiqueta única (`categoria_con_ahorro`) hacia un **menú de candidatos verificados** con razonamiento interno oculto (`razonamiento` + `candidato_id` + `consejo`), validación estructural en la app y sensibilidad estricta en la categoría `Salud`.

### Qué resuelve
1. **Sensibilidad en `Salud`:** `Salud` nunca entra como `categoria_con_ahorro` ni como candidato de baja en `menu_candidatos`. Si sube fuerte, el tono es estrictamente neutro y descriptivo.
2. **Categorías episódicas vs. recurrentes:** `Educación`, `Hogar`, `Ropa` y `Otros` solo califican como ahorro real si registran al menos 2 compras en ambos meses.
3. **Compatibilidad con APK `1.6.0` en Google Play:** el Worker `rindemas-gateway` bifurca por presencia de `contextData.menu_candidatos` (`v1` legacy con 260 tokens y `{"consejo"}` vs. `v2` con 450 tokens y `{"razonamiento", "candidato_id", "consejo"}`).
4. **Validación estructural:** el cliente valida que `candidato_id` exista en el menú enviado en ese turno (o tenga prefijo `ve_` para Fase 3); cualquier ID inventado o frase que celebre recortes en `Salud` se descarta y cae al respaldo local.
5. **Variación de tasa BCV local y honesta:** calculada solo desde `gastos.tasa_cambio` en compras `VES`/`USD` (excluyendo `EUR`) con al menos 5 días de separación y variación `>= 4 %`.
6. **Caché `v4` y memoria corta:** purga claves de contenido `v3` preservando la cuota diaria (`3/día`) y recuerda los últimos 3 consejos (`ultimos_consejos`) para variar ángulos al regenerar.

## 2. Archivos Modificados
- `workers/src/index.js`: `hasInsightCandidateMenu`, `buildInsightGenerationConfig`, bifurcación `v1`/`v2` en `buildChatSystemPrompt` y regla de sensibilidad de `Salud` en chat normal.
- `workers/test/chat_prompt.test.js`: pruebas de bifurcación `v2` (450 tokens, orden de schema) y compatibilidad `v1` (260 tokens).
- `lib/services/ai_insight_service.dart`: `ParsedDashboardInsight`, `sensitiveCategories`/`episodicCategories`, conteo de compras por categoría, `computeBcvRateShift`, `buildCandidateMenu`, `ritmo_mes`, `parseStrictDashboardInsightDetailed`, caché `v4` e historial FIFO de 3 consejos.
- `test/services/ai_insight_service_test.dart`: grupo `AiInsightService AI-13 Fase 1`.
- `ROADMAP.md`: registro de `AI-13`.

## 3. Guía de Pruebas en Dispositivo (Tras CI en Verde)
> **Build / SHA (completo Fases 1 + 2 + 3 + fix voz 2.ª persona):** APK **build `807`** · CI run `51646322625` (`success`) · SHA `f5a9269` (sobre `224901c` / build `806` y `ac19af2` / build `805`) · Worker `4e9901f3-9e18-4abf-bf90-123a2a05d29d` (50/50 tests OK).

1. **Verificación de `Salud` no celebrada (`Inicio` → [dashboard_screen.dart](file:///c:/Development/Control%20de%20gastos%20VE/lib/ui/screens/dashboard_screen.dart#L1035)):**
   - Con un gasto alto en `Salud` el mes pasado y gasto bajo o nulo en `Salud` este mes, abrir la pestaña **Inicio**.
   - Confirmar que la tarjeta de consejo IA (`AiInsightCard`) **no** felicita por reducir `Salud` ni sugiere controlar gastos de farmacia.
2. **Tono, coherencia y contexto venezolano (`AiInsightCard` → `Consultar →`):**
   - Con al menos 3 gastos en el mes actual (ej. en diciembre), observar el texto generado en `AiInsightCard`.
   - Confirmar tono natural venezolano (sin frases tipo *"impacta positivamente en tu flujo mensual"*), sin `**` visibles y con pregunta final coherente con el mismo tema del consejo.
   - Tocar `Consultar →` y verificar que `ChatScreen` ([chat_screen.dart](file:///c:/Development/Control%20de%20gastos%20VE/lib/ui/screens/chat_screen.dart#L246)) profundiza directamente sobre ese hallazgo (incluyendo el hito estacional venezolano si aplicó).
3. **Descubrimiento inteligente y botón de acción directa (`AiInsightCard` → [ai_insight_card.dart](file:///c:/Development/Control%20de%20gastos%20VE/lib/ui/widgets/ai_insight_card.dart#L261)):**
   - En un usuario nuevo (2+ gastos sin haber usado escáner, voz o lista), confirmar que cuando Gemini elige un candidato `disc_*` aparece el botón limpio debajo del texto (`Probar escáner`, `Dictar un gasto` o `Abrir lista de compras`) sin ocultar `Consultar →`.
   - Al tocarlo, confirmar que abre la pantalla correspondiente (`ScanScreen`, `VoiceExpenseSheet` o `ShoppingListScreen` con botón atrás) y que al volver a **Inicio** ya no sugiere esa función.
4. **Invalidación y variedad al editar/agregar un gasto:**
   - Registrar un gasto nuevo en el mes actual y volver a **Inicio**.
   - Tras 3 segundos, confirmar que la tarjeta regenera un consejo actualizado sin repetir el consejo anterior si hay otro candidato relevante.
