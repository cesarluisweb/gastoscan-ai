# Sistema de Diseño UI y Guía de Estilos (Rinde Más)

Este documento es la **fuente de verdad oficial y estricta** para todos los componentes visuales, tipografía, paleta de colores, reglas de contraste y patrones de interacción de la aplicación **Rinde Más**.

---

## 1. Paleta de Colores Oficial (`AppColors`)

Los colores de la aplicación están definidos en `lib/core/constants/app_colors.dart`. Su uso no es arbitrario y debe seguir esta asignación:

| Token | Valor Hex | Rol y Uso Exclusivo |
| :--- | :--- | :--- |
| `AppColors.background` | `#F9FAFB` | Fondo general de pantallas (gris súper claro). |
| `AppColors.surface` / `card` | `#FFFFFF` | Fondo de tarjetas, hojas modales y diálogos. |
| `AppColors.cardLighter` | `#F3F4F6` | Contenedores secundarios, chips inactivos y campos. |
| `AppColors.primary` | `#FBF18F` | Amarillo pastel de acento (Asistente IA, botones principales, burbujas chat). |
| `AppColors.primaryLight` | `#FEF08A` | Amarillo claro para badges y estados suaves. |
| `AppColors.primaryDark` | `#FACC15` | Amarillo de alto impacto para **iconos**, bordes activos y contenedores gráficos. |
| `AppColors.secondary` | `#0F172A` | Azul medianoche / pizarra oscura para textos de alto contraste y botones oscuros. |
| `AppColors.textPrimary` | `#111827` | Negro / gris carbón para títulos, montos y textos de máxima legibilidad. |
| `AppColors.textSecondary` | `#6B7280` | Gris medio para subtítulos, etiquetas secundarias y metadatos. |
| `AppColors.textMuted` | `#9CA3AF` | Gris claro para placeholders, divisores sutiles y timestamps pasivos. |
| `AppColors.border` | `#E5E7EB` | Bordes de tarjetas, campos e inputs. |
| `AppColors.error` | `#EF4444` | Alertas de presupuesto excedido, errores y acciones destructivas. |
| `AppColors.trackNeutral` | `#E2E8F0` | Carril gris base del tanque de presupuesto (Slate 200). |
| `AppColors.trackBorder` | `#CBD5E1` | Borde interior sutil (1dp) del carril de presupuesto (Slate 300). |
| `AppColors.savingsReserve` | `#065F46` | Reserva protegida de ahorro en el tanque de presupuesto (Emerald 800). |
| `AppColors.textSpent` | `#475569` | Monto de contexto "Gastado" sobre la barra de presupuesto (Slate 600). |

### 1.1 Paleta Oficial de Categorías (App + Panel Web)

Las 10 categorías canónicas de `AppConstants.categorias` usan tonos serenos de saturación moderada, sincronizados 1:1 entre `AppColors.categoryColors` (`lib/core/constants/app_colors.dart`) y `CATEGORIA_BAR_COLORS` (`landing/src/pages/panel.astro`). **Prohibido** asignar a categorías tonos del semáforo financiero (`#EF4444` / `#DC2626` / `#E11D48` rojo, `#D97706` ámbar de precaución, `#F97316` naranja alerta) o el amarillo de marca (`#FACC15`).

| Categoría | Hex Oficial |
| :--- | :--- |
| Alimentación | `#19766B` |
| Salud | `#0284C7` |
| Higiene | `#2EB1C2` |
| Educación | `#5456C0` |
| Hogar | `#6A994E` |
| Servicios | `#816EB9` |
| Transporte | `#A18C5E` |
| Ropa | `#D2708D` |
| Entretenimiento | `#DD765A` |
| Otros | `#78716C` |

---

## 2. Reglas de Contraste Estricto y Jerarquía Cromática

### 2.1 Fondo Amarillo -> Texto SIEMPRE Negro
Cualquier widget con fondo amarillo (`AppColors.primary`, `AppColors.primaryLight` o `AppColors.primaryDark`) **TIENE TERMINANTEMENTE PROHIBIDO USAR TEXTO BLANCO**.
- El texto debe ser explícitamente `Colors.black` o `AppColors.textPrimary`.
- **Aplica sin excepción a:**
  - `SnackBar` con fondo amarillo.
  - `Badge` e insignias numéricas (`Badge.count`).
  - Botones (`ElevatedButton` principal).
  - Chips de filtro seleccionados.
  - Avatares con iniciales (`CircleAvatar`).
  - Banners de notificación y procesamiento.

### 2.2 Fondo Blanco/Claro -> Texto Negro o Gris (NUNCA Amarillo)
Sobre fondos blancos o claros (`AppColors.card`, `AppColors.surface`, `AppColors.background`), **NINGÚN TEXTO PUEDE SER AMARILLO**. El amarillo sobre fondo claro carece de contraste y es ilegible.
- **Negro (`AppColors.textPrimary`):** 
  - Títulos y encabezados.
  - Montos principales de compras y balances.
  - Textos de botones planos (`TextButton`), enlaces interactivos (ej. *"Gestionar"*, *"Ver comprobante"*).
  - Nombres principales de ítems o comercios.
