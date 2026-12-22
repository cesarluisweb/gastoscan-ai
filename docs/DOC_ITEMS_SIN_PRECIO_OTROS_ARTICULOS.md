# Artículos sin Precio Individual y Marcador "Otros artículos"

- **Estado:** `Completada ✅` *(Validada por César el 22/12/2026)*
- **Commit (SHA):** `03726c6`
- **APK Android (CI):** build `758` (`run 48621869796`) — `success`
- **Panel Web (CI):** build `41` (`run 48621869499`) — `success`
- **Reglas Firestore (CI):** build `15` (`run 48621869781`) — `success`
- **Cloudflare Worker:** `rindemas-gateway` versión `7e116ff3-2be0-4a9a-93eb-a94e570dfe44`

## Resumen de Cambios

1. **Tarjeta de gasto sin ruido visual (`lib/ui/widgets/expense_card.dart` y `landing/src/pages/panel.astro`):**
   - Cuando la compra tiene total real (`> 0`) pero ningún artículo tiene precio individual: muestra una sola nota discreta superior (`Solo se registró el total general`), oculta `$ 0,00` por fila y oculta el subtexto `c/u`.
   - Cuando la compra es mixta (algunos artículos con precio y otros sin precio): muestra la nota `Algunos artículos sin precio individual`, mantiene el precio y `c/u` en los artículos con monto y muestra `Sin precio` en gris en los artículos sin monto.
   - El marcador `Otros artículos` (`AppConstants.otrosArticulosMarker`) se renderiza sin prefijo `1x`, en cursiva gris, con ícono neutro (`Icons.more_horiz_rounded`) y ajusta el contador de cabecera a `N artículos + otros`.
2. **Edición sin confusión (`lib/ui/screens/review_expense_screen.dart`):**
   - Muestra una pista informativa discreta arriba de la lista de artículos confirmando que el total general se conserva exacto aunque los precios individuales queden vacíos.
3. **Protección del total y extracción IA (`workers/src/index.js`, `lib/ui/screens/chat_screen.dart`, `landing/src/lib/ai-assistant.js`):**
   - `registrar_gasto` exige `precio_unitario` en `required`, prohíbe repartir el total general entre artículos y agrega `Otros artículos` (`precio_unitario: 0`) únicamente cuando el usuario mencione artículos adicionales no detallados (`"y otras cosas"`, `"y varias cosas más"`, `"entre otras cosas"`).
   - `chat_screen.dart` y `ai-assistant.js` evitan asignar el total completo a cada artículo si llegan varios ítems sin `precio_unitario`, y heredan la categoría principal de la compra para `Otros artículos`.
4. **Análisis e Insights limpios (`lib/services/chat_context_builder.dart`, `lib/services/ai_insight_service.dart`, `landing/src/lib/ai-assistant.js`):**
   - Excluyen artículos en `0` y el marcador `Otros artículos` de `top_productos_mes` y de señales de precios.

## Guía de Pruebas en Dispositivo (APK build `758`)

1. **Compra existente sin precios individuales (`Inicio` → expandir compra `La Colonial`):**
   - Ruta: `Inicio` → tocar tarjeta en `Gastos recientes` (`lib/ui/widgets/expense_card.dart:473-678`).
   - Esperado: aparece la nota `Solo se registró el total general`; no aparece `$ 0,00` ni `3x a $ 0,00 (Bs. 0,00) c/u`; el total de cabecera (`$ 22,40` / `Bs. 20.996,64`) sigue intacto.
2. **Dictado de voz con "y otras cosas" y solo total general (`+` → `Dictar gasto`):**
   - Dictar: *"Compré tomate, 3 naranjas y otras cosas en La Colonial por 18 dólares"*.
   - Al abrir `ReviewExpenseScreen` (`lib/ui/screens/review_expense_screen.dart:3759-3800`): verificar la pista gris informativa arriba de los artículos y guardar.
   - Al volver a `Inicio` y expandir la tarjeta (`lib/ui/widgets/expense_card.dart:244-272`): verificar cabecera `2 artículos + otros`, fila `Otros artículos` sin `1x` y con ícono `•••`, sin `$ 0,00`.
3. **Compra mixta (editar una compra y poner precio a 1 artículo dejando otros en 0):**
   - Ruta: menú `⋮` → `Editar` → asignar precio a 1 artículo → `Guardar cambios`.
   - Esperado: la tarjeta muestra la nota `Algunos artículos sin precio individual`, el artículo con monto muestra su precio real y los demás muestran `Sin precio` en gris.
4. **Paridad en Panel Web (`https://rindemas.cesarluis.com/panel`):**
   - Abrir la misma compra sincronizada y expandir el desglose: debe coincidir la nota superior, el contador `+ otros` y la ausencia de `$ 0,00` / `c/u`.
