---
trigger: model_decision
description: "Consultar al modificar extracción OCR de facturas con Gemini, cola de escaneo, reconocimiento por voz, dictado_gasto o limpieza de archivos temporales."
---

# Inteligencia Artificial: OCR de Facturas, Cola y Dictado por Voz

## 1. Extracción de Facturas con IA (Gemini OCR)
- **Manejo de Decimales:** En `buildReceiptSystemPrompt` (`workers/src/index.js`), nunca instruir "no usar comas" (la IA las elimina e infla montos). Exigir siempre el punto (`.`) como separador decimal e ilustrar la conversión (`12,50` → `12.50`, nunca `1250`).
- **Ancla de Verdad en Total Impreso:** Extraer `total_original` leyendo el TOTAL impreso al pie de la factura (no sumando ítems a ciegas). Si un ítem perdió el separador decimal (`1156` por `11.56`), `GeminiExtractionResult.fromJson` aplica *Residual Match* y *Consenso de Decimales con Detección de Outliers*.
- **Moneda Unificada en Facturas Mixtas:** Si los ítems están en Bolívares (`VES`) con total de referencia en USD ("Ref"), extraer todos los montos en `VES` para evitar descuadres.
- **Convención Estricta de Fechas (`DD/MM/YYYY`):** En facturas venezolanas y latinoamericanas, toda fecha numérica es Día/Mes/Año (`03/11/2026` → `2026-11-03`, nunca `2026-03-11`). Aplicar defensa en 2 capas: `buildReceiptSystemPrompt` en el Worker y `GeminiExtractionResult.parseExtractionDate` en cliente.
- **Defensa contra Prompt Injection en OCR:** En modo texto (`handleAnalyzeReceipt`), envolver siempre el texto extraído en `<documento_no_confiable>` (sanitizado con `escapeUntrustedOcrText`) e instruir al modelo a ignorar cualquier directiva contenida dentro del documento.
- **Limpieza de Prefijos POS de Unidad de Medida (3 Capas):** Evitar que prefijos POS (`UM:`, `IUM:`, `KG`, `UND`, `UNID`, `UNI`, `PZA`, `GR`, `LT`, `ML`) contaminen `descripcion` o `descripcion_norm`:
  1. *Prompt (`buildReceiptSystemPrompt`):* omitir prefijos iniciales conservando presentaciones al final (`150ml`, `15kg`, `1/2`).
  2. *Sanitización (`stripLeadingPosUnitPrefix` en Worker y `ItemGastoModel.stripLeadingPosUnitPrefix`):* limpiar prefijos respetando `(E)/(G)/(R)` y evitando falsos positivos (`Umbrella`, `Uni-ball`).
  3. *Normalizador local (`DatabaseHelper.normalizeProductText`):* aplicar `stripLeadingPosUnitPrefix` para cruzar historial.
- **Pipeline Híbrido de Percepción:**
  1. *Fase 1 (OCR Local):* Google ML Kit sin red ni coste de API.
  2. *Fase 2 (Solo Texto):* si el score semántico es `>= 6`, enviar solo texto (`analyzeReceiptText`), ahorrando 70–80 % de tokens.
  3. *Fase 3 (Fallback a Visión):* si el texto es insuficiente, enviar imagen comprimida (`1200×1600 px`, JPEG 82 %).

## 2. Flujo de Cola y Gestión de Archivos
- **Revisión Continua en Lote ("Guardar y siguiente"):** Avanzar entre facturas listas con `Navigator.pushReplacement`, posponiendo modales de vinculación hasta completar el lote o salir.
- **Borrado Seguro de Imágenes Temporales:** Antes de borrar un archivo temporal de la cola (`ImageService.deleteTempFile` o `ScanQueueProvider.removeItem`), verificar con `DatabaseHelper.isImagePathUsedByOtherQueueItems` que ningún otro registro en `scan_queue` comparta esa ruta. Los gastos ya guardados en SQLite usan su propia copia permanente (`ImageService.saveImagePermanently`).