- **Gris (`AppColors.textSecondary` o `AppColors.textMuted`):**
  - Categorías de ítems dentro de listas o desgloses (`it.categoria`).
  - Fechas, horas, tasas de cambio informativas y notas secundarias.
  - Mensajes de ayuda (`helperText`) y estados complementarios.

### 2.2.1 Cursor de Texto (`cursorColor` y `textSelectionTheme`)
- Sobre fondos blancos o claros (`AppColors.card`, `AppColors.surface`, campos de texto), el cursor titilante `|` **DEBE SER SIEMPRE NEGRO** (`AppColors.textPrimary` o `Colors.black`).
- Queda terminantemente prohibido el cursor amarillo en campos de texto (evita la herencia automática del `primary` de Material 3). Se configura globalmente en `ThemeData.textSelectionTheme`:
  ```dart
  textSelectionTheme: const TextSelectionThemeData(
    cursorColor: AppColors.textPrimary,
    selectionColor: Color(0x33FFE600),
    selectionHandleColor: AppColors.primaryDark,
  ),
  ```

### 2.2.2 Selector de Fecha (`DatePickerDialog` y `datePickerTheme`)
- En el calendario mensual de selección de fecha (`DatePickerThemeData`), el número del día actual (`todayForegroundColor`) **DEBE SER SIEMPRE NEGRO** (`Colors.black`).
- Queda prohibido el número amarillo sobre fondo blanco o fondos claros por falta de contraste.
- El círculo del día actual debe tener **relleno amarillo suave** (`AppColors.primaryLight` cuando no está seleccionado, y `AppColors.primary` cuando está seleccionado) con borde definido `AppColors.primaryDark` (ancho 1.5px), garantizando visibilidad inmediata y contraste 100% accesible.

### 2.3 Uso Exclusivo del Amarillo
El color amarillo (`AppColors.primaryDark` preferiblemente) queda reservado de forma estricta y exclusiva para:
1. **Iconos:** Símbolos visuales al inicio de tarjetas o botones (`prefixIcon`, `leading`).
2. **Contenedores de fondo:** Cajas de acento o badges gráficos (con texto explícito en negro).
3. **Bordes activos de campos:** Indicador de selección o foco en inputs (`TextField.focusedBorder`), **NUNCA en el contenedor o tarjeta exterior que envuelve la fila** (el contenedor debe mantener `AppColors.border`).
4. **Iconos Temáticos de Ahorro:** El icono de cochino (`Icons.savings_outlined`) en metas y tarjetas de balance debe ser explícitamente `AppColors.primaryDark` (amarillo marca de alto contraste en fondo blanco), nunca marrón ni ámbar tostado.

### 2.4 Tarjetas de Borrador y Estados Pendientes de Validación (IA)
Para componentes que representen compras o facturas no confirmadas (`PendingExpenseCard`):
1. **Fondo y Superficie:** Prohibido usar fondos amarillos planos intensos ni tonos marrones en la tarjeta completa. En cola de borradores (`PendingExpenseCard`) usar marfil suave (`#FFFDF5`, borde `#FEF08A`); en tarjetas interactivas dentro del chat (`ChatExpenseActionCard`) usar superficie neutra (`AppColors.background` `#F9FAFB`, borde `AppColors.border` `#E5E7EB`) o tinte rojo suave (`#FFFBFB`, borde `AppColors.errorBorder`) en borrados.
2. **Contraste de Estado (Prohibido Marrón):** Prohibido usar tonos marrones o ámbar oscuro (`#92400E`, `#78350F`) en badges o avisos de IA. Los badges de propuesta/selección DEBEN usar amarillo de marca (`AppColors.primaryLight` `#FEF08A`, borde `AppColors.primaryDark` `#FACC15`) con texto negro (`AppColors.textPrimary` `#111827`). Los avisos destructivos o de gasto desactualizado DEBEN usar rojo (`AppColors.errorTint` `#FEE2E2` + `AppColors.errorStrong` `#DC2626`), y los estados aplicados verde (`#D1FAE5` + `AppColors.savingsReserve` `#065F46`).
3. **Acción Faltante:** Si la factura carece de monto detectado, mostrar un botón interactivo de acción directa con fondo amarillo de marca y texto negro explícito (`Por revisar →`).
4. **Densidad y Ergonomía:** Mantener padding vertical compacto ($\le 12\text{dp}$, idealmente $11\text{dp}$) y márgenes entre 8dp y 10dp para permitir visualizar múltiples elementos sin scroll excesivo.

---

## 3. Patrones de Código Dart Recomendados

### 3.1 `Badge.count` (Insignias numéricas)
```dart
Badge.count(
  count: badgeCount,
  backgroundColor: AppColors.primaryDark,
  textColor: Colors.black, // OBLIGATORIO: Negro sobre amarillo
  child: iconWidget,
)
```

