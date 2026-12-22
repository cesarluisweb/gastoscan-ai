# Calificación In-App en Google Play (`ReviewPromptService`)

## Resumen
Implementa la invitación discreta a calificar **Rinde Más** en Google Play usando la API oficial **Google Play In-App Review** (`in_app_review: ^2.0.12`), más un acceso directo en **Más → Soporte y comunidad**.

Cumple con las políticas de Google Play (*Valoraciones de los usuarios, reseñas y descargas*):
- Sin notificaciones push ni locales para pedir calificación.
- Sin filtro previo (*review gating*) ni incentivos.
- Sin invocar `requestReview()` desde un botón manual; el botón en **Más** abre la ficha oficial de Play Store vía `UpdateService.openDownloadUrl()` (compatible con builds `.dev`).

## Archivos modificados
- [pubspec.yaml](file:///c:/Development/Control%20de%20gastos%20VE/pubspec.yaml) y [pubspec.lock](file:///c:/Development/Control%20de%20gastos%20VE/pubspec.lock): añade `in_app_review: ^2.0.12`.
- [review_prompt_service.dart](file:///c:/Development/Control%20de%20gastos%20VE/lib/services/review_prompt_service.dart): lógica de elegibilidad, enfriamiento y fallo silencioso.
- [main_screen.dart](file:///c:/Development/Control%20de%20gastos%20VE/lib/ui/screens/main_screen.dart): dispara el chequeo solo en `Inicio` tranquilo (espera de 2 s, sin modales, teclado, chat, cola de escaneo ni actualización pendiente).
- [review_expense_screen.dart](file:///c:/Development/Control%20de%20gastos%20VE/lib/ui/screens/review_expense_screen.dart): cuenta únicamente gastos nuevos creados por el usuario (`existingGasto == null && templateGasto == null`).
- [ai_report_service.dart](file:///c:/Development/Control%20de%20gastos%20VE/lib/services/ai_report_service.dart): guarda timestamp local tras enviar un reporte de IA (`AI-10`) para posponer el prompt 14 días.
- [more_screen.dart](file:///c:/Development/Control%20de%20gastos%20VE/lib/ui/screens/more_screen.dart): agrega la fila `Calificar en Google Play` (`Key('more_menu_rate_play')`) en **Soporte y comunidad**.
- [review_prompt_service_test.dart](file:///c:/Development/Control%20de%20gastos%20VE/test/services/review_prompt_service_test.dart) y [more_screen_test.dart](file:///c:/Development/Control%20de%20gastos%20VE/test/screens/more_screen_test.dart): cobertura unitaria y de widget.

## Reglas de disparo automático
| Criterio | Valor |
|---|---|
| Antigüedad mínima | ≥ 10 días desde primer uso (`review_first_seen_ms`) |
| Gastos nuevos creados | ≥ 8 (`review_new_expenses_count`; excluye ediciones, duplicados y sync) |
| Días distintos de uso | ≥ 3 (`review_active_days`) |
| Origen de instalación | Solo Google Play (`PackageInfo.installerStore == 'com.android.vending'`) |
| Enfriamiento entre intentos | 90 días (`review_last_prompt_ms`) |
| Tope de intentos | 2 máximo (`review_prompt_attempts`); fallos técnicos no consumen intento |
| Enfriamiento tras reporte IA | 14 días (`review_last_ai_report_ms`) |
| Momento en UI | Pestaña `Inicio` sin rutas encima, sin teclado, sin cola de escaneo activa y sin actualización pendiente (2 s) |

## Guía de pruebas manuales (dispositivo físico)
- **Commit / Build CI:** `699cc16` · APK build `764` · run `50405784299` (`success`).

1. **Acceso manual en `Más`:**
   - Abre la pestaña **Más** → toca **Soporte y comunidad** ([more_screen.dart:1123](file:///c:/Development/Control%20de%20gastos%20VE/lib/ui/screens/more_screen.dart#L1123)).
   - Verifica la fila **Calificar en Google Play** ([more_screen.dart:1399](file:///c:/Development/Control%20de%20gastos%20VE/lib/ui/screens/more_screen.dart#L1399)) debajo de **Escribir a soporte** y separada de **Apoyar el proyecto ☕**.
   - Tócala y confirma que abre la ficha oficial de **Rinde Más** en Google Play Store.
2. **Diálogo nativo In-App Review:**
   - En APKs instalados directamente desde GitHub Actions (*sideload*), `installerStore` no es `com.android.vending` y el prompt automático se omite en silencio.
   - Para ver la tarjeta nativa de Google Play, instala la build desde **Prueba Interna** o **Producción** en Google Play Console (en *Internal App Sharing* el diálogo se muestra con el botón *Enviar* deshabilitado).
