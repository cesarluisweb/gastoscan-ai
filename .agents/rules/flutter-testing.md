---
trigger: glob
globs: "test/**/*.dart"
description: "Convenciones para pruebas unitarias y de widgets, configuración de viewports, mocks y aserciones."
---

# Convenciones de Pruebas en Flutter (test/)

## 1. Importaciones y Sintaxis en Pruebas
- **Tolerancia Cero a Imports Huérfanos (`unused_import`):** En CI, `flutter analyze` se ejecuta con la bandera `--fatal-warnings`. Todo import no utilizado en archivos de prueba (`test/**/*.dart`) romperá el build. Verificar y remover imports antes de commitear.
- **Búsqueda de Texto en Widgets Enriquecidos:** Cuando se use `find.textContaining` para evaluar montos o textos renderizados mediante `RichText` o `Text.rich`, especificar obligatoriamente `findRichText: true` para evitar falsos negativos por renderizado compuesto.

## 2. Configuración de Viewport y Renderizado en Pruebas
- **Sintaxis Moderna de Viewport (Flutter 3.16+):** Prohibido usar la API obsoleta `binding.window`. En widget tests de pantallas con `ListView`, formularios extensos o chips horizontales, definir un viewport amplio en el cuerpo del test o en `setUp()`:
  ```dart
  tester.view.physicalSize = const Size(1080, 4000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
  ```
- **Renderizado Fuera de Pantalla:** Usar `skipOffstage: false` en los `find.text(...)` o `find.byKey(...)` para evitar falsos negativos ocasionados por renderizado perezoso fuera del viewport.
- **Prevención de `Bad state: No element` en `ListView` Perezosos:**
  - `tester.ensureVisible(finder)` requiere que el elemento **ya esté instanciado** en el árbol de widgets. En un `ListView` con viewport corto, los widgets fuera de pantalla no existen y `ensureVisible` falla con `StateError: Bad state: No element`.
  - Con un viewport alto (`Size(1080, 4000)` y `devicePixelRatio = 1.0`), todos los componentes del formulario se construyen de inmediato y quedan evaluables directamente sin necesidad de scrolls artificiales.
  - Si una prueba requiere validar expresamente el comportamiento de scroll dinámico en viewports pequeños o buscar botones al fondo (ej. "Agregar otro producto"), usar `await tester.drag(find.byType(ListView), const Offset(0, -600)); await tester.pumpAndSettle();` antes de evaluar, nunca `ensureVisible` sin previo scroll.
- **Inspección de `decoration` y `textCapitalization` en Campos de Texto (`TextField` vs `TextFormField`):** `TextFormField` no expone directamente los getters `decoration` ni `textCapitalization`. Para inspeccionar etiquetas, prefijos, hints o capitalización en pruebas sin errores de análisis estático (`undefined_getter`), buscar y tipar siempre el widget interno `TextField`:
  ```dart
  final textField = tester.widget<TextField>(
    find.descendant(of: find.byKey(const Key('id_campo')), matching: find.byType(TextField)),
  );
  expect(textField.textCapitalization, TextCapitalization.words);
  expect(textField.decoration?.prefixText, 'USDT ');
  ```
- **Inyección Segura de Overrides de `MediaQuery` en Pruebas (`TextScaler` / Insets):**
  - Prohibido instanciar `MediaQuery(data: const MediaQueryData(), child: ...)` directamente dentro de `MaterialApp.home`. El constructor por defecto `const MediaQueryData()` fija `size: Size.zero`, destruyendo las dimensiones configuradas en `tester.view.physicalSize` y provocando que widgets basados en tamaño de pantalla retornen `SizedBox.shrink()` o no se instancien (`Found 0 widgets`).
  - Para inyectar variaciones de accesibilidad o escala sin destruir el viewport, usar un `Builder` que herede el contexto de `MaterialApp`:
    ```dart
    MaterialApp(
      home: Builder(
        builder: (context) {
          final mq = MediaQuery.of(context);
          return MediaQuery(
            data: mq.copyWith(textScaler: textScaler ?? mq.textScaler),
            child: Scaffold(...),
          );
        },
      ),
    )
    ```

## 3. Resiliencia y Aislamiento de Firebase
- **Validación de Instancia Activa:** Todo widget o servicio que interactúe con `FirebaseAuth` o Firestore debe validar `Firebase.apps.isNotEmpty` antes de instanciar streams o métodos, garantizando que los tests de widgets se ejecuten limpiamente sin requerir un backend simulado.
- **Consumo Seguro de `FirebaseAuth` en Formularios:** En callbacks de guardado que verifiquen el estado anónimo del usuario (ej. para sugerir vinculación de cuenta), NO invocar `FirebaseAuth.instance.currentUser` si la operación no lo requiere (ej. al editar gastos ya registrados), y proteger siempre la llamada dentro de un bloque `try / catch` con fallback defensivo (`isAnon = false`) para evitar excepciones `FirebaseException: [core/no-app]` en runners de pruebas y CI.