### 3.2 `SnackBar` con Fondo de Acento
```dart
ScaffoldMessenger.of(context).showSnackBar(
  const SnackBar(
    content: Text(
      'Gasto registrado con éxito',
      style: TextStyle(color: Colors.black), // OBLIGATORIO: Negro explícito
    ),
    backgroundColor: AppColors.primaryDark, // o AppColors.primary
    duration: Duration(seconds: 2),
  ),
);
```

Si requiere acción (ej. `Deshacer`), mantener la barra fija sin `SnackBarAction` y colocar un `InkWell` discreto (`Icons.undo_rounded` `15 dp` + texto `12 sp` en `Colors.black87`) dentro de `content` (`Row` con `Expanded` para el mensaje).

### 3.3 Botón de Acción Principal (`ElevatedButton`)
```dart
ElevatedButton(
  style: ElevatedButton.styleFrom(
    backgroundColor: AppColors.primary,
    foregroundColor: Colors.black, // OBLIGATORIO: Texto e icono negros
    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 14),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    elevation: 0,
  ),
  onPressed: _onAction,
  child: const Text('Guardar Factura', style: TextStyle(fontWeight: FontWeight.bold)),
)
```

### 3.4 Enlace o Botón de Texto en Tarjeta Blanca (`TextButton`)
```dart
TextButton(
  onPressed: () => _gestionar(),
  child: const Text(
    'Gestionar',
    style: TextStyle(
      color: AppColors.textPrimary, // OBLIGATORIO: Negro sobre tarjeta blanca
      fontSize: 13,
      fontWeight: FontWeight.bold,
    ),
  ),
)
```

### 3.5 Desglose de Ítems en Tarjeta de Gasto
```dart
Row(
  children: [
    Expanded(
      flex: 3,
      child: Text(
        '${it.cantidad}x ${it.descripcion}',
        style: const TextStyle(color: AppColors.textPrimary, fontSize: 13),
        overflow: TextOverflow.ellipsis,
      ),
    ),
    Expanded(
      flex: 2,
      child: Text(
        it.categoria,
        style: const TextStyle(color: AppColors.textSecondary, fontSize: 11, fontWeight: FontWeight.w600), // Gris
        overflow: TextOverflow.ellipsis,
      ),
    ),
    Text(
      itemPriceText,
      style: const TextStyle(color: AppColors.textSecondary, fontSize: 13),
    ),
  ],
)
```

### 3.6 Resaltado de Coincidencias de Búsqueda (Search Highlighting)
Al buscar dentro de listas densas de ítems o desgloses de compras:
1. **Fragmento de texto coincidente:** Usar `TextSpan` con `backgroundColor: AppColors.primaryLight`, `color: AppColors.textPrimary` (negro explícito), `fontWeight: FontWeight.bold` y subrayado `TextDecoration.underline` con `decorationColor: AppColors.textPrimary` (grosor 2.0px). Prohibido texto blanco o amarillo sobre fondo claro.
2. **Contenedor de la fila coincidente:** Envolver la fila en un contenedor con fondo suave (`AppColors.primaryLight.withValues(alpha: 0.35)`), radio de 8px y borde amarillo definido (`AppColors.primaryDark.withValues(alpha: 0.65)`, 1px).

### 3.7 Diálogos de Confirmación (`AlertDialog`)
En cualquier modal de decisión o confirmación sobre fondo blanco/claro:
- **Acción Neutral / Cancelar ("Cancelar", "Volver", "Más tarde"):** Texto gris obligatorio (`AppColors.textSecondary`). Prohibido usar amarillo o dejarlo sin estilo.
- **Acción Destructiva ("Eliminar", "Descartar"):** Texto rojo explícito (`AppColors.error`).
- **Acción Principal Afirmativa ("Guardar", "Confirmar"):** `ElevatedButton` amarillo (`AppColors.primary`) con texto negro (`AppColors.textPrimary` o `Colors.black`).

```dart
AlertDialog(
  backgroundColor: AppColors.card,
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
  title: const Text('Descartar cambios', style: TextStyle(color: AppColors.textPrimary)),
  content: const Text('¿Deseas descartar el formulario?', style: TextStyle(color: AppColors.textSecondary)),
  actions: [
    TextButton(
      onPressed: () => Navigator.pop(ctx, false),
      child: const Text('Cancelar', style: TextStyle(color: AppColors.textSecondary)),
    ),
    TextButton(
      onPressed: () => Navigator.pop(ctx, true),
      child: const Text('Descartar', style: TextStyle(color: AppColors.error)),
    ),
  ],
)
```

---

## 4. Reglas de Maquetación y Componentes UI

1. **Prevención de `RenderFlex overflow` en Filas (`Row`):**
   - Siempre que un `Row` combine un `Icon` y un widget `Text` descriptivo o título, envolver el `Text` en `Expanded` (o `Flexible`). Previene desbordamientos en teléfonos estrechos o con fuentes grandes del sistema.
2. **Botón Único en Listas Dinámicas:**
   - En formularios con listas desplazables de ítems (como productos de una compra), **no duplicar** botones de agregar arriba y abajo. Usar un único botón de ancho completo al final de la lista para respetar el flujo natural de scroll.