## 3. Entrada por Voz y Dictado de Gastos (`modo: "dictado_gasto"`)
- **Acumulación por Segmentos y Ciclo de Micrófono:** `SpeechToText.listen` reinicia `recognizedWords` tras cada pausa. Acumular segmentos confirmados (`_committedText`/`_currentSegmentText` en `VoiceExpenseSheet`, `_committedSpeechText`/`_currentSpeechSegment` en `ChatScreen`) usando `joinSpeechParts` y `shouldCommitPreviousSpeechSegment`. Nunca sobrescribir el controlador directo con `val.recognizedWords`.
- **Tolerancia y Detención Silenciosa:** Configurar `pauseFor: Duration(seconds: 10)` y `listenFor: Duration(seconds: 60)`. Detener el micrófono silenciosamente al tocar un campo, hacer scroll, navegar o pasar a segundo plano (`didChangeAppLifecycleState`), conservando el texto reconocido.
- **Prevención de Condición de Carrera al Enviar:** Invocar `await _speech.cancel()` (no `stop()`), marcar `_isListening = false` sincrónicamente, filtrar `onResult` con `if (mounted && _isListening)` y limpiar la caja post-frame.
- **Anclaje Temporal Determinista (`UTC-4`):** Todo llamado a `modo: "dictado_gasto"` envía `fecha_hoy` calculada con `ChatContextBuilder.resolveVenezuelaDate()` (`UTC-4`). En cliente, `GeminiService.resolveSpokenExpenseDate` fuerza hoy si no hubo referencia temporal relativa ("ayer", "antier", fecha explícita).
- **Alineación de Mes al Crear Gasto:** `GastoProvider.agregarGasto` alinea `_selectedYear` y `_selectedMonth` a la fecha del gasto antes de `cargarDatos()`, para que el gasto recién creado no quede invisible. Al editar (`actualizarGasto`), se mantiene el mes actualmente visible para no sacar al usuario de la vista donde está trabajando.
- **Dictado Multigasto:** Un solo comercio navega directo a `ReviewExpenseScreen` (`queueItemId: null`). Dos o más comercios encolan registros en `ScanQueueProvider` (`ready`, `image_path: ''`) y abren el primero con `queueItemId`.
- **Respeto de Divisa y Matriz Canónica de `metodo_liquidacion`:** Respetar estrictamente la moneda dictada (`VES`, `USD`, `EUR`, `USDT`). Si el usuario menciona **Binance Pay**, fijar moneda **`USDT`** (`metodo_liquidacion = null`). Para `USD` y `EUR` (en dictado y chat App/Web):
  - `"DIVISA"`: solo si el usuario menciona explícitamente efectivo, billete, cash, Zelle, Wally, Zinli, PayPal o divisa (si el LLM devuelve `"DIVISA"` sin ninguno de estos indicadores en el texto, el cliente lo corrige a `"BS_BCV"`).
  - `"BS_USDT"`: paralelo, USDT, P2P o Binance (sin "Pay"). **Excepción estricta:** `EUR` nunca liquida como `BS_USDT`; normalizar siempre `EUR + BS_USDT` a `"BS_BCV"`.
  - `"BS_BCV"` (default si no se especificó método): pago móvil, punto, débito, biopago, bolívares a BCV o monto en USD/EUR sin especificar efectivo/divisa.
- **Normalización de Ítems, Pesos y Subtotales:**
  - `descripcion` contiene solo el nombre limpio del producto (sin verbos carrier, cantidades ni comercio).
  - Normalizar gramos y fracciones coloquiales a decimales (`500g` → `0.5`, `un cuarto` → `0.25`) y expresiones como "11 con 56" → `11.56`.
  - Si se dicta el total por una cantidad/fracción (*"3 harinas en 4 $"*, *"medio kilo en 4 $"*), calcular `precio_unitario = monto / cantidad`.
- **Tolerancia a Compras sin Precio (Solo `dictado_gasto`):** A diferencia del Chat (donde el Caso 2 pregunta el monto antes de registrar), en `modo: "dictado_gasto"` si el usuario dicta una compra sin monto, `registrar_gasto` fija `precio_unitario: 0.0` y `monto_original: 0.0` y abre `ReviewExpenseScreen` lista para completar el total.
- **Comportamiento Offline en Dictado y Diferenciación de Errores:** Sin conexión (`ConnectivityService.isConnected() == false`, `error_network` o `VoiceOfflineException`), ocultar micrófono y texto libre en `VoiceExpenseSheet`, mostrar *"Dictar gasto necesita internet"* y ofrecer **Escribir gasto**. Lanzar `VoiceOfflineException` solo ante fallos de red (`SocketException`, `TimeoutException`, `http.ClientException`, HTTP `504`); errores de negocio (`401`, `429`, BYOK, `502`/`503`) se propagan como `VoiceServiceException`.
- **Compras Multi-Ítem con Solo Total General y `"Otros artículos"`:** Exigir `precio_unitario` en `required` y fijar `0` por artículo cuando solo se indicó el total general (nunca repartir el total). Agregar `"Otros artículos"` (`AppConstants.otrosArticulosMarker`, `cantidad: 1.0`, `precio_unitario: 0`) solo si el usuario mencionó explícitamente artículos adicionales no detallados (*"y otras cosas"*), y excluir ítems en `0` de `top_productos_mes` y `AiInsightService`.
- **Indicador de Escucha en Dispositivo Real:** Prohibido animar barras de onda con `onSoundLevelChange` (se congelan en varios dispositivos Android) o añadir tarjetas grises redundantes de estado. Usar el puntito rojo pulsante (`8×8 dp`, `AppColors.error`, `ScaleTransition` `0.78 ↔ 1.18`, `850 ms`), borde `#FACC15` en el campo mientras escucha y la pista `texto editable` visible en todos los estados no bloqueantes (`Preparando micrófono...`, `Escuchando...`, `En pausa`, `Micrófono inactivo`).
