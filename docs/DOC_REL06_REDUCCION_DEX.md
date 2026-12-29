# REL-06: Reducción de tamaño DEX sin ofuscación

- **Estado:** En rama `rel-06-reduccion-dex` (pendiente de prueba en dispositivo y validación en *Prueba interna*).
- **Rama:** `rel-06-reduccion-dex` (`main` intacta).
- **Build de referencia (antes):** `build 851 · run #846` (`1.8.0+5`, run `52438231213`, `main`).
- **Build con reducción (después):** `build 852 · run #847` (`1.8.0+5`, run `52523485364`, SHA `6e7120e`, CI en verde `success`).
- **Plazo Google Play:** 15/02/2027.

---

## 1. Diagnóstico inicial

Google Play Console (*Explorador de App Bundles*, versión `1.7.0 / 848`) reportó:
- **16 KB:** OK.
- **SDK 36:** OK.
- **DEX sin comprimir:** `12.4 MB` (`> 10 MB`).
- **Optimización / ofuscación:** `0 %` (`Baja`).

Al inspeccionar el AAB base (`build 851 · run #846`, `app-release.aab` de `86.19 MB`) y `.github/workflows/build_apk.yml`:

1. **R8 ya se ejecutaba**, porque el plugin Gradle de Flutter activa el *shrinking* en `release` (`proguard.map` de `23.7 MB` presente en `BUNDLE-METADATA`), aunque `isMinifyEnabled = true` e `isShrinkResources = true` no estaban declarados de forma explícita en `buildTypes.release`.
2. **Cuello de botella real en `proguard-rules.pro`:** Las reglas inyectadas por `build_apk.yml` incluían directivas `-keep` excesivamente amplias que impedían a R8 eliminar código muerto:
   - `-keep class kotlin.** { *; }` y `-keep interface kotlin.** { *; }` (`1,128` clases retenidas).
   - `-keep class kotlinx.** { *; }` y `-keep interface kotlinx.** { *; }` (`1,340` clases retenidas, incluyendo `kotlinx.coroutines.flow`, `kotlinx.serialization.json` y `kotlinx.coroutines.channels` no usados).
   - `-keep class io.flutter.** { *; }` (`1,208` clases, bloqueando el *shrinking* en `io.flutter.plugins.**`).
   - `-keep class com.google.mlkit.vision.text.latin.** { *; }`, `-keep class com.google.firebase.messaging.** { *; }` y `-keep class com.google.firebase.iid.** { *; }`.
3. **Peso estructural restante (informativo):** `com.google.android.gms.internal.mlkit_*` + `com.google.mlkit` + `com.google.android.libraries.vision` aportan ~`3,350` clases al DEX. Firebase Auth/Firestore/gRPC/Protobuf aportan ~`3,800` clases.
4. **Seguridad del workflow en ramas:** `build_apk.yml` solo se dispara automáticamente en `main`/`master` y permite `workflow_dispatch`. Ningún paso publica en Google Play Console ni en Firebase Hosting; solo genera los artefactos `app-release-aab` y `rindemas-dev-apk`.

---

## 2. Cambios aplicados en `rel-06-reduccion-dex`

Archivo modificado: `.github/workflows/build_apk.yml` (commit `6e7120e`). No se editó `android/` manualmente ni se añadieron dependencias en `pubspec.yaml`.

1. **Restricciones obligatorias preservadas intactas:**
   - `-dontobfuscate`
   - `-dontoptimize`
   - `-ignorewarnings`
   - `-keepattributes *Annotation*,Signature,InnerClasses,EnclosingMethod`
2. **Activación explícita en `build.gradle.kts` (inyectada en CI):**
   - `isMinifyEnabled = true`
   - `isShrinkResources = true`
   - Se mantiene `proguardFiles("proguard-rules.pro")` sin `proguard-android-optimize.txt`.