3. **Contenedores para `ListTile` (Flutter 3.24+):**
   - NUNCA envolver `ListTile` o `SwitchListTile` en `Container(decoration: BoxDecoration(...))`. Usar siempre widget `Material` con `shape: RoundedRectangleBorder(...)` y `clipBehavior: Clip.antiAlias` para evitar excepciones de renderizado de tinta.
4. **Banners Concurrentes No Excluyentes:**
   - Si existen múltiples tareas en segundo plano (OCR en curso, ítems pendientes de revisión, alertas), apilar verticalmente en `Column` compacto, nunca con `if / else if` que oculte tareas activas.
5. **Reutilización y Homologación de Componentes Transversales:**
   - Cualquier control interactivo o componente visual compartido por más de una pantalla (ej. `MonthSelectorBar`, filtros, selectores de fecha) DEBE residir como widget modular reutilizable en `lib/ui/widgets/`. Queda prohibido duplicar árboles de widgets equivalentes entre pantallas.
   - Estos componentes comunes compartidos entre pantallas de primer nivel (Inicio, Gastos, Análisis, Comprobantes) DEBEN ubicarse directamente sobre el fondo de la pantalla (`AppColors.background`), sin envoltorios redundantes (`Container(color: AppColors.surface)`) ni bordes locales que generen franjas inconsistentes.
6. **Ergonomía y Anti-Redundancia en Visores de Pantalla Completa (Modales Multimedia):**
   - **Acciones Principales al Alcance del Pulgar:** En visores a pantalla completa (`ReceiptViewerDialog` o modales multimedia), las acciones primarias, de edición o destructivas («Ver o editar gasto», «Eliminar foto») DEBEN ubicarse en una barra inferior fija (`bottomNavigationBar`).
   - **Barra Superior Limpia y Despejada:** El `AppBar` se reserva exclusivamente para el botón de cerrar (`X`), título del comercio, fecha/monto y, a lo sumo, una única acción de salida (`Compartir`). Queda prohibido duplicar en el `AppBar` acciones que ya están presentes abajo, evitando saturación visual y el truncamiento del título.
   - **Cero Acciones Superfluas en Archivos Locales:** Prohibido incluir botones como "Descargar" o "Guardar en galería" para imágenes o documentos que ya se encuentran almacenados localmente en el teléfono.
7. **Ergonomía de Barras Inferiores y Teclado Virtual en Formularios Extensos (`ReviewExpenseScreen`):**
   - **Barra Anclada con Teclado Cerrado:** En formularios ricos y extensos (como `ReviewExpenseScreen`), cuando el teclado virtual está cerrado (`viewInsets.bottom == 0`), la barra inferior (`bottomNavigationBar`) que contiene el total acumulado y los botones primarios («Guardar Gasto», «Guardar y revisar siguiente») se mantiene fija en el borde físico inferior de la pantalla.
   - **Anti-Patrón Evitado (Preservación del Viewport):** Prohibido desplazar la barra fija completa (~120–165 dp) de forma permanente por encima del teclado. La suma de `AppBar`, teclado virtual (~300 dp) y barra inferior fija reduce el espacio visible del formulario a menos de 200 dp en pantallas estándar (360–390 dp), provocando asfixia visual y micro-scrolls forzados.
   - **Guardado al Final del Scroll con Teclado Abierto:** Cuando el teclado suave está desplegado (`viewInsets.bottom > 0`), el `bottomNavigationBar` fijo se suprime y el bloque de resumen y botón de guardado (`inline_keyboard_save_section`) se inserta al final del `ListView` del formulario. Así se preserva el 100% del viewport mientras se editan campos superiores y, si el usuario hace scroll hasta el final con el teclado abierto, puede guardar directamente sin necesidad de cerrar primero el teclado.
8. **Orientación de Pantalla Exclusivamente Vertical (`portraitUp`):**
   - La app móvil bloquea su orientación en vertical (`DeviceOrientation.portraitUp`) en `main()`.
   - **Justificación de diseño:** Rinde Más está concebida para uso rápido a una mano en comercios y cajas. El modo apaisado reduce la altura visible a menos de 300 dp con el teclado activo, quebrando modales, selectores y el flujo de captura OCR de comprobantes.
