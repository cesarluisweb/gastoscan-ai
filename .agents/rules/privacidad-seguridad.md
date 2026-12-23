---
trigger: model_decision
description: "Consultar al trabajar con autenticación (Google/Anónimo), sincronización con Firestore, almacenamiento local SQLite, Google Play Data Safety o comunicación de privacidad."
---

# Privacidad, Seguridad de Datos y Sincronización

## 1. Arquitectura de Almacenamiento y Sincronización
- **Modelo Local-First:** Rinde Más almacena todos los registros financieros, categorías, presupuestos y listas de compras localmente en SQLite (`sqflite`).
- **Modo Anónimo (Sin Cuenta de Google):** Al iniciar la app por primera vez, `FirebaseAuth.instance.signInAnonymously()` genera un identificador anónimo en Firebase Auth para autenticar solicitudes seguras ante el Cloudflare Gateway. Sin embargo, `SyncService` no envía ningún dato a la nube (`user.isAnonymous == true`); todos los registros financieros quedan confinados en el dispositivo.
- **Sincronización Opcional en Cloud Firestore:** La sincronización en la nube solo se ejecuta si el usuario inicia sesión voluntariamente con su cuenta de Google. Los datos se persisten bajo `/users/{userId}/gastos` y `/users/{userId}/presupuestos`.
- **Aislamiento Criptográfico en Firestore:** Las reglas de seguridad en `firestore.rules` validan estrictamente `request.auth.uid == userId`, garantizando que ningún usuario pueda leer ni escribir información de otra cuenta.
- **Persistencia de Ajustes en Firestore y Aislamiento de BYOK:** Los ajustes generales sincronizables residen en `/users/{userId}/presupuestos/user_settings` (la lectura de presupuestos debe ignorar este documento con `if (anio == 0 || mes == 0) continue`). Queda estrictamente PROHIBIDO sincronizar, leer o persistir claves API o tokens privados (ej. `gemini_api_key`) en Firestore. La clave BYOK debe residir exclusivamente en el almacenamiento seguro local del dispositivo (`FlutterSecureStorage`) para evitar su exposición en paneles web con persistencia local o descargas sin cifrar.
- **Redacción Obligatoria en Documentos de Auditoría (`docs/*.md`):** Al documentar hallazgos de seguridad o inspeccionar archivos locales ignorados por git (`.env*`, configs locales), NUNCA copiar valores literales de claves o tokens en archivos Markdown versionados (`<REDACTED_KEY>`), evitando bloqueos de GitHub Push Protection (`GH013`).
- **Endurecimiento y Despliegue de `firestore.rules`:** Toda regla de validación en Firestore debe mantener paridad exacta con `GastoFirestoreMapper.toPayload` (Flutter) y `landing/src/pages/panel.astro` (web), usando `keys().hasOnly(...)` en `create` y `diff(resource.data).affectedKeys()` en `update` para no bloquear documentos legacy. Antes de ejecutar `deploy_rules.yml` con `DEPLOY`, verificar en el emulador (`test_rules.yml`) y correr la auditoría read-only (`audit_firestore.yml`).
- **Diagnósticos SQLite de Solo Lectura (`A-14`):** Prohibido activar `PRAGMA query_only = ON` sobre la instancia singleton de `DatabaseHelper`. Todo diagnóstico debe operar sobre una copia temporal aislada (incluyendo `-wal` y `-shm`), verificar columnas con `PRAGMA table_info(...)` y eliminar la copia en `finally` sin exponer PII.
- **Persistencia Local de Rutas de Comprobantes (`ReceiptPhotoRegistry`):** `ruta_foto_local` nunca se sube a Firestore. Toda limpieza o reemplazo de la tabla `gastos` (`cerrarSesion`, `reemplazarDatosLocales`) DEBE preservar el índice local `uuid -> ruta_foto_local` (`ReceiptPhotoRegistry`) sin exponer rutas entre cuentas distintas, y reconciliar comprobantes al reconectar (`syncFromFirestore`, `_ejecutarReemplazoAtomico`, arranque de `GastoProvider`). Al eliminar explícitamente un comprobante (`eliminarFotoComprobante`, `eliminarFotosComprobantes` o edición con `_imageDeleted`), se DEBE borrar el archivo físico en disco y eliminar su entrada del registro; al purgar cuenta con `eliminarFotos: true`, invocar `ReceiptPhotoRegistry.clearAll()`.
- **Aislamiento Pull/Push y Visibilidad de Errores de Sincronización (`SyncService` / `SyncCoordinator`):**
  - Mantener la regla de seguridad anónimo → cuenta: si falla el pull completo (`fetchAllGastos` o `fetchAllPresupuestos`), cancelar el push de esa fase y reportar error.
  - Aislar documento por documento dentro del pull: un registro remoto corrupto no debe abortar los demás ni cancelar el push; reportar error parcial en `SyncRunReport`.
  - Prohibido tragar excepciones de escritura (`permission-denied`, red, auth) en `catch (_)`: propagar el código de error a `SyncCoordinator` y traducirlo a mensajes humanos (para `permission-denied`: *"Actualiza Rinde Más desde Google Play..."*).
  - Al editar un gasto existente (`ReviewExpenseScreen`), copiar explícitamente `firestoreId` y `ocrText` desde `existingGasto`.
  - En `upsertPresupuesto`, escribir el documento canónico completo (7 claves) con `.set(data)` sin `SetOptions(merge: true)` y normalizar las claves de `categorias` vía `AppConstants.normalizarCategoria`, para que borrar una categoría en la app también la elimine en Firestore.
