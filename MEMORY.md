# MEMORIA DE TRABAJO (Rinde Más)
> Máximo ~50 líneas. Una idea por línea. Lo permanente se gradúa a `AGENTS.md`, `DESIGN.md` o `.agents/rules/`.

## Estado Inmediato
- **Rama:** `main`. Árbol limpio.
- **Docs reorganizados:** raíz con 6 `.md`; todo lo técnico en `docs/`; histórico en `docs/archive/2026-Q4/`.
- **Router de documentación:** `docs/INDEX.md`.
- **Mapa de código:** `docs/CODE_MAP.md` se regenera con `node scripts/gen_code_map.js`; el hook de pre-commit lo actualiza.

## Tareas en Curso
- **Fix trazabilidad precios + retención de señales + honestidad IA (App + Worker + Web):** `Implementada 🔧` (pendiente push/CI/deploy Worker). `diferencias_precios` incluye fechas, cantidades y `gasto_id`; `ChatSignalSelector` + `ai-assistant.js` retienen señales ante repreguntas de verificación y coincidencias parciales de producto; Worker exige citar fechas/cantidades y prohíbe inventar errores del sistema u ofrecer editar/borrar gastos. `AI-12` (edición/borrado asistido con confirmación visual) planificada en `ROADMAP.md`.
- **Artículos sin precio y marcador "Otros artículos" (App + Worker + Web):** `Pendiente de validación 🧪` (CI verde: APK build `758` run `48621869796`, Web build `41` run `48621869499`, Reglas build `15` run `48621869781`, SHA `03726c6`; Worker `7e116ff3-2be0-4a9a-93eb-a94e570dfe44`; `docs/DOC_ITEMS_SIN_PRECIO_OTROS_ARTICULOS.md`). Solo nota superior cuando todos están sin precio, `"Sin precio"` en mixto, marcador `"Otros artículos"` sin `1x` ni contaminación de top productos, y fix `precio_unitario` en `ChatScreen`/`ai-assistant.js`.
- **RET-02 (Notificación diaria de tasa de cambio L–V 8:30 AM VET):** `Pendiente de validación 🧪` (CI verde: run `45450349971`, build `737`, SHA `47f661f`, `v1.6.0`; Worker `566a8c79-6efc-4389-bcbc-83773bd67594` con `FIREBASE_SERVICE_ACCOUNT_JSON` cargado, 24/24 tests y 1.er envío real FCM OK `6137537734076172547` el 25/11/2026 a `anuncios_generales` para cubrir `v1.5.0`; pasar `DAILY_RATES_TOPIC` a `"tasa_diaria"` al publicar `v1.6.0` en Play; `docs/DOC_NOTIFICACION_TASA_DIARIA.md`). Pendiente confirmación de llegada en dispositivo.
- **Resiliencia Offline (avatar caché, tasas auto-refresco y Dictar gasto offline):** `Implementada 🔧` en `af9d076` (`docs/DOC_RESILIENCIA_OFFLINE.md`); `wait_ci.ps1` reportó `SIN RUN`, pendiente verificar CI y validar en dispositivo. Reglas graduadas a `.agents/rules/resiliencia-offline.md`, `ia-ocr-voz.md`, `dinero-datos.md` y `revisor-adversarial/SKILL.md`.
- **AI-09 (detección fotos y facturas duplicadas):** Planificada en `ROADMAP.md` y documentada en `docs/DOC_PLAN_DETECCION_DUPLICADOS.md`. Pendiente definición de esquema SQLite (`v20`, candidato a agrupar `tasa_iva_pct INTEGER NULL` si hace falta).
- **AI-11 (Asistente IA Contextual — Etapa 0):** `Pendiente de validación 🧪` (CI verde: APK build `754` run `47408668984` SHA `b3b6002`, Panel Web SHA `caa273f` HTTP 200, Worker `796cec3a`; doc `docs/DOC_PLAN_ASISTENTE_CONTEXTUAL_E0.md`). Incluye historial multi-mes/rangos bajo demanda, comparativa siempre activa al inicio de mes, borrador persistente en `ChatProvider`/`sessionStorage` y paridad Web. Falta validación física por César.
- **UX-17 (compartir Rinde Más por WhatsApp):** Planificada en `docs/DOC_PLAN_UX17_COMPARTIR_WHATSAPP.md` (App, Panel Web, Landing + Open Graph); diferida hasta tener el enlace público de Google Play.
- **Pendientes de cierre administrativo:** ver `REL-05` (salida pública de `749 / 1.6.0`, landing, `DAILY_RATES_TOPIC` y rotación `upload key` P0) y `REL-06` (DEX/memoria 15/02/2027) en `ROADMAP.md`.