## 4. Mocks y Fakes de Arquitectura
- **Firmas Exactas en Fakes:** Al implementar clases simuladas (`FakeGastoProvider`, `FakeSettingsProvider`), replicar con exactitud la firma de los métodos reales, respetando si los parámetros son posicionales o nombrados.
- **Invariante de Firmas Públicas en Providers y Fakes:** Prohibido agregar parámetros opcionales (nombrados o posicionales) a métodos base como `cargarDatos()` o `loadSettings()` cuando existen clases dobles (`FakeGastoProvider`, `FakeSettingsProvider`) que los sobreescriben sin parámetros. En Dart, una subclase no puede eliminar parámetros del método base (`invalid_override`). Para inyectar dependencias de prueba (ej. `SharedPreferences`), utilizar propiedades o setters con anotación `@visibleForTesting` (ej. `provider.prefsInstance = mockPrefs`), preservando intacta la firma pública sin parámetros.
- **Parámetros Opcionales en Repositorios Fakes:** Si la interfaz base define un parámetro opcional anulable (ej. `int? antesDeAnio`), el fake DEBE mantenerlo opcional. Declararlo como `required int antesDeAnio` en el fake viola el polimorfismo de Dart y rompe el análisis estático.
- **Fakes de Repositorios con Campos Privados:** Cuando un repositorio declare campos privados (ej. `ShoppingListRepository._dbHelper`), los dobles de prueba en memoria en `test/` DEBEN usar `extends` (nunca `implements`) para evitar `non_abstract_class_inherits_abstract_member`.
- **Aserciones en Textos Duplicados de Pantallas Bimonetarias:** En pantallas donde conviven montos originales y conversiones secundarias (ej. `ReviewExpenseScreen`), textos como `"Equiv. USD (BCV)"` pueden renderizarse en más de un componente simultáneamente (tarjeta principal y cintillo). Utilizar `findsWidgets` o restringir con `find.byKey(...)` en lugar de `findsOneWidget` para prevenir falsos negativos.
- **`ScanQueueProvider` en Tests de Widgets:** Debe instanciarse siempre con `autoProcess: false` para evitar que `loadQueue()` acceda a la base de datos real (`DatabaseHelper`), programe notificaciones o mantenga timers activos que bloqueen `pumpAndSettle()`. En el bloque `tearDown()`, invocar siempre `scanQueueProvider.dispose()`.
- **Sobrescritura en Fakes de `DatabaseHelper`:** Si un fake extiende `DatabaseHelper.test()`, sobrescribir `resetStaleProcessingScanQueueItems()` devolviendo `Future<int>` (no `void`), evitando invocar la base de datos física.
- **Mocks con `noSuchMethod` para APIs Externas:** Al simular plugins de terceros con firmas cambiantes o complejas (`speech_to_text`, clientes HTTP), extender `Fake implements InterfazExterna` y manejar las llamadas mediante:
  ```dart
  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #listen) return null;
    return super.noSuchMethod(invocation);
  }
  ```
  Evitar overrides manuales con parámetros `dynamic` que rompan tipado estricto.