3. **Reglas `-keep` afinadas (solo lo necesario para JNI, reflexión y serialización):**
   - **Kotlin / Corrutinas:** Reemplazado `kotlin.**` y `kotlinx.**` por `kotlin.Metadata`, `kotlin.coroutines.**` (clases e interfaces) y miembros de `kotlinx.coroutines.android.AndroidDispatcherFactory` y `AndroidExceptionPreHandler`. Con `-dontobfuscate` activo, R8 nunca renombra tipos de Kotlin; solo elimina clases inalcanzables.
   - **Flutter Engine y canales:** Conservados `io.flutter.app.**`, `io.flutter.embedding.**`, `io.flutter.plugin.**`, `io.flutter.util.**`, `io.flutter.view.**`, `dev.flutter.**`, `dev.fluttercommunity.**`, `FlutterPlugin`, `MethodChannel$MethodCallHandler`, `EventChannel$StreamHandler` y `PluginRegistry$PluginRegistrantCallback`. Se libera `io.flutter.plugins.**` para *shrinking* interno.
   - **Plugins con reflexión / Gson / KeyStore:** Conservados `com.cesarluis.rindemas.**`, `com.it_nomads.fluttersecurestorage.**`, `com.tekartik.sqflite.**`, `com.dexterous.flutterlocalnotifications.**`, `com.csdcorp.speech_to_text.**`, `dev.britannio.in_app_review.**`, `com.google_mlkit_text_recognition.**`, `com.google_mlkit_document_scanner.**`, `com.google_mlkit_commons.**` y `* implements com.google.firebase.components.ComponentRegistrar`.
4. **Telemetría de tamaño DEX en CI:** Nuevo paso `Medir tamano DEX del AAB (REL-06)` que genera y sube el artefacto `dex-size-report` (`dex_size_report.txt`) con el desglose exacto de `classes*.dex` y conteo de clases por paquete.

---

## 3. Resultados: Tamaño DEX antes vs. después

| Métrica | Antes (`build 851 · run #846`) | Después (`build 852 · run #847`, `6e7120e`) | Cambio |
| :--- | :---: | :---: | :---: |
| **Archivos `classes*.dex`** | 3 (`classes.dex`, `classes2.dex`, `classes3.dex`) | **2** (`classes.dex`, `classes2.dex`) | `-1` archivo (`classes3.dex` eliminado) |
| **DEX sin comprimir (MB base 10, métrica Play)** | **12.422 MB** (`12,422,412 B` / `11.847 MiB`) | **8.828 MB** (`8,827,632 B` / `8.419 MiB`) | **-3.595 MB (-28.9 %)** |
| **Umbral Google Play (`≤ 10 MB`)** | ❌ Excedido (`12.4 MB`) | ✅ **Cumplido (`8.83 MB`, margen `1.17 MB`)** | Baja por debajo de 10 MB |
| **DEX comprimido** | `4.474 MB` (`4.267 MiB`) | **`3.384 MB`** | **-1.090 MB (-24.4 %)** |
| **Clases totales en DEX** | `15,147` | **`13,270`** | **-1,877 clases (-12.4 %)** |
| **Tamaño `app-release.aab`** | `86.19 MB` (`86,188,811 B`) | **`84.33 MB`** (`84,329,860 B`) | **-1.86 MB** |
| **Tests unitarios y `flutter analyze`** | Verde | **Verde (`success`)** | Sin regresiones |

Principales reducciones de clases:
- `kotlinx.coroutines.flow`: `403` → `69` clases (`-334`).
- `kotlinx.serialization.*`, `kotlinx.coroutines.channels`, `kotlin.io.path` y porciones no usadas de `kotlin.*`: más de `1,450` clases eliminadas.
- `io.flutter.plugins`: `713` → `668` clases (`-45`).
- `com.google.firebase`: `1,233` → `1,215` clases (`-18`).

---

## 4. Riesgos y mitigaciones

| Riesgo | Probabilidad | Mitigación aplicada |
| :--- | :---: | :--- |
| `ClassNotFoundException` o `NoSuchMethodError` en un plugin que invoque una clase de `kotlin.*` o `kotlinx.*` por reflexión. | Baja | `-dontobfuscate` impide renombrados; `kotlin.Metadata`, `kotlin.coroutines.**` y dispatchers Android están preservados. |
| Fallo al deserializar notificaciones locales programadas (`flutter_local_notifications` + Gson). | Muy baja | `-keep class com.dexterous.flutterlocalnotifications.** { *; }` intacto. |
| Fallo al registrar servicios de Firebase o ML Kit vía `ComponentDiscoveryService`. | Baja | `-keep class * implements com.google.firebase.components.ComponentRegistrar { *; }` + reglas *consumer* de cada AAR. |
| Google Play sigue marcando `0 %` en *"Optimización de código"* aunque el DEX ya sea `< 10 MB`. | Media | Verificar al subir el AAB en *Prueba interna* (ver §6). |

