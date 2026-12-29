# Índice de Navegación (Rinde Más)

> Lee esta tabla antes de buscar documentación. No abras `docs/archive/` salvo petición explícita de César.

## 1. Documentos raíz (siempre vigentes)

| Documento | Cuándo leerlo |
|---|---|
| `AGENTS.md` | Contrato operativo: autonomía, prohibiciones, entorno |
| `MEMORY.md` | Estado inmediato de trabajo y próximos pasos |
| `ROADMAP.md` | Tareas activas, estados y prioridades |
| `PROJECT.md` | Visión, modelo de negocio y estrategia |
| `DESIGN.md` | Tokens, paleta, tipografía y reglas visuales |
| `README.md` | Onboarding humano y stack |
| `docs/CODE_MAP.md` | Mapa generado de `lib/` con símbolos y pruebas que lo cubren |

## 2. Reglas modulares (`.agents/rules/`)

| Archivo | Activación | Tema |
|---|---|---|
| `flutter-desarrollo.md` | glob | Dart, imports, modelos, servicios, providers |
| `flutter-ui.md` | glob | Widgets, 360dp, modales, diálogos, teclado, privacidad |
| `flutter-testing.md` | glob | Pruebas unitarias y de widgets |
| `ci-distribucion.md` | glob | Pipeline, inyección Android, artefactos |
| `web.md` | glob | Astro, panel, cabeceras, paleta web |
| `gateway-cloudflare.md` | glob | Worker, JWT, cuotas, observabilidad |
| `dinero-datos.md` | model_decision | Montos, monedas, tasas, categorías |
| `ia-ocr-voz.md` | model_decision | Gemini, OCR, voz, desambiguación |
| `privacidad-seguridad.md` | model_decision | Auth, Firestore, SQLite, Data Safety |
| `resiliencia-offline.md` | model_decision | Conectividad offline, caché de avatar, fail-fast HTTP, reconexión |
| `marca-terminologia.md` | model_decision | Microcopy, modales, notificaciones |
| `comunicacion-marketing.md` | model_decision | Soporte, foros, bitácora de marketing |

## 3. Skills (`.agents/skills/`)

| Skill | Cuándo invocarla |
|---|---|
| `revisor-adversarial` | Auditoría pre-push de `git diff` |
| `diagnosticar-ci` | Fallos de GitHub Actions y reportes remotos |
| `desplegar-landing` | Build y despliegue de landing y panel |
| `sincronizar-panel-web` | Portar flujos de Flutter a Astro |
| `firebase-security-rules-auditor` | Auditoría de `firestore.rules` |
| `security-audit` | Revisión de seguridad amplia (costosa) |
| `material-3` | Componentes y tokens Material 3 |
| `flutter-apply-architecture-best-practices` | Arquitectura por capas en Flutter |
| `generador-contenido-redes` | Guiones y copys para redes |
| `respuestas-comunidad` | Respuestas en Reddit y soporte |
| `growth-first-100-users` | Publicación en Play y primeros 100 usuarios |

## 4. Documentos técnicos vigentes (`docs/`)

