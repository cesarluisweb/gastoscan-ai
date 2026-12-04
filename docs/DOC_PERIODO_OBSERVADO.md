# Período Observado y Mes Parcial (`PeriodoObservado`)

- **Estado:** `Pendiente de validación 🧪` (tarea crítica: cálculos financieros y continuidad presupuestaria).
- **Commit (SHA):** `a7c3e78`
- **CI GitHub Actions:** Run `47408796423` (`Compilar APK Android`) — `conclusion: success`
- **Número de build:** `755`

---

## 1. Resumen de Cambios (Plan v6 — Correcciones Invisibles)

La app conserva el **mes calendario (`YYYY-MM`)** y su interfaz habitual sin hablar del "día 1", pero ahora calcula el período realmente observado de cada mes para evitar métricas falsas y herencias accidentales de presupuesto:

1. **Dominio único (`lib/domain/finance/periodo_observado.dart`):**
   - Deriva `inicioObservacion` del mínimo cronológico de `creado_en` dentro del mes (normalizando formatos mixtos local naive y UTC `'Z'`, e incluyendo registros soft-deleted para que borrar el primer gasto no mueva el inicio).
   - **Continuidad por distancia real (`<= 15 días`):** si el usuario tuvo actividad en los últimos 15 días antes del primer registro del mes, el mes se considera `normal` desde el día 1 (protege a usuarios fieles en feriados o semanas sin gastos). Si la brecha supera 15 días (usuario nuevo o retorno tras inactividad), el mes se marca `parcial` desde su primer registro.
   - **Umbral unificado:** `diasObservados >= 4 && comprasEnVentana >= 3`.
   - **Separación de conjuntos:** total mensual y saldo de presupuesto suman todos los gastos del mes (incluyendo facturas retroactivas); promedio diario y gráfica diaria usan solo la ventana observada (`fecha >= inicioObservacion`).
2. **Salud de ahorro (`lib/domain/finance/savings_health_models.dart`, `savings_health_calculator.dart`):**
   - Nuevo estado interno `SavingsGoalStatus.indeterminado` (cuando `!proyeccionConfiable` y el gasto real no ha excedido el límite). `comprometida` sigue teniendo prioridad si el gasto real supera el límite.
3. **Pantalla de Análisis (`lib/ui/screens/analysis_screen.dart:346-390, 783-856`) y Gráfica Diaria (`lib/ui/widgets/daily_evolution_card.dart:52-186`):**
   - `Promedio gastado por día` divide el gasto de la ventana entre `diasObservados` (en lugar de `now.day`).
   - La fila `Si sigues a este ritmo gastarás en el mes` (`Key('analysis_projection_row')`) se oculta automáticamente si no hay muestra suficiente o si el mes empezó después del día 7 (`esParcialFuerte`).
   - `DailyEvolutionCard` arranca el eje X en `inicioObservacion.day` (sin línea plana en \$0 ni diagonal ideal 1..30 en meses parciales).
4. **Asistente IA en Inicio (`lib/services/ai_insight_service.dart:695-855`, `lib/ui/widgets/ai_insight_card.dart`, `lib/ui/screens/dashboard_screen.dart:183-191, 726-736`):**
   - Ajusta suavemente la bienvenida sin gastos según el momento del mes (días 1–10, 11–20, 21–fin) sin mencionar el día 1.
   - Bloquea *"Puedes gastar hasta \$X/día"* y alertas de `enRiesgo` en meses parciales.
   - En un mes pasado parcial con presupuesto, aclara con tono neutro que el registro fue parcial en lugar de mostrar *"¡Mes cerrado con éxito! Te sobraron..."*.
   - Omite `comparativa_mes_anterior` cuando el mes previo fue parcial o sin cobertura.
5. **Banner superior descartable de presupuesto (`lib/providers/gasto_provider.dart:20-40, 458-529, 920-955`, `lib/ui/screens/dashboard_screen.dart:637-778`, `lib/ui/widgets/budget_bottom_sheet.dart:12-111`):**
   - Si el presupuesto del mes anterior se configuró en un mes parcial tardío (`inicio > día 7`) o sin cobertura, **no** se adopta ni se consolida al guardar gastos en el mes nuevo.
   - Muestra un banner compacto encima de `SummaryCard` en Inicio: *"¿Mantienes tu presupuesto de [mes] (\$ X)?"* con **`Ajustar`** (abre `BudgetBottomSheet` precargado con general + meta + categorías), **`Mantener`** (copia las 3 piezas en 1 toque) y **`✕`** (descarta para ese mes en `SharedPreferences`).

---

## 2. Guía de Pruebas en Dispositivo Físico (APK Build `755`, SHA `a7c3e78`)

> Todas las rutas y controles abajo existen en `lib/ui/` del commit `a7c3e78`.

