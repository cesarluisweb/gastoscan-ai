---
name: preview-ui-html
description: >-
  Genera una vista previa HTML interactiva a escala móvil (360 dp y 390 dp) con los tokens reales
  de AppColors antes de implementar cambios visuales en Flutter y compilar en GitHub Actions CI.
  Usar ante rediseños de pantallas, hojas inferiores, tarjetas, modales o formularios.
---

# Vista Previa UI en HTML Pre-CI (Rinde Más)

Como el entorno local no tiene Flutter SDK, valida los cambios visuales en HTML interactivo antes
de editar Dart o lanzar un build en GitHub Actions.

## Cuándo activar
- Rediseños de pantallas, `BottomSheet`, diálogos, tarjetas o barras de navegación.
- Cualquier ajuste visual donde importe el espaciado, el contraste o el corte de texto en `360 dp`.
- Omitir en cambios puramente lógicos, correcciones de copy triviales o pruebas unitarias.

## Procedimiento paso a paso

1. **Leer fuentes visuales reales:**
   - Consulta `DESIGN.md` y `lib/core/constants/app_colors.dart` para usar los valores hexadecimales exactos.
   - Revisa el widget Dart actual (y componentes de referencia, p. ej. `more_tools_grid.dart`) antes de preguntar decisiones ya resueltas en el código.
2. **Resolver decisiones abiertas antes de dibujar:**
   - Si hay ambigüedades de diseño, haz preguntas cortas una a la vez con una opción recomendada clara.
3. **Construir la vista previa HTML (`generative_ui`):**
   - Lee la skill integrada `generative_ui` para cumplir el formato y las reglas de tamaño.
   - Guarda un `.html` autocontenido en el directorio de artefactos (`UserFacing: true`, `RequestFeedback: false`).
   - **CSP del visor de artefactos (Tailwind único permitido):** Prohibido incluir `cdn.tailwindcss.com`, Google Fonts u otros CDNs externos (el visor los bloquea por CSP y rompe los estilos). Usar exclusivamente `<script src="https://www.gstatic.com/antigravity/web/dev/tailwindcss.min.js"></script>` y tokens semánticos (`--background`, `--card`, `--foreground`) en el marco exterior del simulador.
   - **Animaciones de borde compatibles:** Para bordes degradados giratorios (`conic-gradient`), usar pseudo-elemento `::before` con `transform: rotate(...)` dentro de `overflow: hidden` y respetar `@media (prefers-reduced-motion: reduce)` en lugar de depender de `@property`.
   - Incluye siempre:
     - **Selector de ancho `360 dp` / `390 dp`** para verificar que títulos y subtítulos no desborden ni se corten en pantallas estrechas.
     - **Contexto de `MainScreen` en barras inferiores:** Cuando la maqueta diseñe una barra inferior o compositor dentro de una pantalla hija de `MainScreen` (ej. `ChatScreen`), incluir debajo la `BottomAppBar` (`65 dp`) con el botón `+` central (`56×56`, sobresaliendo `14 dp`) para validar holgura y zonas táctiles en `360 dp`.
     - **Panel Web (`panel.astro`):** Cuando la maqueta sea para la web, incluir selector de ancho `Escritorio (1160–1180 px)` además de `390 dp` y `360 dp` (verificando tanto dashboard como login/header en móvil). Respetar siempre la metáfora de batería, los colores propios de categoría y la iconografía real de la app Flutter antes de editar `panel.astro`.
     - **Tokens exactos de `AppColors`** (`#F9FAFB`, `#FFFFFF`, `#FEF08A`, `#FACC15`, `#111827`, `#6B7280`, `#9CA3AF`, `#E5E7EB`, etc.) sobre contexto real de la app.
     - **Interactividad básica** (abrir/cerrar modal, tocar opciones o estados relevantes) para evaluar ergonomía. En maquetas con campos de texto, escuchar `input`, `keyup` y `compositionupdate`, usar `pointerdown` (`preventDefault()`) en chips/botones auxiliares para no robar el foco del teclado móvil, y ofrecer atajos de prueba rápida si aplica.
     - **Selecciones interactivas y portapapeles:** El agente no ve el estado en vivo del iframe y el sandbox bloquea `navigator.clipboard.writeText()`. Si la maqueta permite que César personalice opciones (ej. colores o variantes), incluir siempre un botón `Copiar selección` respaldado por un `<textarea readonly>` visible y auto-seleccionado (`output.select()`) para `Ctrl+C`. Cuando solo se ajusten colores, ofrecer recuadros grandes editables (`<input type="color">`) sin chasis completo.
     - **Fidelidad a pantallas existentes:** Cuando una acción reutilice una pantalla ya existente de la app (ej. `ReviewExpenseScreen`), mostrar e indicar explícitamente la transición hacia esa pantalla existente antes del estado final (`SnackBar`), sin saltarse el paso ni sugerir un diálogo o pantalla nueva innecesaria. Si una pestaña solo ilustra un bloque nuevo dentro de una pantalla compleja existente, rotularla explícitamente como *"Pantalla actual (`NombrePantalla`) — solo se añade el bloque resaltado"* para que no se interprete como un rediseño completo.
   - **Ubicación:**
     - Componente compacto (`<= 450 px`, p. ej. `BottomSheet` o tarjeta): incrustar en línea con `<agent-embed>`.
     - Pantalla completa (`> 450 px`): entregar como artefacto independiente en el panel lateral.
4. **Esperar aprobación de César:**
   - No edites archivos `.dart` ni hagas `git push` hasta que César apruebe la maqueta o indique los ajustes finales.
5. **Implementar 1:1 en Flutter y validar en CI:**
   - Traduce medidas, radios, colores e iconos con fidelidad exacta a Dart.
   - Retira siempre los rótulos y marcos auxiliares del simulador (ej. etiquetas *"NUEVO · ..."* o anillos de resaltado): la traducción a Dart debe renderizar únicamente el componente limpio de producción.
   - Actualiza los widget tests afectados y verifica con `scripts/wait_ci.ps1`.
