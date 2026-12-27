---
trigger: glob
globs: "lib/**/*.dart, test/**/*.dart"
description: "Convenciones de código Dart, imports obligatorios, modelos, servicios, providers y normalización."
---

# Convenciones de Desarrollo en Dart y Flutter

> Para maquetación de widgets, 360dp, hojas inferiores, diálogos, teclado, `SnackBar` y Modo Privacidad, ver [`.agents/rules/flutter-ui.md`](./flutter-ui.md).

## 1. Importaciones y Sintaxis
- **Rastreo e Inyección Obligatoria de Imports:** El CI detiene la compilación si falta una importación. Rastrear el origen de cada clase, modelo o servicio e inyectar el import correspondiente en la cabecera del archivo. No asumir inyección automática.
- **Identificadores ASCII Estrictos:** Prohibido utilizar caracteres no-ASCII (tildes, acentos, 'ñ') en nombres de variables, métodos, archivos o pruebas (ej. usar `gastoAlimentacion`, nunca `gastoAlimentación`).
- **Verificación de Miembros en Utilidades:** Antes de invocar métodos de utilidades compartidas (`DateFormatter`, `CurrencyFormatter`), verificar su firma e identificador exacto en el archivo fuente para prevenir roturas en CI (ej. `getMonthName` vs `obtenerNombreMes`).
- **Flujo de Promoción de Nulos en Dart (`flutter analyze --fatal-warnings`):** Cuando una variable local anulable (ej. `final int? anio = map?['year']`) es validada dentro de una condición booleana compuesta (ej. `final bool tieneDatos = anio != null && anio > 0`), el análisis de flujo de Dart promueve automáticamente la variable a no-nula dentro del bloque condicional `if (tieneDatos)`. Prohibido agregar operadores de aserción redundantes (`anio!`) o comparaciones nulas redundantes (`if (tieneDatos && anio != null)`), ya que activan advertencias `unnecessary_non_null_assertion` y `unnecessary_null_comparison` que rompen el CI de inmediato.

