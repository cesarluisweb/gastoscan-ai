# UX-24 · Captura Ultra-Rápida desde Fuera de la App (Paso 1)

- **Estado:** `Implementada 🔧` (CI en curso)
- **Alcance Paso 1:** Recepción nativa de comprobantes compartidos (`Share Intent` de 1 o varias imágenes) y accesos directos de ícono (`App Shortcuts`: *Escanear factura* y *Dictar gasto*, anclables al escritorio en 1 toque).
- **Dependencias añadidas:** 0 (implementado con `MethodChannel` nativo + inyección en `.github/workflows/build_apk.yml`).

## Arquitectura

1. **Capa nativa Android (inyectada en `.github/workflows/build_apk.yml`):**
   - `MainActivity.kt` expone el canal `com.cesarluis.rindemas/quick_capture`.
   - Captura `ACTION_QUICK_SCAN`, `ACTION_QUICK_VOICE`, `Intent.ACTION_SEND` (`image/*`) e `Intent.ACTION_SEND_MULTIPLE` (`image/*`) tanto en arranque en frío (`onCreate`) como en caliente (`onNewIntent`), ignorando relanzamientos desde recientes (`FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY`).
   - Para imágenes compartidas (`content://`), copia los archivos en hilo secundario a `cacheDir/shared_receipts/` (tope 10 imágenes, 25 MB/imagen, purga automática > 24 h) y pasa las rutas locales a Dart.
   - Inyecta `res/xml/shortcuts.xml`, `res/values/quick_capture_strings.xml`, íconos vectoriales (`ic_shortcut_scan.xml`, `ic_shortcut_voice.xml`) y los `<intent-filter>` + `<meta-data android:name="android.app.shortcuts">` en `AndroidManifest.xml`.
   - En la compilación de `Rinde Más Dev`, sustituye `android:targetPackage` de `shortcuts.xml` por `com.cesarluis.rindemas.dev`.

2. **Capa Dart:**
   - `lib/services/quick_capture_intent_service.dart`: puente singleton con cola FIFO (`pendingEventNotifier`, `initialize()`, `takeNextEvent()`) y parsing seguro en `QuickCaptureEvent.fromMap`.
   - `lib/ui/screens/main_screen.dart`: suscribe `_drainQuickCaptureEvents` en `initState` / `resumed` (respetando `_bloquearSiHayReemplazoPendiente` y pausando `_reviewPromptTimer`):
     - `scanCamera` → `escanearFacturaConCamara(context)`
     - `voiceDictation` → `abrirDictadoVoz(context)` (`VoiceExpenseSheet`)
     - `sharedImages` → `_encolarImagenesCompartidas` hacia `ScanQueueProvider` (`enqueue` / `enqueueMultiple`) con confirmación en `SnackBar`.

3. **Pruebas automatizadas:**
   - `test/services/quick_capture_intent_service_test.dart`
   - `test/screens/main_screen_quick_capture_test.dart`

## Guía de pruebas en dispositivo (`Rinde Más Dev`)

1. **Compartir captura de Pago Móvil (app cerrada):**
   - Abre la Galería o WhatsApp, selecciona una captura de Pago Móvil y toca **Compartir → Rinde Más Dev**.
   - **Esperado:** la app se abre, muestra el aviso amarillo *"Comprobante agregado a la cola de escaneo."* y el banner global procesa el comprobante automáticamente.
2. **Compartir varias imágenes (app abierta en segundo plano):**
   - Selecciona 2 fotos de facturas en Galería y toca **Compartir → Rinde Más Dev**.
   - **Esperado:** encola ambas imágenes y muestra *"2 comprobantes agregados a la cola de escaneo."*. Si repites la misma foto en cola, muestra *"Este comprobante ya estaba en la cola de escaneo."*.
3. **Accesos directos del ícono (`App Shortcuts`):**
   - Mantén presionado el ícono de **Rinde Más Dev** en la pantalla de inicio de Android.
   - **Esperado:** aparecen **Escanear factura** y **Dictar gasto** con ícono amarillo/negro.
   - Toca **Dictar gasto** → abre directo la hoja `Dictar gasto` sin pasar por menús.
   - Toca **Escanear factura** → abre directo el escáner/cámara.
   - Opcional: arrastra **Dictar gasto** o **Escanear factura** al escritorio para dejar un botón de 1 toque.