---

## 5. Guía de pruebas en dispositivo y Prueba interna

Artefactos generados en GitHub Actions: **run `52523485364` (`build 852 · run #847`, SHA `6e7120e`)**.

### A. Prueba funcional en dispositivo (`rindemas-dev-apk` — *Rinde Más Dev*)
Instala el artefacto **`rindemas-dev-apk`** del run `52523485364` (sin desinstalar la app oficial de Play Store) y verifica:

1. **Arranque, SQLite y Secure Storage:**
   - Abre la app y confirma que cargan los gastos, presupuesto y tasas BCV/USDT sin errores en `Inicio`.
2. **Autenticación y Firestore (Google Sign-In + Sync):**
   - En `Más` → inicia sesión con Google (o verifica la sincronización si ya está iniciada).
   - Crea o edita un gasto y confirma que sincroniza sin `PlatformException`.
3. **Escaneo de facturas (ML Kit Document Scanner + Text Recognition + Cámara/Galería):**
   - Toca el botón `+` central → `Escanear factura`.
   - Captura una foto con cámara (o importa desde galería) y verifica que extrae los datos y llega a `Revisar gasto`.
4. **Dictado por voz (`speech_to_text`):**
   - Toca `+` → `Dictar gasto`, dicta un gasto corto y confirma transcripción y pase a `Revisar gasto`.
5. **Notificaciones locales y FCM:**
   - En `Más` → `Preferencias y datos`, activa o ajusta un recordatorio local y confirma que no lanza error al programar.
6. **Respaldo `.zip` (SAF nativo) y Share Intent (`MainActivity.kt`):**
   - Exporta un respaldo `.zip` desde `Más` → `Preferencias y datos` (prueba `FILE_SAVER_CHANNEL`).
   - Comparte una imagen desde Galería/WhatsApp hacia *Rinde Más Dev* (prueba `QUICK_CAPTURE_CHANNEL`).
7. **Calificación In-App y enlaces externos (`in_app_review`, `url_launcher`, `share_plus`):**
   - En `Más` → `Soporte y comunidad`, toca `Calificar en Google Play` y `Recomienda Rinde Más`.

### B. Validación en Google Play Console (*Prueba interna*)
1. Descarga **`app-release-aab`** del run `52523485364`.
2. En Google Play Console → **Prueba interna** → crea una versión (puede quedar como borrador o lanzarse solo a probadores internos, sin tocar Producción).
3. Abre **Explorador de App Bundles** sobre ese AAB (`build 852`) y comprueba dos indicadores:
   - **Tamaño DEX sin comprimir:** debe reflejar `~8.8 MB` (`< 10 MB`).
   - **Aviso de requisitos de producto (15/02/2027) / Optimización de código:** confirmar si la alerta desaparece al quedar debajo de `10 MB` o si Play sigue exigiendo optimización R8 activa (`≥ 25 %`).

---

## 6. Decisión pendiente para César

1. **Fusión a `main`:** Si la prueba en `Rinde Más Dev` pasa sin fallos y *Explorador de App Bundles* confirma `DEX < 10 MB` sin alerta bloqueante, autorizar el merge de `rel-06-reduccion-dex` a `main`.
2. **Solo si Play Console siguiera exigiendo `≥ 25 %` de optimización R8 (pese a `DEX < 10 MB`):**
   - Ese requisito **no puede cumplirse** mientras `-dontoptimize` y `-dontobfuscate` estén activos en `proguard-rules.pro`.
   - En ese escenario, César deberá autorizar explícitamente la relajación de esa regla de `AGENTS.md` para habilitar optimización R8 (quitar `-dontoptimize`, y evaluar si también `-dontobfuscate`) con una nueva ronda de validación en *Prueba interna*.
3. **Palanca adicional futura (opcional, no aplicada aquí):** `google_mlkit_text_recognition` + `google_mlkit_document_scanner` aportan ~`3,350` clases al DEX. Si en versiones futuras el DEX volviera a acercarse a `10 MB`, evaluar si `google_mlkit_text_recognition` sigue siendo necesario dado que el OCR principal usa Gemini.
