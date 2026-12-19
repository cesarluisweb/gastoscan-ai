# Plan Técnico: Hábitos Financieros y Rachas Protegidas (`RET-01`)

## 1. Veredicto y División en Entregas

`RET-01` agrupa funciones con dependencias y riesgos muy distintos. El alcance se divide en tres entregas independientes más un corte opcional de recordatorio.

| Entrega | Alcance | Dependencias externas | Estado |
|---|---|---|---|
| **Entrega 1** | Tarjeta en Inicio, tira semanal, `"Hoy no gasté nada"`, *Streak Freeze*, puesta al día semanal y respaldo en cuenta Google | Ninguna | Lista para maqueta HTML |
| **Corte 1B** | Recordatorio nocturno opcional (`NotificationService`, apagado por defecto) | Ninguna | Posterior o paralelo; no bloquea Entrega 1 |
| **Entrega 2** | Billetera autoritativa en Cloudflare Worker y puntos visibles (cálculo retroactivo) | Diseño de canje aprobado | Diferida |
| **Entrega 3** | Canje idempotente por días de Rinde Más Pro | Google Play Billing y modelo de *entitlement* | Diferida hasta Fase 9 |

### Decisiones de alcance cerradas
- **Sin puntos en la Entrega 1:** mostrar un saldo sin canje crea una promesa sin respuesta.
- **Sin puntos por consulta:** abrir la app no sostiene la racha ni requiere tabla de eventos de lectura.
- **Fuera los tokens de escaneo:** el escaneo ya es abierto con tope anti-abuso de 50/día (`PROJECT.md:75`, anti-patrón Rial).
- **Migración desacoplada de `AI-09`:** la primera tarea que entre a `main` toma SQLite `v20`; la siguiente toma `v21`.
- **Tarea crítica:** exige vista previa HTML (`360/390 dp`), guía de pruebas con `archivo:línea` real, CI en verde y cierre en `Pendiente de validación 🧪`.

---

## 2. Modelo de Dominio (Entrega 1)

### 2.1 Dos hechos independientes por fecha

El motor separa la acción diaria de registro de la declaración de gasto cero.

| Hecho | Regla de cálculo | ¿Sostiene la racha? |
|---|---|---|
| **`cumpliDia`** | Existe gasto creado ese día (`creado_en`), confirmación `"sin gasto"` vigente o recuperación por puesta al día | Sí |
| **`sinGastoConfirmado`** | No existe gasto activo (`eliminado_en IS NULL`) con `fecha == día` y el usuario confirmó `"sin gasto"` | Sí, mientras siga vigente |

**Caso combinado obligatorio:**
1. El usuario registra hoy un gasto olvidado con `fecha = ayer`. `cumpliDia(hoy)` pasa a `true`.
2. Como no existe gasto activo con `fecha = hoy`, el botón `"Hoy no gasté nada"` sigue disponible.
3. Si el usuario confirma `"Hoy no gasté nada"`, la tira muestra **Registrado** y la hoja `"Mis hábitos"` muestra **"Sin gastos hoy"**.
4. Si más tarde guarda un gasto activo con `fecha = hoy`, se revoca solo `sinGastoConfirmado(hoy)`. El día sigue cumplido.

### 2.2 Parseo cronológico de `creado_en`

`gastos.creado_en` convive en dos formatos: hora local sin zona en Flutter y UTC con sufijo `Z` en el panel web.

- Queda prohibido extraer la fecha con `substring(0, 10)`.
- El motor debe usar `PeriodoObservado.parseCreadoEnChronological` (`lib/domain/finance/periodo_observado.dart:214`).
- Esa función conserva la hora local de Flutter y convierte los timestamps UTC (`Z`) a hora de Venezuela (`UTC-4`).

### 2.3 Regla sobre gastos eliminados (`eliminado_en`)

Borrar un gasto no castiga al usuario ni rompe su racha histórica.

| Cálculo | ¿Incluye filas con `eliminado_en IS NOT NULL`? | Motivo |
|---|---|---|
| Actividad diaria para `cumpliDia` y racha | **Sí** | La acción financiera ocurrió ese día |
| Bloqueo o revocación de `"Hoy no gasté nada"` | **No** | Un gasto borrado por error no debe impedir declarar gasto cero |