| Área | Documento |
|---|---|
| Dinero y tasas | `docs/DOC_TASAS_EQUIVALENCIAS_MULTIMONEDA.md`, `docs/DOC_PRECIOS_ANAQUEL_IVA.md`, `docs/DOC_NOTIFICACION_TASA_DIARIA.md`, `docs/DOC_PERIODO_OBSERVADO.md`, `docs/DOC_PLAN_GASTOS_FIJOS.md`, `docs/DOC_PLAN_CASHEA.md` |
| Sincronización | `docs/DOC_E0_04_SYNC_CAS_TOMBSTONES.md`, `docs/DOC_SINCRONIZACION_OFFLINE.md`, `docs/DOC_SINCRONIZACION_PRESUPUESTO.md`, `docs/DOC_RESILIENCIA_OFFLINE.md` |
| Arranque y auth | `docs/DOC_ARRANQUE_LOCAL_FIRST.md`, `docs/DOC_AUTENTICACION_MODAL.md`, `docs/DOC_CONFIGURACION_GOOGLE_SIGNIN.md`, `docs/DOC_CORREO_BIENVENIDA.md` |
| IA y OCR | `docs/DOC_BYOK_GEMINI.md`, `docs/GATEWAY.md`, `docs/DOC_GUIA_PRUEBAS_SEGURIDAD_IA.md`, `docs/DOC_PLAN_DETECCION_DUPLICADOS.md`, `docs/DOC_CONSEJOS_DINAMICOS_INICIO.md`, `docs/DOC_PLAN_ASISTENTE_CONTEXTUAL_E0.md` |
| Gastos y UX | `docs/DOC_COMPARADOR_PRECIOS.md`, `docs/DOC_RADAR_PRECIOS.md`, `docs/DOC_RADAR_LISTA_PRECIOS.md`, `docs/DOC_COMPROBANTES_Y_GALERIA.md`, `docs/DOC_ASISTENTE_LISTA_COMPRAS_Y_UX.md`, `docs/DOC_DICTADO_VOZ_CONTINUO.md`, `docs/DOC_MAS_REDISENO.md`, `docs/DOC_REDISENO_ITEMS_FACTURA.md`, `docs/DOC_PLAN_UX17_COMPARTIR_WHATSAPP.md`, `docs/DOC_UX21_DUPLICAR_GASTO.md`, `docs/DOC_CAPTURA_RAPIDA_UX24.md`, `docs/DOC_PLAN_HABITOS_RET01.md`, `docs/DOC_HABITOS_RET01.md` |
| Panel web | `docs/DOC_SINCRONIZACION_PANEL_WEB.md`, `docs/DOC_MODERNIZACION_PANEL_WEB.md`, `docs/DOC_HERRAMIENTAS_PANEL_WEB.md` |
| Categorías | `docs/DOC_AUTOCATEGORIZACION_LOCAL.md` |
| Play Store | `docs/DOC_FICHA_PLAY_STORE.md`, `docs/FICHA_GOOGLE_PLAY.md`, `docs/DOC_DECLARACION_SEGURIDAD_DATOS_PLAY.md`, `docs/DOC_CUESTIONARIO_PRODUCCION.md`, `docs/DOC_ROTACION_UPLOAD_KEY.md` |
| Marketing | `docs/DOC_BITACORA_MARKETING.md`, `docs/GUIA_BROADCAST_FIREBASE.md` |
| Firestore | `docs/DOC_REGLAS_FIRESTORE_B1.md` |
| Diagnóstico RM-03 | `docs/DOC_E0_05B_DIAGNOSTICO_Q01_Q20.md` |
| Diseño | `docs/design-system.html` |

## 5. Contrato RM-03 (`docs/rm-03/`)

| Documento | Uso |
|---|---|
| `contrato-v1.2.md` | Contrato normativo multimoneda |
| `especificacion-consolidada-u1-u2.md` | Especificación de hitos U1-U2 |
| `estado-actual.md` | Estado de E0-02 a E0-05b |
| `decisiones.md` | Decisiones aprobadas (D-04, D-06, D-07) |
| `diagnostico-q01-q20.md` | Catálogo normativo read-only Q1..Q19 + Q20 |
| `auditorias/` | Historial de reauditorías (solo consulta) |

## 6. Archivo histórico (`docs/archive/2026-Q4/`)

Contiene 26 documentos cerrados: planes viejos, auditorías, correcciones y el `ROADMAP_HISTORICO.md`.
No leer salvo que César pida antecedentes de una fase terminada.

## 7. Rutas que nunca se leen

`landing/node_modules/`, `workers/node_modules/`, `firebase_functions/node_modules/`, `landing/dist/`, `landing/.astro/`, `scripts/legacy/`, `build_artifacts/`.
