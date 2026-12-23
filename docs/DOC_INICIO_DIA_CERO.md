# Inicio en Día 0 (Primera Experiencia sin Gastos Registrados)

> **Estado:** `Completada ✅` (validada en dispositivo por César el 23/12/2026; CI en verde: APK build `801`, run `51237630402`, SHA `a204baa`; Web build `61`, run `51233794996`, SHA `9efe39b`).  
> **Alcance:** Exclusivo de la app móvil Flutter. Solo aplica cuando el usuario **no tiene ningún gasto registrado** (`isDayZero == true`: mes actual vacío, sin historial previo `ultimoMesConGastos == null`, sin fotos en cola ni borradores listos).

## 1. Problema Resuelto
Cuando un usuario recién instalaba **Rinde Más**, la pantalla de Inicio mostraba la vista de usuario recurrente:
- 4 llamadas a la acción compitiendo por protagonismo (`+ Definir presupuesto del mes`, `Hoy no gasté nada`, `Consultar` y `+`).
- La tarjeta de `Tu racha` ocupando el centro con 6 días pasados en gris y un botón grande de `Hoy no gasté nada`.
- Un texto genérico en `Asistente IA` y el mensaje vacío de `Gastos recientes` cortado fuera de pantalla.

## 2. Cambios Implementados

| Archivo | Cambio | Evidencia `archivo:línea` |
|---|---|---|
| `lib/ui/widgets/summary_card.dart` | En Día 0 (`isFirstTimeEmpty: true`), muestra la píldora `Tasa BCV hoy: Bs. X` junto a `≈ Bs. 0,00` (`Key('summary_card_bcv_rate_pill')`) y convierte `+ Definir presupuesto del mes` en botón secundario (borde gris sobre `AppColors.background`) para ceder protagonismo al `+`. | `lib/ui/widgets/summary_card.dart:203-310` |
| `lib/services/ai_insight_service.dart` | En `resolveInsight(..., isFirstTimeEmpty: true)`, devuelve un mensaje cálido de bienvenida en 3 pasos (foto/voz/texto, cambio BCV + categorías, presupuesto opcional). | `lib/services/ai_insight_service.dart:720-730` |
| `lib/ui/widgets/ai_insight_card.dart` | Propaga `isFirstTimeEmpty` a `AiInsightService.resolveInsight` manteniendo intactos el botón de copiar (`ai_insight_card_copy_btn`) y `Consultar →` (`ai_insight_card_consultar_btn`). | `lib/ui/widgets/ai_insight_card.dart:51-75` |
| `lib/ui/screens/dashboard_screen.dart` | Calcula `isDayZero`. Oculta `HabitStreakCard` cuando `isDayZero && rachaActual == 0`. En `Gastos recientes`, muestra la tarjeta `dashboard_day_zero_empty_card` con 3 accesos rápidos (`Con foto`, `Por voz`, `Escribir`) conectados a los flujos reales de `MainScreen`. | `lib/ui/screens/dashboard_screen.dart:367-373`, `881-891`, `1215-1335` |
| `lib/ui/screens/main_screen.dart` | Extrae helpers reutilizables (`escanearFacturaConCamara`, `abrirDictadoVoz`, `abrirFormularioManual`), mantiene el botón `+` con su amarillo habitual (`AppColors.primary`) y muestra la etiqueta flotante `Toca + para tu primer gasto` (`Key('main_fab_day_zero_hint')`) encima del `+`, ocultándola al primer toque o al registrar el 1.er gasto. | `lib/ui/screens/main_screen.dart:548-634`, `832-1005` |
| `test/widgets/dashboard_day_zero_ux_test.dart` | 6 pruebas unitarias y de widgets cubriendo `SummaryCard` en `360 dp`, `AiInsightService`, `AiInsightCard` (con copiar + `Consultar`), `DashboardScreen` (Día 0 vs. historial previo) y `MainScreen` (etiqueta flotante sobre `+`). | `test/widgets/dashboard_day_zero_ux_test.dart:1-380` |

## 3. Guía de Pruebas en Dispositivo Físico

> **Compilación de referencia:** SHA `a204baa` · Build `801` · Run `51237630402` (`conclusion: success`).

### Caso 1: Instalación limpia (0 gastos registrados)
1. Abrir **Rinde Más** en una cuenta o instalación nueva sin gastos registrados.
2. **Ruta:** pestaña **Inicio** (`MainScreen` → `DashboardScreen`, índice `0`).
3. Verificar en la tarjeta superior (`SummaryCard`, `lib/ui/widgets/summary_card.dart:203-310`):
   - Muestra `$ 0,00`, `≈ Bs. 0,00` y a la derecha `Tasa BCV hoy: Bs. XX,XX` sin desbordes.
   - `+ Definir presupuesto del mes` tiene fondo gris claro y borde sutil (botón secundario).
4. Verificar que **no** aparece la tarjeta `Tu racha` (`lib/ui/screens/dashboard_screen.dart:881-891`).
5. Verificar en `Asistente IA` (`lib/ui/widgets/ai_insight_card.dart:198-286`):
   - Muestra el mensaje de bienvenida de 3 pasos (*foto, voz o texto*, *tasa BCV*, *presupuesto*).
   - Conserva el botón de copiar (`ai_insight_card_copy_btn`) y el botón amarillo `Consultar →` (`ai_insight_card_consultar_btn`).
6. Verificar en `Gastos recientes` (`lib/ui/screens/dashboard_screen.dart:1215-1335`):
   - Entra completo en pantalla sin necesidad de scroll.
   - Muestra los 3 botones `Con foto`, `Por voz` y `Escribir`.
   - Tocar `Escribir` abre `ReviewExpenseScreen`; tocar `Por voz` abre `VoiceExpenseSheet`; tocar `Con foto` abre el escáner de cámara.
7. Verificar sobre el botón central `+` (`lib/ui/screens/main_screen.dart:832-1005`):
   - El botón `+` conserva el mismo amarillo habitual (`AppColors.primary`) y encima se ve la etiqueta oscura `Toca + para tu primer gasto`.
   - Al tocar `+`, la etiqueta desaparece de inmediato y se abre el menú `¿Cómo quieres registrar el gasto?`.

### Caso 2: Transición automática tras el 1.er gasto
1. Registrar un gasto real (por foto, voz o escribiendo) y volver a **Inicio**.
2. Verificar que:
   - Aparece la tarjeta `Tu racha` con `1 día seguido`.
   - Desaparece la tarjeta de 3 accesos y se lista el gasto recién creado.
   - Si aún no se fijó presupuesto, `+ Definir presupuesto del mes` vuelve a su estilo amarillo normal.
   - La etiqueta `Toca + para tu primer gasto` ya no vuelve a aparecer.
