# Documentación Técnica y Guía de Pruebas: Hábitos Financieros y Rachas Protegidas (`RET-01` — Entrega 1)

- **Estado:** `Pendiente de validación 🧪`
- **Build Android verificada en CI:** `build 769` · run `50554230867` · SHA `f0788e5` (`Compilar APK Android`: `success`)
- **Reglas de Firestore verificadas en CI:** `build 19` · run `50553757267` · SHA `b758c13` (`Probar Reglas de Firestore (Emulador)`: `success`, `RT-01..RT-35`)
- **Plan de referencia:** [`docs/DOC_PLAN_HABITOS_RET01.md`](DOC_PLAN_HABITOS_RET01.md)

> [!IMPORTANT]
> **Requisito previo para sincronización en nube:** antes de probar el respaldo de días sin gasto y Freezes en dos teléfonos, despliega `firestore.rules` a producción ejecutando el workflow manual `deploy_rules.yml` con confirmación `DEPLOY` (las reglas ya pasaron en emulador en `build 19`).

---

## 1. Resumen de Implementación

| Capa | Archivo | Responsabilidad |
|---|---|---|
| Dominio puro | `lib/domain/habitos/habito_models.dart`, `lib/domain/habitos/habito_engine.dart` | Motor determinista: dos hechos (`cumpliDia` vs `sinGastoConfirmado`), parseo cronológico con `PeriodoObservado.parseCreadoEnChronological`, soft-deletes, *Streak Freeze* no retroactivo y puesta al día semanal |
| Persistencia local | `lib/data/datasources/local/database_helper.dart` (`v20`), `lib/data/repositories/habito_repository.dart` | Tablas `habito_dias` y `habito_meta`, índice `idx_habito_dias_synced`, limpieza en `limpiarBaseDatosLocal` y `reemplazarDatosLocales` |
| Respaldo en nube | `lib/data/datasources/remote/habitos_remote_data_source.dart`, `firestore_habitos_remote_data_source.dart`, `lib/services/sync_service.dart`, `firestore.rules` | Subcolección `/users/{uid}/habitos/{docId}` (`YYYY-MM-DD` LWW + `meta` por `min(local, remoto)`), solo para cuentas Google/email, con purga en `eliminarCuentaYDatos` |
| Estado y ganchos | `lib/providers/habitos_provider.dart`, `lib/providers/gasto_provider.dart`, `lib/main.dart`, `lib/ui/screens/main_screen.dart` | `ChangeNotifierProxyProvider<GastoProvider, HabitosProvider>`, revocación automática de `"sin gasto"` al guardar un gasto activo en esa fecha, refresco tras `SyncStatus.completada`, timer de medianoche y `verificarCambioDeDia` en `resumed` |
| Interfaz móvil | `lib/ui/widgets/habit_streak_card.dart`, `lib/ui/widgets/habits_detail_sheet.dart`, `lib/ui/screens/dashboard_screen.dart`, `lib/ui/screens/review_expense_screen.dart` | Tarjeta compacta en Inicio (entre `SummaryCard` y `AiInsightCard`), hoja `"Mis hábitos"`, diálogo de confirmación, `SnackBar` con `Deshacer` y `ReviewExpenseScreen` prellenada en Puesta al día |

---

## 2. Guía de Pruebas Manuales en Dispositivo Físico (`build 769` · SHA `f0788e5`)

### Prueba 1: Tarjeta en Inicio y 4 estados visibles (`360 dp`)
- **Ruta alcanzable:** Pestaña **Inicio** (`DashboardScreen`).
- **Evidencia UI:** `lib/ui/screens/dashboard_screen.dart:866` (`HabitStreakCard`), `lib/ui/widgets/habit_streak_card.dart:158` (`Key('habit_streak_card')`).
- **Pasos:**
  1. Abre **Inicio** y verifica la tarjeta blanca limpia debajo de `SummaryCard` y encima de `AiInsightCard` (sin etiqueta "NUEVO").
  2. Comprueba que la cabecera (`habit_streak_card.dart:177`) muestra `"Tu racha"`, días seguidos (calculados desde tus gastos históricos reales) y pastilla de **Freeze** en `0/2` (no retroactivo).
  3. Verifica la tira `L M M J V S D`: días con gasto en círculo amarillo con check negro; día de hoy sin acción con borde oscuro y punto amarillo (sin mensaje de racha perdida).

### Prueba 2: Botón "Hoy no gasté nada" y Deshacer
- **Ruta alcanzable:** Pestaña **Inicio** → tarjeta de racha → botón amarillo **"Hoy no gasté nada"**.
- **Evidencia UI:** `lib/ui/widgets/habit_streak_card.dart:492` (`Key('btn_hoy_no_gaste_nada')`), diálogo `:28` (`Key('dialog_confirm_sin_gasto')`), botón confirmar `:64`, `SnackBar` con `Deshacer` `:103` (`Key('btn_deshacer_sin_gasto_snackbar')`).
- **Pasos:**
  1. Sin gastos activos con fecha de hoy, toca **"Hoy no gasté nada"**.
  2. Verifica que abre el diálogo *"¿Hoy no gastaste nada?"* con **Cancelar** (gris) y **Confirmar** (amarillo/negro).
  3. Toca **Confirmar**: el día de hoy cambia a círculo verde con pulgar arriba, la racha suma `+1`, el botón desaparece mostrando `"Día sin gastos confirmado · Mis hábitos →"` (`habit_streak_card.dart:554`) y aparece el `SnackBar` con **Deshacer**.
  4. Toca **Deshacer** antes de 4 segundos y verifica que vuelve al estado anterior.