- **Desactivación de Carga en Fakes con Constructor Asíncrono:** Todo fake o mock de un proveedor que dispare carga asíncrona en su constructor (ej. `SettingsProvider`) DEBE invocar explícitamente `super(autoLoad: false)` en su constructor para evitar que la carga inicial altere los contadores de llamadas o compita de forma no determinista con las pruebas.
- **Mocking Obligatorio de `SharedPreferences`:** Toda suite de pruebas (`test/**/*.dart`) que instancie o invoque servicios que accedan a preferencias (`NotificationService`, `SettingsProvider`, etc.) DEBE inicializar `SharedPreferences.setMockInitialValues({})` en su bloque `setUp()`. Omitirlo provoca excepciones `MissingPluginException(No implementation found for method getAll...)` en los runners de CI.
- **Simulación Segura de `FlutterSecureStorage`:** Dado que `FlutterSecureStorage.read(...)` cuenta con argumentos nombrados por plataforma (`aOptions`, `iOptions`, etc.) que varían entre versiones, los fakes de prueba DEBEN extender `Fake implements FlutterSecureStorage` e interceptar las llamadas mediante `noSuchMethod(Invocation invocation)` evaluando `invocation.memberName == #read`, evitando sobrescrituras manuales rígidas que rompan el tipado estricto (`invalid_override`).
- **Inicialización Defensiva de `timezone`:** En servicios con alarmas programadas, inicializar `tz.initializeTimeZones()` dentro de un bloque `try/catch` en constructores o `setUp()` de tests, garantizando que `tz.local` esté siempre disponible para `TZDateTime`.
- **Cobertura de Métodos Nuevos en Fakes Existentes:** Al agregar un nuevo método a contratos base (`GastoRepository`, `DatabaseHelper`), es obligatorio buscar todas las clases que extiendan o implementen dicha interfaz (`Fake implements GastoRepository`) e incorporar stubs con retorno por defecto (ej. `Future<Map<String, int>?> obtenerUltimoMesConGastos() async => null;`), evitando que suites no relacionadas fallen con `UnimplementedError` en CI.
- **Aislamiento de Ciclo de Vida y Proveedores en Tests de Widgets:** Los proveedores que inicien tareas en segundo plano o streams (`ScanQueueProvider`, `SettingsProvider`) deben instanciarse siempre con `autoProcess: false` y `autoLoad: false` en `setUp()`, inicializar `SharedPreferences.setMockInitialValues({})`, y destruirse obligatoriamente en `tearDown()` llamando a `.dispose()`, previniendo errores de tipo *"This test failed after it had already completed"*.
- **Brecha Asíncrona en Verificación de Coordinadores y Tareas Desacopladas:** Al probar un método coordinador o despachador asíncrono no esperado en la aserción inmediata (ej. `final f = coordinator.request(...)`) que contenga internamente microtareas previas (ej. `await _connectivityService.isConnected()`), la ejecución cede el turno al bucle de eventos antes de alcanzar el mock (`mockSync.syncBidirectional()`). Evaluar contadores síncronamente tras la llamada encontrará `0`. Para verificar que la rutina inició y entró en espera de su `Completer`, se debe ceder el microtask loop con `await Future<void>.delayed(Duration.zero);` antes de validar llamadas en dobles de prueba.

## 5. Aserciones Robustas y Determinismo
- **Aserciones de Moneda y Formato:** Evitar evaluar cadenas literales completas que combinen texto y montos formateados (ej. evitar `find.textContaining('de $100.00 está')`). Validar por separado las frases clave con `contains` independientes (ej. `find.textContaining('Tu meta de ahorro')` y `find.textContaining('comprometida')`), evitando falsos negativos por diferencias de separadores decimales (`.` vs `,`) o espacios de `NumberFormat`.
- **Desambiguación de Montos y Textos Recurrentes:** En pantallas con múltiples tarjetas o desgloses analíticos (donde un mismo monto puede repetirse en totales, gráficos, listas o pies de página), PROHIBIDO usar `find.textContaining(...)` global con `findsOneWidget`. Se debe:
  1. Acotar la búsqueda a su contenedor específico usando `find.descendant`:
     ```dart
     expect(
       find.descendant(
         of: find.byKey(const Key('id_contenedor_o_tarjeta')),
         matching: find.textContaining(CurrencyFormatter.formatUsd(monto)),
       ),
       findsOneWidget,
     );
     ```
  2. O bien, extraer el widget inspeccionado por su `Key` dedicada y validar su contenido textual directamente:
     ```dart
     final widgetText = tester.widget<Text>(find.byKey(const Key('id_widget')));
     final plainText = widgetText.textSpan?.toPlainText() ?? widgetText.data ?? '';
     expect(plainText, contains('Texto esperado'));
     ```
- **Aserciones sobre `RichText`:** Las funciones `find.text()` y `find.textContaining()` no inspeccionan widgets `RichText` a menos que se indique explícitamente `findRichText: true`. Cuando el componente a verificar use `RichText` o `TextSpan` (ej. montos en moneda compuesta), usar:
  ```dart
  expect(find.textContaining(r'$ 30,00', findRichText: true), findsOneWidget);
  ```