## Completadas
- **Resiliencia y Visibilidad de Sincronización App ↔ Web:** ✅ Cerrada por César (18/12/2026; CI verde: APK build `757` run `47530350421`, reglas build `14` run `47530350403`, SHA `70e9885`; `docs/DOC_RESILIENCIA_SINCRONIZACION_APP_WEB.md`). Parsing tolerante a formatos heredados (`Timestamp`, `synced` bool, strings numéricos, `items` corruptos), saneamiento en push, purga local de soft-deletes inexistentes en nube, copy diferenciado pull vs push y `Ocultar` estable sin `consecutiveFailures` en `syncKey`.
- **Período Observado y Mes Parcial (`PeriodoObservado` + banner descartable):** ✅ Cerrada por César (18/12/2026; CI verde APK build `755` run `47408796423` SHA `a7c3e78`; `docs/DOC_PERIODO_OBSERVADO.md`). Cálculos desde `inicioObservacion` (continuidad `<= 15 días`), oculta proyección sin muestra/mes parcial tardío, gráfica desde día real, aclaración en `AiInsightService` y banner superior descartable (`Ajustar` / `Mantener` / `✕`).
- **UX-15 (Autocompletado de comercios frecuentes — App + Panel Web):** ✅ CI verde (03/12/2026; APK build `746` run `47034372453` SHA `3ee856b`, Web build `38` HTTP 200, Reglas build `11`, SHA `c4de2a5`). `DatabaseHelper.getFrequentCommerces`, caché invalidable en `GastoProvider`, `FrequentCommerceChips` en `ReviewExpenseScreen` y `<datalist>` en `panel.astro`.
- **UX-21 + REL-04 + REL-03 (`v1.6.0`):** ✅ Validada por César (26/11/2026, móvil run `45626426264` build `738`/`versionCode 743`, web build `35`, reglas build `8`, SHA `e1303bb`; `docs/DOC_UX21_DUPLICAR_GASTO.md`). `version.json` sigue en `1.0.0/1` hasta Producción abierta (`ci-distribucion.md:30`). AAB listo para Actualización #2 en Play Console.
- **AI-10 (reporte funcional de respuestas de IA):** ✅ Confirmada en Firebase por César (21/11/2026, APK build 731, reglas build 6, web build 34). Colección `ai_reports`, purga al borrar cuenta. Doc: `docs/DOC_REPORTE_RESPUESTAS_IA.md`.
- **AI-06 (imputación IVA en precios de anaquel — B-2):** ✅ Validada en dispositivo por César (21/11/2026, APK build 732, run `44928418260`, `d25af1d`; Web build 33; Firestore build 5) + rescate B-2 ante descuadre OCR ✅ (30/11/2026, build 744) + mejora UX anti-parálisis Opción A (`IVA por revisar`, diálogo `Guardar con IVA aparte`, `Revisar IVA` → hoja `Ajustar IVA`, CI verde build `751` run `47389944498`, `7927140`/`bf77e4d`). Reglas graduadas a `DESIGN.md`, `dinero-datos.md` y `revisor-adversarial/SKILL.md`.
- **AI-08 (consejos dinámicos en Inicio):** ✅ Validada en dispositivo por César (21/11/2026, APK build 733, run `44928504292`, SHA `1ab66fa`; Worker `a3975df5`). Ampliada con caché v3 (build `741`), 3 tips curados de disciplina sutil + micro-hábito (build `742`, Worker `45291d82`), y el 04/12/2026 con unificación de comercios sin espacios (`Newmarket`/`New Market`, `E.P.A.`/`EPA`) + prorrateo de categorías por ítems alineado a `Distribución de Gastos` en App y Panel Web (CI verde: APK build `751` run `47389944498` SHA `bf77e4d`, Web build `39` HTTP 200 SHA `8aa70ac`). Lecciones graduadas a `.agents/rules/ia-ocr-voz.md` y `flutter-testing.md` (`docs/DOC_CONSEJOS_DINAMICOS_INICIO.md`).
- **Confirmación Eliminar comprobante + botón borrar en AppBar al editar (`ReviewExpenseScreen`) y recuperación local (`ReceiptPhotoRegistry`):** ✅ Validadas en dispositivo por César (21/11/2026, builds 728 `f629b6e` y 734 `a2b1504`). Reglas graduadas a `privacidad-seguridad.md`, `flutter-desarrollo.md` y `revisor-adversarial/SKILL.md`.
- **Herramientas Panel Web Bloque 1 (Calculadora + Asistente IA):** ✅ Aprobada por César (20/11/2026, build 32, run `44784979988`, `3df3104`, 29/29 tests en CI). Lecciones graduadas a `.agents/rules/web.md` §5 y `.agents/skills/sincronizar-panel-web/SKILL.md`.
- **UX-20 (ítems en ReviewExpenseScreen):** ✅ Validada en dispositivo por César (build 712, `18ae858`, CI verde). Regla graduada a `DESIGN.md` §4.9. Idea pendiente: evaluar término "conceptos" vs "artículos".
- **UX Calculadora Cambiaria (`CurrencyCalculatorScreen`):** ✅ build 714 (`0cc94bd`, run `44539128258`). Autofocus y teclado al abrir/limpiar/swap/tasa personalizada, prefijo `Bs.` fijo, placeholder `22px` negrita y `onDrag`.
- **Rediseño desplegable central (`MainScreen.showAddMenu`):** ✅ build 713 (`8092209`, run `44522447802`). Barrita superior, sin `X`, cajas amarillas `40×40` *outlined*, textos sin IA y flechas derechas.
- **Resaltado de búsqueda en ExpenseCard:** ✅ build 708 (`0a37f8d`, run `43606952757`). Subraya y enmarca ítems y comercios coincidentes.
- **Validadas en dispositivo por César (13/11/2026):** ✅ `UX-14` (build 704, `873367e`), Selector de Mes en AppBar (build 649), Fase 5 Web (build 20), Comparador de Precios v2 (build 700), MoreScreen `UI-02` (build 703) y Arquitectura de Arranque Local-First.
- **Limpieza de ROADMAP.md y reorganización de docs:** ✅ builds 701 y 702 (`856aa67`, `e827d86`). Raíz con 6 `.md`, histórico en `docs/archive/2026-Q4/`, `docs/INDEX.md` y `docs/CODE_MAP.md`.
- **Reproducibilidad:** ✅ Flutter `3.47.9` y `pubspec.lock` versionado.