## 2. Modelos, Servicios y Providers
- **Instanciación de Modelos con Campos Requeridos:** Al crear instancias de `GastoModel` (para borradores, colas o pruebas), proveer siempre todos los campos obligatorios, incluyendo `creadoEn: DateTime.now().toIso8601String()`.
- **Determinismo Temporal:** Todo widget o servicio cuya lógica dependa de fechas o umbrales temporales (alertas de nuevo mes, proyecciones de gasto) DEBE aceptar un parámetro opcional `DateTime? currentDate` con fallback a `DateTime.now()`.
- **Lanzamiento de URLs Externas (`url_launcher`):** NUNCA condicionar la apertura web a `canLaunchUrl(uri)` (falla en Android 11+ sin declaraciones `<queries>`). Invocar directamente `await launchUrl(uri, mode: LaunchMode.externalApplication)` con fallback a `LaunchMode.platformDefault` dentro de un bloque `try/catch`.
- **Prohibición Estricta de `catch (_) {}` Silenciosos:** Prohibido utilizar bloques `catch (_) {}` vacíos o que descarten el error sin registrarlo en servicios de red, persistencia local (`SharedPreferences`, SQLite), autenticación o proveedores de estado (`ChangeNotifier`). Toda llamada crítica debe capturar `catch (e, stackTrace)` y registrar el detalle descriptivo con `debugPrint('Error en [Servicio]: $e')` o enviarlo a la capa de telemetría/registro de fallos.
- **Condiciones de Carrera en Constructores Asíncronos:** Al inicializar un `ChangeNotifier` o servicio que dispara carga asíncrona en segundo plano (ej. `loadSettings()`), DEBE utilizarse un contador o bandera de revisión interna (ej. `_revision`) verificado tras cada `await` para evitar sobrescribir mutaciones inmediatas. Además, proveer siempre un parámetro `autoLoad = true` en el constructor para poder desactivar la carga automática en pruebas unitarias deterministas.
- **Neutralización de Fórmulas en Exportaciones (CSV):** En toda exportación de datos a texto plano o CSV (`ExportService`), las cadenas provenientes de entradas de usuario deben neutralizarse anteponiendo comilla simple (`'`) si comienzan por caracteres ejecutables (`=`, `+`, `-`, `@`, `\t`, `\r`), previniendo ejecución de fórmulas maliciosas al abrirse en hojas de cálculo.
- **Protección de la Experiencia de Usuario (Sin Errores Técnicos en Pantalla):** Prohibido mostrar `PlatformException`, trazas de error, excepciones crudas de Java/Dart o alertas alarmantes al usuario final en la interfaz. La retroalimentación interactiva (ej. al pulsar un botón de sincronización de tasas) debe ser sutil y limpia: si falla, mantener el estado visual sin bloquear al usuario, o indicar un mensaje amigable y breve ("No se pudieron actualizar las tasas. Intenta más tarde"), conservando los detalles técnicos exclusivamente en logs internos para depuración.
- **Máquina de Estados de Origen en Sugerencias Automáticas:** En campos donde el sistema sugiera o autocomplete valores (ej. categorías a partir de conceptos):
  1. Prohibido utilizar una simple bandera booleana si los datos pueden provenir de múltiples fuentes (OCR, usuario, predeterminado).
  2. Modelar siempre el origen del dato con un enum explícito (ej. `OrigenCategoria`: `predeterminada`, `ia`, `automatica`, `manual`).
  3. **Invariante de no degradación:** Si un dato proviene de la IA (`ia`) y el clasificador local no tiene coincidencia (`null`), el dato original de la IA DEBE preservarse intacto.
  4. **Invariante de respeto manual:** Si el usuario interactúa manualmente con el selector (`manual`), el clasificador jamás debe sobreescribir su elección.
  5. **Reclasificación dinámica:** Si el dato es automático (`automatica`) y el concepto cambia, el sistema debe reclasificar libremente sin quedarse atrapado; si el concepto se borra, regresa al estado predeterminado (`predeterminada`).
- **Orden Canónico de Normalización Semántica en Español:** En motores de búsqueda, clasificadores o comparación de cadenas:
  1. Mapear primero diacríticos y caracteres latinos (`á` $\rightarrow$ `a`, `é` $\rightarrow$ `e`, `í` $\rightarrow$ `i`, `ó` $\rightarrow$ `o`, `ú` $\rightarrow$ `u`, `ü` $\rightarrow$ `u`, `ñ` $\rightarrow$ `n`, `ç` $\rightarrow$ `c`) ANTES de cualquier sanitización de caracteres especiales. Sanitizar primero borra las letras acentuadas (ej. "jamón" $\rightarrow$ "jamn").
  2. Evaluar frases compuestas con límites de palabra (`\bfrase\b`) antes de evaluar palabras individuales.
  3. Mantener un conjunto explícito de términos ambiguos (`_ambiguos`) para no forzar categorías ante palabras aisladas polisémicas (ej. "aceite", "gas", "batería").
- **Lectura Opcional de Providers (`provider ^6.1.2`) y `ChangeNotifierProxyProvider`:**
  1. En `provider ^6.1.2`, `Provider.of<MiProvider?>(context)` busca `InheritedProvider<MiProvider?>` y devuelve `null` silenciosamente si el árbol registró `ChangeNotifierProvider<MiProvider>`. Para consumir un provider opcional sin romper tests antiguos, envolver `Provider.of<MiProvider>(context)` en `try { ... } on ProviderNotFoundException { return null; }`.
  2. Desde `ChangeNotifierProxyProvider.update`, diferir cualquier recarga asíncrona con `scheduleMicrotask(() { if (_disposed) return; ... })` para no ejecutar `notifyListeners()` síncronamente durante `build()`.
