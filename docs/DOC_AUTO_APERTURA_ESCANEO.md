# Auto-Apertura Inteligente de Escaneo, Notificación en Segundo Plano y `ScanReviewGate`

- **Estado:** `Pendiente de validación 🧪`
- **Compilación verificada en CI:** `build 855` (GitHub Actions run `52758609172`, SHA `79cc0a2` sobre `b1204bd` / `2ef1ecd` / `09a0bfb`, 1.125/1.125 tests en verde, artefactos `rindemas-dev-apk` y `app-release-aab`).
- **Dependencias añadidas:** 0

## Resumen de Cambios

1. **Aparición instantánea del banner (`0 ms`):**
   - `ScanQueueProvider.enqueue` y `enqueueMultiple` (`lib/providers/scan_queue_provider.dart`) persisten en SQLite con hash SHA-256 de inmediato y delegan el OCR local de ML Kit a `processPendingItems()`, eliminando la pausa muda al volver de cámara, galería o **Compartir (`UX-24`)**.
2. **Auto-apertura contextual (`<= 12 s`) sin bloqueo:**
   - Al encolar en primer plano y con red, `ScanQueueProvider` arma una sesión temporal de auto-apertura (`autoOpenWindow = 12 s`, `calmCopyDelay = 5 s`).
   - Si el primer comprobante del escaneo pasa a `ready` dentro de los `12 s`, `MainScreen` (`lib/ui/screens/main_screen.dart`) vibra suavemente (`HapticFeedback.lightImpact`) y abre directo `ReviewExpenseScreen`.
   - En lotes de varias fotos, abre la 1.ª apenas termina mientras las siguientes continúan en segundo plano para el flujo **Guardar y siguiente**.
   - **Cancelación silenciosa:** hacer scroll táctil (`ScrollStartNotification` con `dragDetails != null`), cambiar de pestaña, abrir `Chat IA`, búsqueda, menú `+`, cualquier otra ruta/teclado o pasar la app a segundo plano cancela la auto-apertura sin detener el análisis.
3. **Banner superior actualizado (`GlobalScanQueueBanner`):**
   - En carga (`lib/ui/widgets/global_scan_queue_banner.dart`): `0–5 s` *"Abriremos la revisión al terminar"*, `> 5 s` *"Tardando un poco más · puedes seguir usando la app"*, cancelada *"En segundo plano · quedará lista arriba"*. A la derecha, `✕` discreto (`Key('global_scan_processing_cancel_button')`) que mantiene el diálogo de confirmación `¿Detener escaneo?`.
   - En listo (`Key('global_scan_ready_banner')`): borde `AppColors.primaryDark` (`#FACC15`, `1.5 px`), pulso sutil único + háptica ligera cuando no se auto-abrió, y vista previa de comercio + monto (respetando Modo Privacidad `UX-22`).
4. **Notificación local inmediata en segundo plano / pantalla apagada:**
   - `NotificationService.showScanReadyNowNotification` (`lib/services/notification_service.dart`) usa el canal `pending_reviews` con ID dedicado (`AppConstants.scanReadyNowNotificationId = 1006`, evitando colisión con `cancelPendingReviewReminder`) y `payload: 'pending_reviews'`, respetando la preferencia de recordatorios.
5. **Gancho futuro de monetización (`ScanReviewGate`):**
   - `lib/services/scan_review_gate.dart` introduce `ScanReviewGate` (`NoOpScanReviewGate` por defecto, 0 dependencias) y `openScanQueueItemForReview(...)`, invocado en los 3 orígenes (`autoOpen`, `bannerTap`, `notificationTap`) más `onScanEnqueued` al capturar.

## Pruebas Automatizadas

- `test/providers/scan_queue_auto_open_test.dart`
- `test/screens/main_screen_auto_open_test.dart`
- `test/widgets/global_scan_queue_banner_test.dart`

## Guía de Pruebas en Dispositivo (`Rinde Más Dev` · `build 855` · `79cc0a2`)

1. **Escaneo rápido con auto-apertura (`<= 12 s`):**
   - En `Inicio` (`lib/ui/screens/main_screen.dart:815` / `:925`), toca **`+` → `Tomar foto de factura`** (o **Compartir → Rinde Más Dev** desde Galería/WhatsApp).
   - **Esperado:** el banner *"Analizando foto con IA... · Abriremos la revisión al terminar"* aparece al instante al volver. Sin tocar ni hacer scroll, al terminar (`lib/ui/screens/main_screen.dart:137`) vibra suave y abre directo `ReviewExpenseScreen`.
2. **Cancelación por scroll o cambio de pestaña:**
   - Escanea una factura y, apenas aparezca el banner, haz scroll en `Inicio` (`lib/ui/screens/main_screen.dart:1185`) o cambia a `Gastos`.
   - **Esperado:** el subtítulo pasa a *"En segundo plano · quedará lista arriba"* y al terminar **no** salta la pantalla; el banner (`lib/ui/widgets/global_scan_queue_banner.dart:151`) cambia a *"Factura lista para revisar"* con borde `#FACC15`, comercio y monto.
3. **Segundo plano / pantalla apagada:**
   - Escanea una factura y cambia de inmediato a otra app o apaga la pantalla.
   - **Esperado:** al terminar el análisis llega la notificación local *"Factura lista para revisar"* (`AppConstants.scanReadyNowNotificationId = 1006`) con comercio y monto; tocarla abre directo `ReviewExpenseScreen`.
4. **Botón `✕` del banner de carga:**
   - Durante el análisis, toca la **`✕`** a la derecha del banner (`lib/ui/widgets/global_scan_queue_banner.dart:366`).
   - **Esperado:** abre el diálogo `¿Detener escaneo?` sin descartar por error en 1 toque.
