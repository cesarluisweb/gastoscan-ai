# Plan de Implementación: UX-17 — Compartir Rinde Más por WhatsApp

- **Estado:** Completada ✅ (19/12/2026; CI verde: APK build `765` run `50523147294`, Web build `50` run `50523147157`, Reglas build `17` run `50523147086`, SHA `3d38810`).
- **Dependencias nuevas:** Ninguna (`share_plus: ^13.3.0` y `url_launcher: ^6.3.0` ya existen en `pubspec.yaml`; web usa enlaces estándar `wa.me` / Web Share API).
- **Superficies cubiertas:** App móvil Flutter (`MoreScreen`), Panel Web (`landing/src/pages/panel.astro`) y Landing Page (`landing/src/pages/index.astro`).

---

## 1. Estrategia Técnica

### A. URL a compartir
- Centralizar en una sola constante (`AppConstants.shareAppUrl` y `AppConstants.shareAppMessage`) para mantener consistencia y facilitar cambios futuros.
- Al aprobarse Producción en Google Play, definir si el mensaje apunta directo a `https://play.google.com/store/apps/details?id=com.cesarluis.rindemas` o a `https://rindemas.cesarluis.com` (que sirve también para usuarios de iPhone/PC y enlaza directo a Play Store).

### B. Requisito previo en la Landing: Open Graph
Antes de activar el botón de compartir, añadir meta tags Open Graph en `landing/src/pages/index.astro` (`<head>`):
- `og:title`, `og:description`, `og:image` (URL absoluta `https://rindemas.cesarluis.com/...`), `og:url`, `og:type` y `twitter:card`.
- Garantiza que el enlace compartido muestre tarjeta con vista previa e imagen en WhatsApp.

### C. Mecanismo por plataforma

| Superficie | Mecanismo | Fallback / Resiliencia |
|---|---|---|
| **App Flutter** | **Opción 1 (1 toque a WhatsApp):** `launchUrl` a `https://wa.me/?text=<mensaje>` (`LaunchMode.externalApplication`).<br>**Opción 2 (selector nativo):** `SharePlus.instance.share(ShareParams(text: ..., subject: ...))` (API de `share_plus` v13). | En Opción 1: si WhatsApp no está instalado o falla `launchUrl`, fallback automático a `SharePlus.instance.share(...)`. Siempre usar `try/catch` con `debugPrint` y `SnackBar` amable (nunca `catch (_) {}` silencioso). |
| **Panel Web y Landing** | Enlace/botón con `https://wa.me/?text=<mensaje>` (`target="_blank" rel="noopener noreferrer"`). En móvil abre la app de WhatsApp; en PC abre WhatsApp Web/Desktop. | Opcional: botón secundario "Copiar enlace" (mismo patrón que `copyPagoMovil` en `index.astro`) útil en PC sin WhatsApp Web. |

### D. Microcopy sugerido
Alineado con `.agents/rules/marca-terminologia.md` (nombre oficial **Rinde Más**, término **facturas**, sin términos prohibidos):

> *"Te comparto Rinde Más, la app gratis que uso para controlar mis gastos en bolívares y dólares a tasa BCV (hasta escanea facturas con foto). Pruébala aquí: [ENLACE]"*

---

## 2. Ubicaciones Definidas por Superficie

### 📱 1. App móvil Flutter (`lib/ui/screens/more_screen.dart`)
- **Dónde sí:** Primer nivel de `MoreScreen` (1 toque), ya sea como:
  - Primera fila dentro de `_buildMasterSettingsCard`, o
  - Tarjeta compacta destacada entre `MoreToolsGrid` y `_buildMasterSettingsCard`.
  - Título: *"Recomienda Rinde Más"* (o *"Compartir Rinde Más"*).
  - Subtítulo: *"Envíala por WhatsApp a tu familia o amigos"*.
- **Por qué aquí:** Evita esconderla a 2 toques dentro de `_mostrarHojaSoporte`, mantiene intacta la simetría 2×2 de `MoreToolsGrid` y no recarga el `DashboardScreen`.
- **Dónde NO:** Ni en `DashboardScreen` ni en el menú `+` central (`MainScreen.showAddMenu`).
- **Nota de UI:** Si se elige tarjeta nueva destacada, generar primero vista previa HTML móvil (`360/390 dp`, skill `preview-ui-html`) antes de editar Dart.

### 🖥️ 2. Panel Web (`landing/src/pages/panel.astro`)
- **Ubicación principal:** Botón discreto en el `<header>` sticky, a la izquierda de `Web principal` (ícono + texto `Compartir` en `sm+`; solo ícono en móvil `< sm`). Visible tanto antes como después de iniciar sesión.
- **Ubicación complementaria opcional:** Pie sutil al final de `<main>` (debajo de las columnas de Categorías y Facturas) con *"¿Te ayuda Rinde Más? Compártela por WhatsApp"*.

### 🌐 3. Landing Page (`landing/src/pages/index.astro`)
- **Ubicación principal:** Franja compacta al cierre de la sección `#descargar`, debajo de las dos tarjetas (*Canal de WhatsApp* y *Google Play Store*):
  - Copy: *"¿Conoces a alguien que siempre se pregunta en qué se le fue la quincena?"* + botón outline *"Compartir por WhatsApp"*.
- **Ubicación secundaria:** Enlace discreto *"Compartir por WhatsApp"* en el `<footer>` junto a *Política de Privacidad* y *Términos del Servicio*.
- **Dónde NO:** Ni en el Hero ni como botón flotante permanente en pantalla.

---

## 3. Decisiones Aplicadas (19/12/2026)
1. **En la app:** Primera fila (`more_group_share`, *"Recomienda Rinde Más"*) dentro de `_buildMasterSettingsCard` en `lib/ui/screens/more_screen.dart`.
2. **Acción en la app:** Directo a WhatsApp (`wa.me`) con fallback automático a la hoja nativa (`SharePlus`) y `SnackBar` amable si ambos fallan.
3. **URL final en el mensaje:** Enlace directo a Google Play Store (`https://play.google.com/store/apps/details?id=com.cesarluis.rindemas`) centralizado en `AppConstants.playStoreUrl` / `AppConstants.shareAppUrl`.
4. **Tests:** 3 pruebas de widget añadidas en `test/screens/more_screen_test.dart` inyectando `urlLauncher` y `nativeSharer`.