La única excepción es la purga física al cerrar sesión, reemplazar datos al cambiar de cuenta o eliminar la cuenta.

### 2.4 Regla para respaldos e importaciones futuras

- **Restauración `.zip` (`BACKUP-01`):** conserva el `creado_en` original de cada gasto y restaura las tablas de hábitos.
- **Importación CSV / MyMoney Pro (`BACKUP-02`):** no cuenta como actividad diaria de hábito. Cuando se implemente `BACKUP-02`, marcará el origen importado para excluir esos lotes del motor de rachas.

### 2.5 Independencia de `ReviewPromptService`

`ReviewPromptService` (`lib/services/review_prompt_service.dart:34`) mide días con sesión abierta (`review_active_days`). El motor de hábitos mide días con acción financiera consciente. Ambos contadores permanecen separados.

---

## 3. Reglas de Racha, Rescates y Estados Visibles

```mermaid
flowchart TD
    A["Evaluar día calendario"] --> B{"¿Tiene gasto creado ese día o recuperación con gasto?"}
    B -- Sí --> C["Estado visible: Registrado"]
    B -- No --> D{"¿Tiene 'sin gasto' vigente sin gasto activo en esa fecha?"}
    D -- Sí --> E["Estado visible: Sin gasto"]
    D -- No --> F{"¿Es el día de hoy?"}
    F -- Sí --> G["Estado visible: Vacío (en curso, racha vigente)"]
    F -- No --> H{"¿Día >= freeze_activo_desde y stock de freeze > 0?"}
    H -- Sí --> I["Consume 1 freeze -> Estado visible: Protegido"]
    H -- No --> J["Estado visible: Vacío (reinicia racha)"]
```

### 3.1 Cuatro estados visibles en la tira semanal (`L M M J V S D`)

| Estado visible | Cuándo aplica | Diferenciación visual |
|---|---|---|
| **Registrado** | Hubo gasto creado ese día o día recuperado registrando gasto | Círculo sólido con check |
| **Sin gasto** | Confirmación `"sin gasto"` vigente (del día o por puesta al día) | Círculo con icono de pulgar |
| **Protegido** | Día pasado vacío cubierto automáticamente por un *Streak Freeze* | Círculo con borde e icono de escudo/hielo |
| **Vacío** | Día pasado sin acción, o `hoy` aún pendiente (con borde activo en `hoy`) | Círculo neutro; `hoy` invita a completar sin marcar pérdida |

La etiqueta de día **"Recuperado"** no añade un quinto estado en la tira compacta. Solo se detalla en la hoja `"Mis hábitos"`.

### 3.2 *Streak Freeze* no retroactivo

- **Racha histórica:** se calcula desde todo el historial de `gastos` y `habito_dias`.
- **Corte de activación (`freeze_activo_desde`):** fecha local (`YYYY-MM-DD`) en que el usuario abre por primera vez la versión con hábitos.
- **Sin simulación retroactiva:** antes de `freeze_activo_desde` no se ganan ni se consumen freezes. El stock inicial es `0`.
- **Acumulación:** desde `freeze_activo_desde`, cada `7` días cumplidos consecutivos (excluyendo días protegidos y días recuperados) otorga `+1` freeze, hasta un máximo de `2`.
- **Consumo y devolución:** un día pasado vacío consume `1` freeze automáticamente, conserva la racha sin sumar `+1` y reinicia a `0/7` el avance hacia el próximo freeze. Si la puesta al día recupera luego ese día, el recálculo puro devuelve el freeze al stock.

### 3.3 Puesta al día semanal

- Disponible **1 vez por semana calendario** (`lunes a domingo`).
- Permite completar hasta **2 días** vacíos o protegidos dentro de los últimos `7` días.
- Exige mejorar los datos: registrar el gasto olvidado con `fecha` de ese día o confirmar `"sin gasto"` para esa fecha.
- Sostiene o repara la racha, pero no avanza el contador `0/7` para ganar nuevos freezes.

### 3.4 Hitos de constancia