- **Determinismo Temporal en Pruebas con Proyecciones de Calendario:** Toda prueba que evalúe cálculos proyectados de fin de mes, ritmo de gasto, metas de ahorro o estados de alerta (`AiInsightCard`, `SavingsHealthCalculator`) DEBE inyectar una fecha fija explícita (`currentDate: DateTime(...)`) o parámetros de calendario fijos. Prohibido evaluar lógica temporal dependiendo de `DateTime.now()`, evitando falsos negativos según el día del mes en que corra el runner de CI. Si el widget o consulta compara contra `DateTime.now()` sin parámetro inyectable (p. ej. `AppBarMonthSelector` o `windowDays`), generar los datos de prueba relativos a `DateTime.now()` (nunca meses o fechas fijas).
- **Sincronización ante Refactors y Cambios de Copy en UI:** Al modificar componentes visuales o textos literales en `lib/ui/`, buscar ocurrencias de las `Key` y cadenas cambiadas en todo `test/` (`Select-String -Path "test\**\*.dart" -Pattern "..."`) antes de hacer `git push`, actualizando en el mismo commit cualquier suite indirecta que los verifique (ej. tests de pantalla que montan un modal compartido).
- **Aserciones de Geometría en Diálogos Flotantes (`Dialog`):** Al evaluar la posición o anclaje (`getTopLeft`, `getBottomLeft`) de un diálogo modal, la `Key` de prueba DEBE asignarse a la superficie visible interior (`ConstrainedBox`, `Material` o `Container`), NUNCA al widget `Dialog` raíz. El widget `Dialog` abarca todo el lienzo de la ruta en coordenadas `(0, 0)`, por lo que consultar su posición superior siempre evaluará en `0.0`.
- **Aislamiento en Pruebas de BottomSheets y Diálogos:** Para validar geometría, márgenes de seguridad o insets de teclado en hojas desplegables y modales, PROHIBIDO montar pantallas complejas completas (`MainScreen`, `ReviewExpenseScreen`) en viewports estrechos (360x640dp) si no es el objeto directo de la prueba. Se debe evaluar la hoja en aislamiento montando un `Scaffold` básico con un botón disparador que llame a la función estática (`Clase.show(...)` o `Clase.mostrar(...)`).
- **Inspección de Color en `Container` (`color` vs `decoration`):** Al verificar el color de un `Container` en pruebas de widgets mediante `tester.widget<Container>(finder)`:
  1. Si el widget fue instanciado con `color: X`, su propiedad `decoration` es `null`. Se debe evaluar directamente `container.color` (ej. `expect(container.color, equals(AppColors.savingsReserve))`).
  2. NUNCA realizar el cast `(container.decoration as BoxDecoration).color` a menos que el widget haya sido explícitamente construido con `decoration: BoxDecoration(color: ...)`.
- **Evaluación de `SnackBar` y Temporizadores (`pumpAndSettle`):** Prohibido usar `await tester.pumpAndSettle()` inmediatamente después de una acción que deba desplegar un `SnackBar`. `pumpAndSettle()` avanza el reloj simulado hasta que no queden temporizadores activos, lo que agota la duración del `SnackBar` (ej. 3 segundos), ejecuta su animación de salida y lo retira del árbol, provocando falsos negativos (`findsOneWidget` encuentra 0). El patrón canónico de verificación es:
  ```dart
  // 1. Ejecutar callbacks post-frame y microtareas
  await tester.pump();
  // 2. Animar la entrada del SnackBar (200-500 ms) sin agotar su duración
  await tester.pump(const Duration(milliseconds: 500));
  // 3. Evaluar el contenido del SnackBar mientras sigue visible
  expect(find.text('Mensaje esperado'), findsOneWidget);
  // 4. Solo al final, agotar el temporizador restante para limpiar la prueba
  await tester.pumpAndSettle();
  ```
- **Animaciones Infinitas (`AnimationController.repeat`) y `pumpAndSettle`:** Si un widget montado ejecuta una animación continua (`repeat()`, p. ej. `_PulsingRecordingDot` o `_VoicePulsingDot` mientras `_isListening == true`), `tester.pumpAndSettle()` fallará por timeout. Usar `await tester.pump(); await tester.pump(const Duration(milliseconds: 200));` en esos estados y reservar `pumpAndSettle()` para estados sin ticker infinito (pausado, offline o error).
- **Cero Advertencias en Archivos de Test:** El pipeline de CI corre con `--fatal-warnings`. Prohibido dejar importaciones huérfanas (`unused_import`) o advertencias en los archivos dentro de `test/`.
- **Copia al Portapapeles (`Clipboard.setData`) y `SnackBar` en `testWidgets`:** En `TestWidgetsFlutterBinding` (`FakeAsync`), `await Clipboard.setData(...)` puede quedarse pendiente al no existir handler por defecto en `SystemChannels.platform`. Al copiar texto desde la UI (`AiInsightCard`, `ChatScreen`), disparar `Clipboard.setData(...)` sin `await` bloqueante antes de mostrar el `SnackBar` de confirmación, evitando colgar widget tests y eliminando usos de `BuildContext` tras gaps asíncronos.
- **Animaciones Repetitivas (`AnimationController.repeat`) y `pumpAndSettle`:** Mientras esté montado un widget con animación infinita (ej. `_PulsingRecordingDot` durante dictado activo), prohibido llamar `await tester.pumpAndSettle()` (provoca timeout por frames pendientes). Avanzar con `await tester.pump(); await tester.pump(const Duration(milliseconds: 200));` mientras el estado animado siga activo, y usar `pumpAndSettle()` solo después de detenerlo o desmontarlo.

