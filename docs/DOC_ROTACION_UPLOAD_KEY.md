# Procedimiento de Rotación de Upload Key (Google Play)

> **Prioridad:** P0 post-lanzamiento (`REL-05`).
> **Estado:** `Completada ✅` *(Validada por César el 22/12/2026: CI verde build `775` run `50967576219` SHA `a7ad11a`, nueva clave activa en Google Play, SHA-1 vieja eliminada en Firebase, `android/app/google-services.json` regenerado, 4 secretos de GitHub y guardas en `build_apk.yml` actualizados, AAB probado en Prueba interna, `Rinde Más Dev` validado y repo pasado a Privado).*
> - **Alias:** `rindemas` (keystore local `rindemas-upload-v2.jks`, fuera del repo).
> - **SHA-1 nueva:** `20:2B:B9:0F:92:FA:FA:86:8B:B3:0A:32:13:55:C8:EB:A6:72:12:5D` (`202bb90f92fafa868bb30a321355c8eba672125d`)
> - **SHA-256 nueva:** `EB:52:3B:00:F3:6D:46:33:4B:DA:65:E4:6E:B4:7A:FB:BF:5E:B9:B8:5D:8D:DA:12:28:E7:E9:1A:92:9D:71:D2` (`eb523b00f36d46334bda65e46eb47afbbf5eb9b85d8dda1228e7e91a929d71d2`)

## Por qué es necesaria
El archivo `android_template/rindemas.jks` sigue presente en el historial de Git (commits previos a `2782a0d`). Como el repositorio estuvo público, la clave anterior (`SHA-1: d3850d17340bee8de4161db8faddd5121f020d10`) y su contraseña deben considerarse comprometidas.

> [!IMPORTANT]
> Google Play App Signing protege la **clave de firma real** (`SHA-1: 9141d49860603b0d60723eaf6433cb6bbc164500`), que es la que ven los teléfonos de los usuarios. Rotar la **upload key** NO afecta a las instalaciones actuales ni obliga a reinstalar la app oficial.

---

## Fase 1: Ejecutar HOY (generación local + solicitud en Play Console)

### 1. Instalar `keytool` (si no está en el PC)
Ejecuta en PowerShell fuera del repositorio:
```powershell
winget install EclipseAdoptium.Temurin.17.JDK
```
Cierra y vuelve a abrir PowerShell para que reconozca `keytool`.

### 2. Generar el nuevo keystore FUERA del repositorio
Crea una carpeta segura (por ejemplo `C:\Users\cesar\keystores-privados`, nunca dentro de `Control de gastos VE`) y ejecuta:
```powershell
mkdir C:\Users\cesar\keystores-privados
cd C:\Users\cesar\keystores-privados
keytool -genkeypair -v -keystore rindemas-upload-v2.jks -keyalg RSA -keysize 2048 -validity 10000 -alias rindemas
```
- Usa una **contraseña nueva y fuerte** (distinta a la comprometida).
- Mantener el alias `rindemas` reduce piezas móviles en CI.
- Guarda `rindemas-upload-v2.jks` y sus contraseñas en tu gestor de contraseñas cifrado.

### 3. Exportar el certificado público (`.pem`) y obtener huellas
```powershell
keytool -export -rfc -keystore rindemas-upload-v2.jks -alias rindemas -file upload_certificate.pem
keytool -list -v -keystore rindemas-upload-v2.jks -alias rindemas
```
Anota las huellas **SHA1** y **SHA256** que imprime el segundo comando (sin los `:` y en minúsculas para CI).

### 4. Solicitar el restablecimiento en Google Play Console
1. Abre **Google Play Console → Rinde Más → Probar y publicar → Configuración → Integridad de la app → Firma de apps de Google Play**.
2. Pulsa **Solicitar el restablecimiento de la clave de subida**.
3. Motivo: *Posible exposición de la clave anterior*.
4. Adjunta `upload_certificate.pem` y envía la solicitud.
5. Anota la **fecha y hora exacta (UTC)** que Google Play te enviará por correo (~48 horas después).

### 5. (Opcional, seguro de adelantar hoy) Agregar la nueva SHA-1 en Firebase
Puedes agregar la huella nueva en **Firebase Console → `gastoscan-ai` → Configuración del proyecto → Tus apps** (`com.cesarluis.rindemas` y `com.cesarluis.rindemas.dev`) desde hoy sin romper nada. **No borres todavía la vieja** hasta completar la Fase 2.

---

## Fase 2: Ejecutar DESPUÉS de la hora UTC que confirme Google Play

> [!WARNING]
> No actualices secretos de GitHub ni guardas de `build_apk.yml` antes de la hora UTC indicada por Google Play. Si los cambias antes, los AAB compilados serán rechazados por Play Console hasta esa fecha. Además, ambos cambios (secretos + guardas) deben ir juntos para que CI no falle en la línea 77 o 245.

### 1. Limpiar huellas en Firebase y regenerar `google-services.json`
1. En **Firebase Console → `gastoscan-ai` → Configuración del proyecto → Tus apps**:
   - En `com.cesarluis.rindemas`: confirma la nueva SHA-1 + la de **Play App Signing** (`9141d49860603b0d60723eaf6433cb6bbc164500`), y **elimina la SHA-1 vieja** (`d3850d17340bee8de4161db8faddd5121f020d10`).
   - En `com.cesarluis.rindemas.dev`: confirma la nueva SHA-1 y **elimina la SHA-1 vieja**.
   - Revisa la app legacy `com.gastoscan.ai` y elimina la SHA-1 vieja si ya no se usa.
2. Descarga el nuevo `google-services.json` desde Firebase Console y reemplaza `android/app/google-services.json` en el repositorio.

### 2. Convertir el nuevo keystore a Base64 y actualizar los 4 secretos en GitHub
```powershell
[Convert]::ToBase64String([IO.File]::ReadAllBytes("C:\Users\cesar\keystores-privados\rindemas-upload-v2.jks")) | Set-Clipboard
```
En **GitHub → Settings → Secrets and variables → Actions**, actualiza los **4 secretos**:
- `ANDROID_KEYSTORE_BASE64` (pega el Base64 del portapapeles)
- `ANDROID_KEYSTORE_PASSWORD` (nueva contraseña del keystore)
- `ANDROID_KEY_PASSWORD` (nueva contraseña de la clave)
- `ANDROID_KEY_ALIAS` (`rindemas`)

### 3. Actualizar guardas SHA en `.github/workflows/build_apk.yml` y documentación
Me pasas las huellas nuevas (SHA-1 y SHA-256) junto con el nuevo `android/app/google-services.json` y yo actualizo en un solo commit:
- `.github/workflows/build_apk.yml` (líneas ~77 y ~245; opcionalmente moviéndolas a GitHub Variables `ANDROID_EXPECTED_SHA1` / `ANDROID_EXPECTED_SHA256`).
- `docs/DOC_CONFIGURACION_GOOGLE_SIGNIN.md`.
- `.agents/rules/ci-distribucion.md`.
- `ROADMAP.md` y `MEMORY.md`.

### 4. Validación final y cierre de seguridad
1. Confirmar `build_apk.yml` en verde tras el push.
2. Subir el `app-release-aab` a una pista de **Prueba interna** en Play Console (no Producción) para confirmar que Google Play acepta la nueva firma.
3. Desinstalar `Rinde Más Dev` anterior en el teléfono, instalar el nuevo `rindemas-dev-apk` y verificar **Google Sign-In** (sin Error 10).
4. Eliminar copias locales viejas de `rindemas.jks` y devolver el repositorio GitHub a **Privado**.