Los hitos visibles son `3, 7, 14, 30, 60, 100, 180` y `365` días. La tarjeta muestra el progreso directo hacia el siguiente hito (ej. *"Te faltan 2 días para llegar a 7"*).

---

## 4. Arquitectura, SQLite y Sincronización con Google

### 4.1 Separación por capas

| Pieza | Responsabilidad |
|---|---|
| `lib/domain/habitos/` | Motor puro determinista (`HabitoEngine`) sin dependencias de UI ni SQLite |
| `DatabaseHelper` (`v20` o `v21`) | Persistencia local de `habito_dias` y `habito_meta` (sin tocar columnas de `gastos` ni refactorizar `DatabaseHelper`) |
| `HabitoRepository` | Lectura combinada de timestamps de `gastos` + filas de `habito_dias` y `habito_meta` |
| `HabitosProvider` | Estado para UI, timer de medianoche, refresco en `AppLifecycleState.resumed` y reacción a `GastoProvider` |
| `SyncService` + `Firestore` | Respaldo bidireccional para cuentas Google (`!user.isAnonymous`) |

### 4.2 Esquema SQLite propuesto *(requiere aprobación de César antes de implementar)*

**Tabla `habito_dias`** (solo días con declaración `"sin gasto"` o puesta al día):

| Columna | Tipo | Descripción |
|---|---|---|
| `fecha` | `TEXT PRIMARY KEY` | Fecha calendario `YYYY-MM-DD` del día cubierto |
| `sin_gasto` | `INTEGER NOT NULL DEFAULT 0` | `1` si el usuario declaró gasto cero para `fecha`; `0` en caso contrario |
| `recuperado_modo` | `TEXT` | `NULL` (acción del mismo día), `'gasto'` o `'sin_gasto'` |
| `recuperado_en` | `TEXT` | `NULL` o fecha `YYYY-MM-DD` en que se usó la puesta al día semanal |
| `gasto_uuid` | `TEXT` | `uuid` del gasto creado al recuperar con `'gasto'` (`NULL` si no aplica) |
| `creado_en` | `TEXT NOT NULL` | Timestamp ISO-8601 de creación |
| `actualizado_en` | `TEXT NOT NULL` | Timestamp ISO-8601 para resolución LWW |
| `eliminado_en` | `TEXT` | Tombstone ISO-8601 cuando se revoca o limpia el registro |
| `synced` | `INTEGER NOT NULL DEFAULT 0` | `0` pendiente de subir, `1` sincronizado |

**Tabla `habito_meta`** (metadatos sincronizables del motor):

| Columna | Tipo | Descripción |
|---|---|---|
| `clave` | `TEXT PRIMARY KEY` | Clave canónica (`freeze_activo_desde`) |
| `valor` | `TEXT NOT NULL` | Fecha `YYYY-MM-DD` |
| `actualizado_en` | `TEXT NOT NULL` | Timestamp ISO-8601 |
| `synced` | `INTEGER NOT NULL DEFAULT 0` | `0` pendiente, `1` sincronizado |

### 4.3 Sincronización en Firestore *(requiere aprobación de César para `firestore.rules`)*

`firestore.rules` usa rutas exactas sin comodín recursivo. Para que los días `"sin gasto"`, freezes y recuperaciones sobrevivan al cambio de teléfono, se añade la subcolección `/users/{uid}/habitos/{docId}`:

- **`docId = YYYY-MM-DD`:** espejo de `habito_dias` con validación estricta `keys().hasOnly(...)` en `create` y `diff(resource.data).affectedKeys()` en `update`. Resolución de conflictos por `actualizado_en`.
- **`docId = meta`:** almacena `freeze_activo_desde`. Al sincronizar dos dispositivos, prevalece `min(fecha_local, fecha_remota)` para preservar el corte histórico más antiguo de la cuenta.
- **Modo anónimo:** `SyncService` no lee ni escribe en Firestore cuando `user.isAnonymous == true`.
- **Ciclo de vida de cuenta:**
  - `cerrarSesion` y `reemplazarDatosLocales`: limpian `habito_dias` y `habito_meta` locales antes de hidratar la nueva sesión.
  - `deleteAccount`: borra todos los documentos de `/users/{uid}/habitos` en Firestore y limpia las tablas locales.
  - **Data Safety (Google Play):** son fechas de actividad dentro de la app vinculadas al `uid` cuando el usuario inicia sesión voluntariamente con Google y eliminables desde la app; no añade categorías nuevas fuera de la declaración vigente.