### Escenario A — Promedio diario y gráfica en mes parcial (sin números falsos)
1. **Preparación:** Instala la build `755` en un teléfono limpio (o tras cerrar sesión en cuenta nueva / sin gastos en meses previos) y, si es inicio de mes, adelanta la fecha del teléfono a un **día 24** (opcional si ya estás en día > 7).
2. **Ruta:** Abre **Inicio** (`lib/ui/screens/dashboard_screen.dart`).
   - Verifica en la tarjeta **Asistente IA** (`lib/ui/widgets/ai_insight_card.dart:170`) que el texto te invita a registrar compras sin mencionar el "día 1".
3. **Registrar 2 gastos hoy (día 24):** Toca el botón central **`+`** (`MainScreen`) y guarda 2 gastos de \$20 cada uno.
4. **Ruta:** Ve a la pestaña **Análisis** (`lib/ui/screens/analysis_screen.dart:70`).
   - **Esperado en Tarjeta 1** (`lib/ui/screens/analysis_screen.dart:787-855`): define un presupuesto general de \$500 tocando **`+ Definir presupuesto`** (`analysis_screen.dart:464`). Verifica que **`Promedio gastado por día`** muestra **`\$ 40,00 / día`** (dividido entre 1 día observado, **no** entre 24 días) y que **NO** aparece la fila *"Si sigues a este ritmo gastarás en el mes"*.
   - **Esperado en Evolución Diaria** (`lib/ui/widgets/daily_evolution_card.dart:171`): el eje X comienza en **`d24`** (no en `d1`), no aparece la línea punteada diagonal ni la leyenda *"Ritmo límite permitido"*.
5. **Regresa a Inicio:** verifica que la tarjeta **Asistente IA** (`ai_insight_card.dart:170`) **NO** dice *"Puedes gastar hasta \$X/día"*.

### Escenario B — Banner superior descartable al cambiar de mes (sin consolidación silenciosa)
1. **Preparación (continuando del Escenario A):** En el mes parcial (día 24), toca el presupuesto en Inicio (`SummaryCard`) para abrir `BudgetBottomSheet` (`lib/ui/widgets/budget_bottom_sheet.dart:17`) y guarda un presupuesto general de **\$80**, meta de ahorro **\$15** y al menos 1 categoría (ej. Alimentación **\$50**).
2. **Avanzar al mes siguiente:** Toca la flecha derecha **`>`** del selector de mes en la barra superior (`lib/ui/widgets/app_bar_month_selector.dart:191`).
   - **Esperado:** Aparece el banner superior **`¿Mantienes tu presupuesto de [mes anterior] (\$ 80,00)?`** (`lib/ui/screens/dashboard_screen.dart:647`) encima de la tarjeta principal, y la tarjeta principal muestra **`Total gastado`** (`\$ 0,00`, sin haber heredado \$80 en silencio).
3. **Probar que registrar un gasto NO consolida \$80:** Toca **`+`**, guarda 1 gasto de \$45 en el mes nuevo y vuelve a Inicio.
   - **Esperado:** El banner sigue visible y los \$80 **no** se guardaron solos.
4. **Probar `Ajustar`:** Toca **`Ajustar`** (`dashboard_screen.dart:695`).
   - **Esperado:** Se abre `BudgetBottomSheet` precargado con **\$80**, meta **\$15** y Alimentación **\$50**. Cierra sin guardar.
5. **Probar `Mantener`:** Toca **`Mantener`** (`dashboard_screen.dart:730`).
   - **Esperado:** Sale el aviso *"Presupuesto aplicado para [mes]"*, desaparece el banner y se aplican \$80 + meta \$15 + Alimentación \$50 (puedes verificar la categoría en **Análisis**).
6. *(Opcional)* Repite el paso 2 en otro mes o con otra cuenta y toca **`✕`** (`dashboard_screen.dart:671`): el banner desaparece y no vuelve al cerrar y abrir la app.

### Escenario C — Mes pasado parcial (aclaración calmada del Asistente)
1. Desde el mes nuevo, usa la flecha izquierda **`<`** del selector de mes (`app_bar_month_selector.dart:151`) para volver al mes parcial anterior.
2. **Esperado:** En la tarjeta **Asistente IA** (`dashboard_screen.dart:726`), el texto aclara que fue un registro parcial (*"En [mes] registraste \$ X en tus días activos. Como el mes tuvo un registro parcial..."*) en lugar de *"¡Mes cerrado con éxito! Te sobraron..."*.

---

## 3. Seguimiento Pendiente (Siguientes Bloques)
- **Cableado en `ChatContextBuilder` / `ChatScreen` / `workers/src/index.js`:** aplicar sobre el último `main` (tras cerrar `ef2b555`) para enviar `es_mes_parcial`, `estado_meta_ahorro: "indeterminado"` y `comparativa_disponible: false` al Chat IA.
- **Paridad Panel Web (`landing/`):** pendiente de aprobación explícita de César para portar `calcularPeriodoObservado` y la no-adopción silenciosa a `expense-money.js` y `panel.astro`.