9. **Tarjetas de Ítems en Formularios de Gastos (`ReviewExpenseScreen`):**
   - **Figura-Fondo y Proximidad 1:2:** Cada ítem se envuelve en `Card` con fondo `AppColors.cardLighter` (`#F3F4F6`) sin borde exterior (`side: BorderSide.none`) y separación vertical de `16 dp` (`margin: vertical 8`). Los campos internos conservan fondo blanco (`AppColors.surface`), borde `AppColors.border`, radio `10 dp` y separación interna de `8 dp`.
   - **Contraste sobre Gris:** Las etiquetas de campo y rótulos secundarios sobre `#F3F4F6` deben usar `#4B5563` (en lugar de `#6B7280`) para mantener contraste WCAG AA (`>= 4.5:1`).
   - **Consistencia Geométrica:** Todos los campos editables del ítem (`Concepto`, `Cant.`, `Precio`, `Categoría`) comparten el mismo borde `OutlineInputBorder` de `10 dp` y etiqueta flotante. Prohibido mezclar selectores en forma de pastilla (`borderRadius >= 16`) junto a cajas rectangulares dentro del mismo ítem.
   - **Jerarquía y Seguridad:** Concepto en `15 sp` `FontWeight.w600`, monto total del ítem en `17 sp` negrita con `FontFeature.tabularFigures()`, y eliminación siempre protegida con `SnackBar` de `Deshacer` (5 s, sin `SnackBarAction`, conforme a §3.2).
   - **Mini-selectores secundarios dentro del ítem (ej. alícuota fiscal `G · 16% ▾`):** Replican el lenguaje de los campos del formulario: fondo blanco (`AppColors.surface`), borde gris (`AppColors.border`, `1 dp`), `BorderRadius.circular(10)`, texto negro (`AppColors.textPrimary`) e indicador `▾` de interactividad. Prohibido usar `StadiumBorder` o tonos marrones/vinotinto fuera de `AppColors` (`#78350F`, `#92400E`).
   - **Controles reversibles sin desaparecer:** Si el usuario cambia a mano un estado secundario en una tarjeta (p. ej. pasar un artículo gravado a `Exento`), nunca ocultar el control bajo su dedo: conservar un indicador discreto (`Exento ▾`) solo en los ítems modificados manualmente y ofrecer `SnackBar` con `Deshacer` (4 s).
   - **Separadores y botón de agregar:** Separar tarjetas de artículos con `Divider(height: 12, thickness: 1, color: AppColors.border)`, el bloque de resumen fiscal con `Divider(height: 16)` y el botón `Agregar otro artículo` con `Divider(height: 24)`. El botón `Agregar otro artículo` usa fondo blanco (`AppColors.surface`), borde amarillo (`AppColors.primaryDark`, `1.5 dp`), texto negro e ícono `+` amarillo (`AppColors.primaryDark`).
10. **Contenedor de Icono de Marca (Herramientas, Menús y Botones de Acción):**
    - Usar caja cuadrada con esquinas redondeadas sobre fondo `AppColors.primaryLight` (`#FEF08A`, o al 65 % en filas de `Más`), borde de `1 dp` en `AppColors.primaryDark` (`#FACC15`) e icono de línea fina (*outlined*) en `AppColors.textPrimary` (`#111827`).
    - **Escala según contexto:**
      - `28×28` (radio `8`, icono `16`): filas en tarjetas del hub de `Más` (`Recomienda Rinde Más`, `Preferencias y datos`, `Soporte y comunidad`, `Sobre Rinde Más`), más compactas que las herramientas.
      - `32×32` (radio `10`, icono `18`): tarjetas compactas de grilla (`MoreToolsGrid`) y cabeceras de hojas de herramientas (`VoiceExpenseSheet`).
      - `34×34` (radio `10`, icono `18`): filas dentro de hojas inferiores de configuración (`Preferencias y datos`, `Soporte y comunidad`, `Sobre Rinde Más`), con altura uniforme (`minHeight: 76`) y divisores `Divider(height: 1)`.
      - `40×40` (radio `12`, icono `20`): filas de menú de acción principal (`MainScreen.showAddMenu`).
      - `48×48` (radio `12`, fondo `AppColors.primary`, borde `AppColors.primaryDark`, icono `Icons.add_rounded` de `24` en `AppColors.textPrimary`): botón `+` junto a campos de texto (ej. `ShoppingListScreen`). Prohibido `Icons.add_circle` (cruz blanca sobre amarillo).
    - **Encabezados de tarjetas informativas:** omitir íconos decorativos junto al título (ej. `Tasas de Cambio` en `MoreRatesCard`).
11. **Anatomía de Menús en Hoja Inferior (`showModalBottomSheet`):**
    - Esquinas superiores redondeadas en `24 dp` y barrita superior centrada (`40×4`, `AppColors.border`, radio `2`) como indicador de cierre por arrastre.
    - Omitir el botón `X` en menús de selección rápida para que el título respire en una sola línea en pantallas de `360 dp` (el cierre ocurre deslizando, tocando fuera o con Atrás).
    - Separar filas con divisores finos de `1 dp` (`AppColors.border` al 80%) con sangría lateral (`indent: 20`, `endIndent: 20`) y usar flecha derecha sutil (`Icons.chevron_right_rounded`, `AppColors.textMuted`, `20 dp`).
    - **Tarjetas de opción seleccionable (ej. `¿Este artículo paga IVA?`):** Todas las opciones mantienen fondo blanco (`AppColors.surface`) y `BorderRadius.circular(10)`. La opción seleccionada destaca con borde amarillo (`AppColors.primaryDark`, `1.5 dp`) e ícono de verificación negro (`AppColors.textPrimary`); las no seleccionadas usan borde gris (`AppColors.border`, `1 dp`).
    - **Resiliencia en pantallas pequeñas (`360×640` / fuente `1.3x`):** Toda hoja inferior con 3 o más opciones debe usar `isScrollControlled: true` y envolver su contenido en `ConstrainedBox(maxHeight: height * 0.78)` + `SingleChildScrollView` para evitar `RenderFlex overflowed`.
