# Procedimiento de Rotación de Upload Key (Google Play)

> **Prioridad:** P0 post-lanzamiento (`REL-05`).
> **Estado:** Pendiente de ejecución por César (requiere Play Console + espera de ~48 h de Google Play).

## Por qué es necesaria
Antes de los builds `664/671`, el archivo `rindemas.jks` estuvo en el repositorio Git. Aunque luego se retiró a GitHub Secrets, rotar la clave de subida invalida permanentemente la clave anterior ante Google Play.

> [!IMPORTANT]
> Google Play App Signing protege la **clave de firma real** (la que ven los teléfonos de los usuarios). Rotar la **clave de subida (upload key)** NO afecta a los usuarios instalados ni exige reinstalar la app.

## Requisito previo de seguridad
Genera el nuevo keystore **localmente** (nunca en un workflow público de GitHub Actions) o pasa primero el repositorio a **Privado**. Si no tienes `keytool` en Windows, instala **Eclipse Temurin JDK 17** (`winget install EclipseAdoptium.Temurin.17.JDK`).

---

## Fase 1: Generar nueva clave y solicitar cambio en Play Console

1. **Genera el nuevo keystore fuera del repositorio** (por ejemplo, en una carpeta segura local):
   ```powershell
   keytool -genkeypair -v -keystore rindemas-upload-v2.jks -keyalg RSA -keysize 2048 -validity 10000 -alias rindemas_v2
   ```
   Guarda `rindemas-upload-v2.jks` y sus contraseñas en un respaldo cifrado (gestor de contraseñas). **Nunca** lo copies dentro del repositorio Git.

2. **Exporta el certificado público (`.pem`)** para Google Play:
   ```powershell
   keytool -export -rfc -keystore rindemas-upload-v2.jks -alias rindemas_v2 -file upload_certificate.pem
   ```

3. **Obtén las nuevas huellas SHA-1 y SHA-256** (las necesitarás en Fase 2):
   ```powershell
   keytool -list -v -keystore rindemas-upload-v2.jks -alias rindemas_v2
   ```

4. **Convierte el keystore a Base64** (para GitHub Secrets en Fase 2):
   ```powershell
   [Convert]::ToBase64String([IO.File]::ReadAllBytes("rindemas-upload-v2.jks")) | Set-Clipboard
   ```

5. **Solicita el restablecimiento en Google Play Console:**
   - Entra a **Google Play Console → Rinde Más → Probar y publicar → Configuración → Integridad de la app → Firma de apps de Google Play**.
   - Haz clic en **Solicitar el restablecimiento de la clave de subida**.
   - Motivo: *Posible exposición de la clave anterior*.
   - Adjunta `upload_certificate.pem` y envía la solicitud.
   - Google Play te enviará un correo con la **fecha y hora exacta (UTC)** en que se activará la nueva clave (~48 horas).

---

## Fase 2: Activar en Firebase y GitHub (cuando Google Play confirme)

> [!WARNING]
> No ejecutes esta fase antes de la hora UTC indicada por Google Play. Si cambias los secretos antes, los AAB de CI serán rechazados por Play Console hasta esa fecha.

1. **Registra el nuevo SHA-1 en Firebase Console** (evita Error 10 de Google Sign-In):
   - Ve a **Firebase Console → `gastoscan-ai` → Configuración del proyecto → Tus apps**.
   - Agrega la nueva huella **SHA-1** tanto en `com.cesarluis.rindemas` como en `com.cesarluis.rindemas.dev`.
   - Mantén también la huella de la **clave de firma de Google Play** en `com.cesarluis.rindemas`.

2. **Actualiza los 4 secretos en GitHub** (*Settings → Secrets and variables → Actions*):
   - `ANDROID_KEYSTORE_BASE64`: contenido Base64 de `rindemas-upload-v2.jks`.
   - `ANDROID_KEYSTORE_PASSWORD`: nueva contraseña del keystore.
   - `ANDROID_KEY_PASSWORD`: nueva contraseña de la clave (o igual a la del keystore).
   - `ANDROID_KEY_ALIAS`: `rindemas_v2`.

3. **Actualiza las guardas SHA en `.github/workflows/build_apk.yml`:**
   - Línea ~77: reemplaza `d3850d17340bee8de4161db8faddd5121f020d10` por el nuevo SHA-1 (en minúsculas, sin `:`).
   - Línea ~245: reemplaza `b206e47b5363049f0ed9d1e184229db8994d4aeb889512e51196c8ee2869145d` por el nuevo SHA-256 (en minúsculas, sin `:`).

4. **Verifica en CI y en dispositivo:**
   - Haz push a `main` y confirma `build_apk.yml` en verde.
   - Instala el nuevo `rindemas-dev-apk` (desinstalando primero la versión Dev anterior, porque cambia la firma) y verifica inicio de sesión con Google.
   - Sube el `app-release-aab` de prueba a Play Console para confirmar aceptación con la nueva clave.