### Prueba 3: Doble hecho (gasto de ayer guardado hoy + sin gasto hoy) y revocación
- **Ruta alcanzable:** Botón central **`+`** → **Registrar manual** (`ReviewExpenseScreen`) → **Inicio** → cabecera de racha (`HabitsDetailSheet`).
- **Evidencia UI:** `lib/ui/widgets/habit_streak_card.dart:469-486` (nota auxiliar dual), `lib/ui/widgets/habits_detail_sheet.dart:290` (`Key('sheet_dual_sin_gasto_banner')`).
- **Pasos:**
  1. Sin gastos con fecha de hoy, registra un gasto con **fecha de ayer** y guarda.
  2. Vuelve a **Inicio**: hoy ya aparece como **Registrado** (check amarillo), pero el botón **"Hoy no gasté nada"** sigue visible debajo de la línea *"Hoy ya cumpliste con un gasto de otra fecha. ¿Hoy tampoco gastaste?"*.
  3. Confirma **"Hoy no gasté nada"** y toca la cabecera de la tarjeta (`habit_streak_card.dart:177`) para abrir **"Mis hábitos"** (`habits_detail_sheet.dart:143`): verifica el banner verde **"Sin gastos hoy"** (`:290`).
  4. Registra ahora un gasto con **fecha de hoy**: verifica que desaparece *"Sin gastos hoy"* y la racha sigue intacta.
  5. Borra ese gasto de hoy desde **Gastos**: verifica que la racha NO se rompe y **"Hoy no gasté nada"** vuelve a habilitarse.

### Prueba 4: Hoja "Mis hábitos" y Puesta al día semanal
- **Ruta alcanzable:** **Inicio** → tocar cabecera de racha (`habit_streak_card.dart:177`) o pie `"Mis hábitos →"` (`:554`).
- **Evidencia UI:** `lib/ui/widgets/habits_detail_sheet.dart:143` (`Key('sheet_surface_habitos')`), bloque Freeze `:386`, botón **"Registrar gasto"** `:548` (`onPressed` `:560` → `ReviewExpenseScreen` en `dashboard_screen.dart:301`), botón **"No gasté ese día"** `:576` (`onPressed` `:586` → diálogo `:78`), botón **"Quitar confirmación de hoy"** `:633`, botón **"Cerrar"** `:205`.
- **Pasos:**
  1. Abre **"Mis hábitos"** y verifica que muestra **Protección de racha (Freeze)** con progreso `X/7 días`.
  2. Si tienes algún día vacío en los últimos 7 días, toca **"Registrar gasto"** en **Puesta al día semanal**: comprueba que abre `ReviewExpenseScreen` con la fecha de ese día prellenada y la tasa histórica correspondiente.
  3. Al guardar (o al usar **"No gasté ese día"**), verifica que en **"Esta semana"** dentro de la hoja aparece la etiqueta discreta **"Recuperado"**, mientras en la tarjeta compacta de Inicio solo se muestra el estado normal sin saturar la tira.

### Prueba 5: Respaldo con cuenta Google (requiere `deploy_rules.yml` aplicado)
- **Ruta alcanzable:** **Más** → cuenta Google → sincronizar → abrir en segundo dispositivo o tras reinstalar.
- **Pasos:**
  1. Confirma un día sin gasto con sesión de Google activa y sincroniza.
  2. Verifica en otro dispositivo (o tras cerrar sesión y volver a iniciar con la misma cuenta) que la racha, el día `"sin gasto"` y el corte `freeze_activo_desde` se restauran sin pérdida.

---

## 3. Cobertura de Pruebas Automatizadas en CI (`build 769`)

- `test/domain/habitos/habito_engine_test.dart`: 7 escenarios del motor puro (`03:30Z` VET, doble hecho, soft-delete, freezes no retroactivos, ciclo + devolución de freeze, topes de puesta al día, hitos).
- `test/datasources/database_helper_migration_v20_test.dart`: migración real en archivo físico `v19 → v20`, `HabitoRepository` y limpieza en `limpiarBaseDatosLocal`.
- `test/services/sync_habitos_test.dart`: convergencia `min` de `freeze_activo_desde`, LWW de `habito_dias` y aislamiento en modo anónimo.
- `test/providers/habitos_provider_test.dart`: suscripción a `SyncCoordinator.stateNotifier` (`SyncStatus.completada`), `syncFromGastoProvider` diferido, `verificarCambioDeDia` y validación de `registrarRecuperacionConGasto`.
- `test/widgets/habit_streak_card_test.dart`: renderizado en `360 dp` sin overflow, altura `>= 48 dp`, confirmación + `SnackBar` con `Deshacer`, banner dual y hoja `"Mis hábitos"`.
- `test/firestore_rules/rules.test.js`: casos `RT-30..RT-35` en emulador oficial de Firestore (`build 19`).