12. **Anatomía del Chat del Asistente (`ChatScreen` y `AiChatDrawer`):**
    - **Sugerencias Iniciales Verticales (3 opciones):** Ubicar dentro del flujo desplazable debajo del saludo inicial (`ChatProvider.initialGreeting`) como tarjetas de ancho completo (`Material` + `InkWell`, fondo `AppColors.surface`, borde `AppColors.border`, radio `12 dp`, caja de icono `32×32` según §4.10 y flecha derecha `AppColors.textMuted`). Mostrarlas **solo** en estado inicial (sin mensajes del usuario, sin profundización activa y con teclado cerrado); desaparecen al iniciar la conversación y reaparecen al reiniciar. Prohibido fijar barras horizontales permanentes sobre el compositor.
    - **Botón Circular Dinámico Estilo WhatsApp (`ChatScreen`):** Campo de entrada en cápsula (`BorderRadius.circular(22)`, fondo `AppColors.cardLighter`, borde activo `AppColors.primaryDark`) junto a un único botón circular `44×44 dp` con `AnimatedSwitcher` y 4 estados: vacío (`AppColors.primaryDark` + `Icons.mic_none` negro), grabando (`AppColors.error` + `Icons.stop_rounded` blanco + banner compacto con `Cancelar`, conservando el texto al detener para revisión), con texto (`AppColors.primaryDark` + `Icons.send` negro) y cargando (`AppColors.cardLighter` + icono `AppColors.textMuted` deshabilitado).
    - **Reconstrucción Eficiente del Borrador:** Actualizar `_hasDraftText` solo al cruzar vacío ↔ no vacío (sin `setState` por tecla) e inicializarlo antes de restaurar `_textCtrl.value` en `didChangeDependencies`.
13. **Indicador Unificado de Dictado por Voz (`ChatScreen` y `VoiceExpenseSheet`):**
    - **Prohibido usar ondas de audio dependientes de `onSoundLevelChange`:** En varios dispositivos Android con Google Speech Services el nivel no varía con fluidez y las barras se congelan.
    - **Indicador estándar:** Usar un puntito rojo pulsante (`8×8 dp`, `AppColors.error`, `ScaleTransition` `0.78 ↔ 1.18`, `850 ms`, `Curves.easeInOut`) cuando el micrófono escucha, y punto gris estático (`AppColors.textMuted`) en pausa.
    - **Campo y pista editable:** Iluminar el borde del campo en `AppColors.primaryDark` (`1.5 dp`) mientras escucha o tiene foco, y mantener siempre visible la pista `· texto editable` en la fila superior de `VoiceExpenseSheet` (junto a `Limpiar` cuando hay texto) con pausa/reanudación al pulgar en la fila inferior.

---

## 5. Tono de Voz y Microcopy

1. **Terminología Estricta:**
   - Utilizar siempre el término **"facturas"** o **"comprobantes"**. Queda prohibido el término *"tickets"*.
   - El nombre de la aplicación es **Rinde Más** (`AppConstants.appName`).
2. **Español Venezolano / Neutro:**
   - Vocabulario claro, directo y cercano sin caer en informalidad excesiva.
   - Claridad en divisas: Bolívares (VES), Dólares (USD), Euros (EUR), Binance USDT (USDT).
3. **Microcopy de Tranquilidad y Privacidad:**
   - En pantallas de autenticación o respaldo: *"Solo usamos tu cuenta para respaldar tus facturas en tu propio espacio privado. Sin bancos ni contraseñas."*
   - Cero jerga corporativa: Directo a la utilidad del usuario sin rodeos.

---

## 6. Patrones de UX Financiera y Claridad Numérica

### 6.1 Saldo Restante vs. Ingresos
- **Prohibición del signo `+` en Saldos Restantes:** NUNCA anteponer el signo `+` a montos de saldo restante para gastar (ej. evitar `+$444,00`). En interfaces financieras, el signo `+` en verde comunica un ingreso de dinero (*inflow*).
- **Etiquetado Claro:** Usar siempre términos que reflejen capacidad de gasto restante: *"Disponible"*, *"Disponible para gastar"* o *"Te queda"*, reservando el signo `-` en rojo exclusivamente para cuando el presupuesto o límite sea superado (*"Presupuesto superado por -$X"*).

### 6.2 Semántica de Metas de Ahorro
- Evitar términos ambiguos como únicamente *"Protegida"*. Utilizar etiquetas explícitas que identifiquen la meta: *"Ahorro protegido"* (gasto dentro del límite), *"Ahorro en riesgo"* (exclusivo de riesgo por proyección de ritmo de gasto en badge/insight) o *"Ahorro comprometido"* (invasión real de la reserva o tanque agotado).