## Producción
- **Google Play:** **PUBLICADA en Producción el 16/12/2026 (9:01 a. m.)** — versión `749 (1.6.0)` al 100 % en 20 países de América. Siguiente: cerrar pendientes de `REL-05` en `ROADMAP.md` (landing → Play Store, `DAILY_RATES_TOPIC`, `version.json`, rotación `upload key` P0) y lanzamiento orgánico.

## Decisiones Técnicas
- Resaltado en búsquedas: `AppColors.primaryLight` + subrayado negro en fragmento; contenedor suave en fila del ítem; prefijo de cantidad aislado para evitar falsos positivos numéricos.
- `versionCode = BASE_BUILD + github.run_number`; nunca recrear `build_apk.yml`.
- Sin JDK local: toda firma se genera en GitHub Actions.
- Rotación de la clave de subida diferida hasta aprobar producción.
- AppBarMonthSelector: mes completo, 3 letras bajo 145 dp, borde amarillo fuera del mes actual.
- Barra de totales anclada al borde físico para proteger el viewport del teclado (`DESIGN.md` 4.7).
- Toda aceptación exige CI en verde; la inspección estática no sustituye pruebas.
- Comparador de precios: compara por unidad comprada en ticket (`total / cant`), no por peso/volumen (kg/L pendiente en Fase 8).
- Redes: `@rindemas.app` en Instagram (`https://www.instagram.com/rindemas.app/`) y TikTok (`https://www.tiktok.com/@rindemas.app`); bio con Canal de WhatsApp; colab con `@lili9077p`; ganchos: ceguera del Pago Móvil y memoria histórica.
- Estilo ASD-STE100 en período de prueba; retirar si genera fricción.

## Errores a Evitar
- No encadenar `&&` ni usar `>` en PowerShell.
- No hay Flutter SDK local: todo build y test va por CI.
- Nunca marcar tarea crítica como ✅ sin visto bueno de César.