- **Fase 0 de Cumplimiento ante Persistencia en D1 o Subprocesadores Externos:** Antes de publicar cualquier función que persista un registro vinculado a `uid` en Cloudflare D1 o envíe datos de usuario a un nuevo proveedor externo (ej. Resend), es obligatorio: (1) actualizar `landing/src/pages/privacidad.astro` y `landing/src/pages/eliminar-cuenta.astro`, (2) integrar purga *best-effort* en `SyncService.eliminarCuentaYDatos` antes de `user.delete()`, y (3) verificar la declaración en Google Play Console → Seguridad de datos.

## 2. Tránsito de Datos con IA y Modo BYOK
- **Tránsito por el Gateway:** Todo escaneo de comprobantes o consulta al asistente transita a través de Cloudflare Workers (`rindemas-gateway`) hacia la API de Google Gemini. El Worker valida el Firebase JWT y aplica límites de tasa (30 rpm). Cloudflare puede registrar metadatos técnicos conforme a sus políticas y configuración de observabilidad; el tratamiento y retención exactos de los cuerpos de solicitud quedan pendientes de confirmación.
- **Tratamiento en Modo Clave Propia (BYOK):** Si el usuario ingresa su propia clave de Google AI Studio, las peticiones continúan enrutándose a través del Cloudflare Worker enviando la cabecera `x-custom-gemini-key`. El tratamiento, revisión o uso de datos para entrenamiento quedan pendientes de confirmación según los términos vigentes aplicables a la cuenta, tipo de clave y servicio.
- **Retención de Datos por Gemini API:** Google Gemini API conserva prompts, contexto enviado (gastos del mes y lista de compras en chat) y respuestas hasta por 55 días conforme a su política oficial de detección de abusos y cumplimiento legal. Cualquier otra afirmación sobre retención o entrenamiento de modelos queda pendiente de confirmación formal contra las fuentes y contratos vigentes.


## 3. Estándares de Comunicación y Microcopy
- **Microcopy Obligatorio al Vincular Google:** En todo diálogo o pantalla que solicite iniciar sesión o vincular cuenta de Google, incluir textualmente:
  > *"Solo usamos tu cuenta de Google para respaldar tus gastos en tu propio espacio privado. Nunca te pedimos claves bancarias ni acceso a tus cuentas."*
- **Transparencia en Respuestas Públicas:** Enfatizar la ausencia de riesgo bancario (la app nunca solicita claves bancarias, tarjetas ni acceso a SMS). Aclarar con precisión que la app opera de forma local-first con respaldo en la nube en su cuenta privada de Google.
- **Aviso Obligatorio sobre Comprobantes Locales (UI y Soporte):** Toda pantalla, ajuste o diálogo que gestione fotos de comprobantes debe aclarar explícitamente que **se guardan solo en este teléfono y no se sincronizan en la nube** (sin usar las frases prohibidas de la Sección 4), indicando las dos vías de conservación: respaldo `.zip` y álbum `"Rinde Más"` en la galería del dispositivo.
- **Advertencia Previa antes de Desinstalar o Borrar Datos:** Nunca pedir a César ni a un usuario desinstalar la app, borrar su almacenamiento o cambiar de paquete (`Rinde Más` ↔ `Rinde Más Dev`) sin advertir antes que las fotos de comprobantes no se descargan desde Firestore y recomendar primero un respaldo `.zip` con fotos.

## 4. Frases Prohibidas en Textos Públicos (Landing, Play Store, Respuestas)
Queda terminantemente prohibido utilizar las siguientes afirmaciones en la web, tiendas de apps o comunicaciones oficiales:
1. **"100% local":** Engañosa, dado que existe sincronización opcional con Firestore y procesamiento externo con IA.
2. **"Sin subir a ningún servidor":** Falsa, ya que las fotos de facturas y los textos del asistente transitan por Cloudflare y Google Gemini.
3. **"Efímero" o "No se guarda":** Incorrecta, dado que Google retiene los datos de consultas hasta por 55 días bajo su política de prevención de abusos.
4. **"No se usa para entrenar":** Prohibido afirmarlo hasta contar con verificación documental definitiva sobre el contrato y consola de Google AI Studio del proyecto.

## 5. Notificaciones Push, Broadcast Anónimo y Configuración Remota
- **Difusión Masiva por Temas (FCM Topic Broadcast):** Para enviar avisos o notificaciones masivas sin comprometer el modelo Local-First ni recopilar identificadores de dispositivo, la app suscribe al usuario anónimamente a un tema general (`anuncios_generales`). Queda prohibido almacenar tokens FCM o IDs de instalación en colecciones de usuarios en Firestore para envíos dirigidos.
- **Canales Nativos Independientes de Android (`NotificationChannel`):** Toda notificación local o push DEBE asociarse a un canal nativo específico (`weekend_reminders`, `inactivity_reminders`, `broadcast_announcements`). Esto cumple las directrices de Google Play (Android 13+) y permite al usuario silenciar un tipo de aviso específico sin apagar el resto de la app.
- **Textos y Recordatorios Dinámicos desde Firestore (`/config/recordatorios`):**
  - La regla en `firestore.rules` permite lectura autenticada abierta (`allow read: if request.auth != null; allow write: if false;`).
  - La app consulta esta colección en segundo plano y guarda los textos en `SharedPreferences`.
  - Debe mantenerse siempre un banco de mensajes base local como fallback offline para que la app funcione plenamente sin conexión o si el documento aún no ha sido creado.