### 6.3 Accesibilidad y Contraste WCAG en Textos Secundarios
- En interfaces web y móviles, los textos secundarios (metadatos, promedios, subtítulos informativos y enlaces de acción) deben mantener un contraste mínimo de 4.5:1 (WCAG AA). Queda prohibido usar grises excesivamente claros (`text-slate-400` en web o colores por debajo de `AppColors.textSecondary` en móvil) en elementos interactivos o informativos clave.

### 6.4 Semántica de Medidores: Tanque de Saldo Disponible vs. Barras de Asignación y Proporción
- **Tanque de Saldo Disponible (Barras de Consumo):**
  Las barras de presupuesto mensuales en la tarjeta principal (`SummaryCard`), en la pantalla de análisis (`AnalysisScreen._buildGeneralBudgetCard`), en el control por categorías (`CategoryChart`) y en el panel web (`panel.astro`) miden **saldo disponible restante** que se reduce de derecha a izquierda (`100% → 0%`) a medida que se ejecutan gastos, alineadas conceptualmente con el monto héroe superior (`Disponible para gastar`).
  1. *Escala base:* Escala siempre sobre el presupuesto general (`budget > 0`).
  2. *Estado normal / saludable:* Doble tono claro: carril gris (`AppColors.trackNeutral` / `#E2E8F0`) con borde interior 1dp (`AppColors.trackBorder` / `#CBD5E1`); tramo libre de saldo disponible en verde (`AppColors.balancePositive` / `#16A34A`), y banda de reserva de ahorro en esmeralda profundo (`AppColors.savingsReserve` / `#065F46`). En `CategoryChart`, el color de identidad de la categoría (`AppColors.categoryColors[cat]`).
  3. *Estado de precaución:* Ámbar de alto contraste (`AppColors.caution` / `#D97706`) cuando queda `<= 15%` de capacidad antes de tocar la muesca de ahorro o el fondo del tanque (`usedRatio >= 0.85`). El ámbar aplica exclusivamente al tramo libre de saldo disponible; la banda de reserva intacta conserva `#065F46`. No mezclar con la proyección lineal `enRiesgo`, la cual se comunica exclusivamente en el badge de ahorro y en `AiInsightCard`.
  4. *Estado de ahorro invadido (`límite < gasto < presupuesto`):* La reserva de ahorro entra en compromiso real: la porción que aún queda viva de ahorro se pinta de rojo fuerte (`AppColors.errorStrong` / `#DC2626`), el tramo de ahorro ya consumido se tiñe de rojo suave (`AppColors.errorTint` / `#FEE2E2`), la muesca vertical de corte (`2dp` central con halo de `2dp` del fondo) resalta en `#DC2626`, y la leyenda inferior indica "Ahorro comprometido · quedan $ X".
  5. *Estado de tanque agotado (`gasto >= presupuesto`):* Relleno al `0%` con todo el carril teñido en rojo suave (`AppColors.errorTint` / `#FEE2E2`) y borde rojo sutil (`AppColors.errorBorder` / `#FCA5A5`), muesca oculta si `meta >= presupuesto`, y leyenda indicando "Ahorro comprometido · quedan $ 0,00".
- **Barras de Asignación y Proporción Estadística:**
  Las barras de configuración de presupuestos en hojas modales (`BudgetBottomSheet`) y la distribución de compras en radiografías (`PurchaseRadiographyCard`) no representan saldo en tanque sino asignación o proporciones acumulativas de `0%` a `100%`, manteniendo el avance tradicional hacia la derecha.

### 6.5 Jerarquía de Tres Niveles del Resumen Financiero (Modelo Mental V3)
Para evitar saturación visual y fatiga cognitiva, las tarjetas de balance mensual no deben apilar múltiples números gigantes en 32sp ni mostrar porcentajes abstractos:
- **Nivel 1 (Héroe Único):** Saldo disponible restante (`Disponible para gastar`) en 32sp verde negrita con selector compacto tipo Binance (`USD BCV ▾`). Si está excedido, pastilla roja compacta `Excedido del límite` con saldo negativo en rojo.
- **Nivel 2 (Contexto Horizontal Equilibrado):** Fila sobre la barra con `Límite: $ Y ✏️` (tocable, `textPrimary`) a la izquierda y `Gastado: $ X` a la derecha en pizarra (`AppColors.textSpent` / `#475569`, peso `w600`), alineadas conceptualmente con el extremo lleno y el hueco vacío del tanque respectivamente.
- **Nivel 3 (Barra de Tanque con Reserva de Ahorro V2):** Barra lineal de 10dp sobre carril `#E2E8F0` con borde interior `#CBD5E1`. Doble tono visual: saldo libre (`#16A34A`) y reserva protegida (`#065F46`) delimitada por una muesca vertical (`2dp` al centro con halo de `2dp` del color de la tarjeta y protrusión de `3dp` arriba y abajo). Leyenda inferior de estado sin divisores: `Ahorro protegido · $ X` (verde `#065F46`) o `Ahorro comprometido · quedan $ Y` (rojo `#DC2626`). Si el gasto invade la reserva, el remanente vivo pasa a rojo (`#DC2626`), el fondo consumido a `#FEE2E2`, y el marcador a rojo. Si `meta >= presupuesto`, la muesca se oculta y la reserva cubre el ancho completo.
- **Desacoplamiento Pedagógico:** El cálculo del ritmo diario permitido (`$ X/día durante Y días restantes`) y las sugerencias de moderación se delegan dinámicamente al componente del `Asistente IA` (`AiInsightCard`), manteniendo la tarjeta de resumen limpia y enfocada en los 3 números clave.