---

## 5. Interfaz en Inicio y Recordatorio (Corte 1B)

### 5.1 Tarjeta compacta en `DashboardScreen`
- **Ubicación inicial a validar en maqueta HTML (`360/390 dp`):** debajo de `SummaryCard` (`lib/ui/screens/dashboard_screen.dart:779`) y antes de `AiInsightCard` (`lib/ui/screens/dashboard_screen.dart:856`).
- **Elementos:**
  - Encabezado con `"Tu racha"`, conteo de días seguidos e indicador de freezes disponibles (`0..2`).
  - Tira `L M M J V S D` con los 4 estados diferenciados por icono y forma.
  - Progreso al siguiente hito.
  - Botón `"Hoy no gasté nada"` con `Icons.thumb_up_alt_rounded`, fondo amarillo (`AppColors.primary`) y texto negro (`DESIGN.md`), altura táctil `>= 48 dp` y confirmación breve sin tono culpabilizante.
  - Estado compacto cuando el día ya está cumplido y toque para abrir la hoja `"Mis hábitos"` (reglas, freezes, puesta al día semanal y detalle de días recuperados).

### 5.2 Corte 1B — Recordatorio nocturno opcional
- Reutiliza `NotificationService` con canal nativo propio (`habit_reminders`, conforme a `.agents/rules/privacidad-seguridad.md` §5).
- **Apagado por defecto**, configurable desde `"Mis hábitos"` y `Más → Preferencias y datos → Notificaciones y avisos`.
- Texto neutral y breve: `"¿Ya registraste tus gastos de hoy?"`.
- Disparo diario a la hora elegida sin bloquear la salida de la Entrega 1.

---

## 6. Matriz de Pruebas y Criterios de Salida

### 6.1 Casos obligatorios del motor puro (`test/domain/habitos/`)
1. **Formatos mixtos en `creado_en`:** gasto creado desde el panel web a las `03:30Z` (`23:30 VET` del día anterior) acredita el día en hora de Venezuela, no el día UTC siguiente.
2. **Doble hecho en el mismo día:** guardar hoy un gasto con `fecha = ayer` cumple hoy, mantiene habilitado `"Hoy no gasté nada"`, muestra **Registrado** en la tira y **"Sin gastos hoy"** en la hoja; registrar después un gasto activo con `fecha = hoy` revoca solo `"Sin gastos hoy"`.
3. **Borrado lógico (`eliminado_en`):** borrar el único gasto creado hoy conserva `cumpliDia = true`, pero vuelve elegible `"Hoy no gasté nada"` si el gasto tenía `fecha = hoy`.
4. **Freezes no retroactivos:** historial previo a `freeze_activo_desde` muestra la racha actual real con `stock = 0`, sin consumir ni otorgar freezes en huecos antiguos.
5. **Ciclo de freeze y devolución:** 7 días seguidos suman 1 freeze (tope 2); un día vacío lo consume; recuperar ese día con puesta al día devuelve el freeze al stock.
6. **Límites de puesta al día:** máximo 1 sesión por semana `L..D`, hasta 2 días de los últimos 7, sin avanzar el contador `0/7` de freezes.
7. **Cambio de día en caliente:** transición de medianoche sin mostrar *"racha perdida"* mientras `hoy` sigue en curso.
8. **Sincronización y ciclo de cuenta:** convergencia `LWW` de `habito_dias`, convergencia `min` de `freeze_activo_desde` y limpieza total en cierre/eliminación de cuenta.

### 6.2 Medición de salida (sin `firebase_analytics`)
No se añade `firebase_analytics` en esta entrega. La validación se apoya en pruebas automatizadas en CI (`build_apk.yml` + `test_rules.yml`), verificación manual en dispositivo físico con guía `DOC_HABITOS_RET01.md` y retroalimentación directa de usuarios.