## 6. Validación de Guías de Pruebas Manuales en Dispositivo Físico
- **Inspección Previa en `lib/ui/` Obligatoria:** Antes de redactar cualquier guía de pruebas paso a paso en dispositivo físico, el asistente debe inspeccionar el código fuente de los widgets en `lib/ui/` y aportar evidencia archivo:línea de que cada menú, ruta y campo descrito existe físicamente en la build que se va a instalar. Queda prohibido presuponer controles visuales a partir de métodos de servicios, proveedores o modelos.
- **Criterios de Invalidez de Guías:** Se considera inválida cualquier guía que:
  1. Nombre un control cuyo `onTap`/`onPressed`/`TextField` no exista en `lib/ui/`.
  2. Describa una ruta sin verificar que es alcanzable (navegación real, sin feature flag ni condicional que la oculte).
  3. No indique el SHA del commit y el número de build del artefacto que se está probando.
  4. Referencie un método (p. ej. `SettingsProvider.setTasaCambio`) sin listar sus llamadores reales vía búsqueda en `lib/ui/`. Si la lista de llamadores está vacía, el flujo no es probable en dispositivo y debe declararse como tal, no maquetarse como instrucción.

## 7. Auditoría Adversarial de Teclado y Reconciliación de Elementos (`Widget.canUpdate`)
- **Claves Obligatorias en Hermanos Condicionales con Teclado (`if (!isKeyboardOpen)`):** En cualquier `Column`, `Row` o `ListView` que oculte o inserte widgets condicionales al abrirse el teclado (ej. ocultar sugerencias con `if (!isKeyboardOpen) Container(...)`), tanto el widget condicional como el contenedor hermano que aloja el `TextField` DEBEN tener un `Key` explícito y único (`Key('chat_suggestions_container')`, `Key('chat_input_bar_container')`). Si ambos son `Container` con `key: null`, Flutter (`MultiChildRenderObjectElement.updateChildren`) reutiliza el primer `Element` y desmonta el último al final de la lista, destruyendo el `EditableTextState` activo e invocando `TextInput.hide` (lo que cierra el teclado en milisegundos en Android).
- **Aserción de Supervivencia de `EditableTextState` y `testTextInput`:** Toda prueba de widget que evalúe cambios de UI al abrir el teclado (`viewInsets.bottom > 0`) mientras un `TextField` tiene foco DEBE verificar que la instancia `EditableTextState` no se recreó (`expect(identical(stateBefore, stateAfter), isTrue)`) y que la conexión de entrada sigue activa (`expect(tester.testTextInput.isVisible, isTrue)`).

## 8. Pruebas de Migración SQLite (`onUpgrade`) con `sqflite_common_ffi`
- **Prohibido URI en memoria (`?mode=memory&cache=shared`):** En `sqflite_common_ffi` sobre Linux (runner de CI), abrir conexiones con `singleInstance: false` y rutas URI en memoria puede crear bases vacías aisladas en lugar de compartir el estado entre versiones.
- **Archivo físico temporal y cierre previo obligatorio:** Toda prueba de migración de esquema debe:
  1. Crear un directorio temporal con `Directory.systemTemp.createTempSync(...)` y usar un archivo `.db` físico dentro de él.
  2. Insertar los datos semilla en la versión anterior (`dbOld`) y ejecutar `await dbOld.close()` antes de abrir la nueva versión con `DatabaseHelper.openTestDatabase(...)`.
  3. Limpiar el directorio temporal en un bloque `finally` (`deleteSync(recursive: true)`).
- **Prohibido `SqliteTestHarness` (`sqflite_common_ffi`) dentro de `testWidgets`:** `sqflite_common_ffi` ejecuta I/O en un *Isolate* real fuera de la zona `FakeAsync` de `testWidgets`, causando deadlocks o carreras con `pump()`. En pruebas de widgets usar siempre un repositorio en memoria (`_InMemory*Repository`); reservar `SqliteTestHarness` para pruebas `test()` de persistencia y migración.