### 6.6 Tarjeta de Distribución de Gastos (Dona y Lista Equilibrada)
Para evitar que la dona se vea miniaturizada o que invada los márgenes de la tarjeta:
1. **Diámetro y Escala:** La dona debe tener un diámetro de 130px (`width: 130`, `height: 130`, `centerSpaceRadius: 41`, `radius: 24`), ocupando aproximadamente el 44% del ancho útil de la tarjeta.
2. **Inicio de la Lista en el Centro:** Con una separación de 14px tras la dona, la lista de categorías debe comenzar exactamente en el medio de la tarjeta (~48.6% del ancho).
3. **Columna de Porcentajes Fija:** El porcentaje debe estar en una columna fija de 28px (`SizedBox(width: 28)`), con texto alineado a la izquierda (`TextAlign.left`) y en gris (`AppColors.textSecondary`), situada entre el nombre y el monto.
4. **Columna de Montos a la Derecha:** Los montos se fijan a la derecha con `SizedBox(width: 58)` en `AppColors.textPrimary` (negro) mediante `FittedBox(alignment: Alignment.centerRight)`.
5. **Densidad Vertical:** El padding vertical por fila de categoría debe ser de 3px para balancear la altura de las 5 categorías con la altura de la dona sin estirar la tarjeta.
6. **Monto Secundario en Desgloses Bimonetarios:** En tarjetas con doble divisa (`ExpenseCard`, etc.), el monto secundario (ej. equivalente en Bs. bajo lente divisa) debe ir en gris (`AppColors.textSecondary`) y tamaño reducido, para que no compita jerárquicamente con el monto principal en negro.

### 6.7 Pantalla de Inicio en Día 0 (0 Gastos Históricos)
Aplica exclusivamente cuando el usuario no tiene ningún gasto registrado en la app (`gastos.isEmpty`, `ultimoMesConGastos == null` y cola de escaneo vacía):
1. **Botón central `+` inmutable:** El `FloatingActionButton` central conserva siempre su color amarillo habitual `AppColors.primary` (`#FBF18F`, `elevation: 3`). Prohibido cambiarlo a `AppColors.primaryDark` (`#FACC15`) en Día 0 u otros estados especiales.
2. **Jerarquía sin competencia:** En `SummaryCard`, `+ Definir presupuesto del mes` pasa a botón secundario (`AppColors.background` + borde gris `#D1D5DB`) junto a la píldora `Tasa BCV hoy: Bs. X`.
3. **Cabecera de `AiInsightCard` íntegra:** El Asistente IA actúa como anfitrión con la bienvenida en 3 pasos, pero conserva intactos el botón de copiar (`ai_insight_card_copy_btn`) y el botón `Consultar →` (`ai_insight_card_consultar_btn`).
4. **Limpieza visual:** Ocultar `HabitStreakCard` mientras `rachaActual == 0` y omitir el encabezado `Gastos recientes` encima de la tarjeta `Registra tu primera compra` (con los 3 accesos directos `Con foto`, `Por voz`, `Escribir`). Sobre el `+` central se muestra la etiqueta flotante `Toca + para tu primer gasto`, descartable al primer toque.

---

## 7. Identidad de Marca y Uso del Logotipo (Lockup Oficial)

Para mantener consistencia visual entre la app, la landing (`rindemas.cesarluis.com`), el panel web y las piezas de redes sociales:

1. **Lockup Horizontal Oficial (Fondos Claros):**
   - **Isotipo:** Cuadrado de esquinas redondeadas (*squircle*) en negro sólido (`#000000` / `#0F172A`) con la **`R`** oficial en amarillo marca (`AppColors.primaryDark` / `#FACC15`).
   - **Texto de marca:** **`Rinde Más`** en negro negrita (`AppColors.textPrimary` / `#111827`), en *Title Case* (no en mayúsculas sostenidas), ubicado directamente sobre el fondo claro a la derecha del isotipo.
2. **Fondos Oscuros:** Mantener el isotipo con la `R` en `#FACC15` y colocar el texto **`Rinde Más`** en blanco (`#FFFFFF`), respetando el mismo *Title Case*.
3. **Usos Prohibidos:**
   - Encerrar el isotipo y el nombre dentro de una sola pastilla negra (`R RINDE MÁS`).
   - Usar dos tonos distintos de amarillo entre el icono y el texto de marca.
   - Escribir `Rinde Más` en amarillo sobre fondos claros o en mayúsculas sostenidas en la firma de marca.
