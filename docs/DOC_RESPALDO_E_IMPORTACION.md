# Respaldo Completo y Restauración (`BACKUP-01`)

> **Estado:** `Pendiente de validación 🧪` (CI verde: `build 784 · run #779`, run `50976098020`, SHA `19519d9`).
> **Versión:** `1.7.0+5` · **Esquema SQLite:** `v20` (sin migración nueva).
> **Panel web:** fuera de alcance en v1 (aprobado por César el 21/12/2026).

---

## 1. Arquitectura y Decisiones Técnicas

### 1.1. Fix previo de sincronización (`33c29df`, build `774`)
- `SyncService` (`lib/services/sync_service.dart:569-642`) ahora actualiza `localGasto` en memoria tras reparar `firestore_id` y pasa `firestoreId` + `actualizadoEn` remotos en `AccionReconciliacion.marcarSynced`.
- `DatabaseHelper.updateGastoSyncStatus` (`lib/data/datasources/local/database_helper.dart:824-843`) ya no sobrescribe `firestore_id` con `NULL` y persiste `actualizado_en`.
- `DatabaseHelper._onOpen` ejecuta un backfill idempotente (`repararFirestoreIdsSincronizados`) para filas ya marcadas con `synced = 1` y `firestore_id IS NULL`.

### 1.2. Formato del respaldo `.zip` (`v1`)
- `manifest.json`: `formato: "rindemas-respaldo"`, `version_formato: 1`, `esquema_sqlite` dinámico (`PRAGMA user_version`), `app_version`, `exportado_en` UTC, `conteos` y `datos_sha256`.
- `datos.json`: gastos activos (con `items` anidados desde `items_gasto`, sin `id`, `synced`, `firestore_id`, `eliminado_en` ni rutas absolutas), `categorias`, `presupuestos_mensuales` agrupados por `(anio, mes)`, `shopping_items` con `gasto_uuid`, `habito_dias` activos y `habito_meta`.
- `fotos/<uuid>.<ext>`: comprobantes locales con verificación SHA-256. Al restaurar se guardan como `recibo_r_<uuid>.<ext>` (limpiados por `ImageService.limpiarArchivosApp`, fuera de la regex `^recibo_(\d+)\.ext$` de `ReceiptPhotoRegistry`).

### 1.3. Fusión idempotente y concurrencia
- Toda fila restaurada entra con `synced = 0` y `firestore_id = NULL`.
- `SyncCoordinator.runWithSyncPaused` (`lib/services/sync_coordinator.dart:164-179`) pausa la sincronización automática durante exportaciones y restauraciones.
- Los presupuestos se evalúan por mes completo `(anio, mes)`: si un mes ya existe localmente en cualquiera de las dos tablas, no se mezcla.
- Los gastos borrados localmente no se reviven ni reciben fotos salvo que el usuario active explícitamente el interruptor en la vista previa.
- El empaquetado y la validación contra ZIP hostil (zip-slip, symlinks, duplicados, entradas ajenas, bombas ZIP y SHA-256) corren en `Isolate.run`, separados de las transacciones `sqflite` del hilo principal.

---

## 2. Archivos Principales

| Capa | Archivo | Responsabilidad |
|---|---|---|
| Dominio | `lib/domain/backup/backup_format.dart` | DTOs, límites de seguridad y parser estricto |
| Dominio | `lib/domain/backup/backup_restore_plan.dart` | Plan puro de fusión idempotente y resultado |
| Datos | `lib/data/datasources/local/database_helper.dart` | `exportarSnapshotRespaldo`, `leerEstadoLocalParaRespaldo`, `importarRespaldo` |
| Servicio | `lib/services/backup_zip_service.dart` | Streaming ZIP en `Isolate`, SHA-256, rollback de fotos y limpieza |
| Sync | `lib/services/sync_coordinator.dart` | `runWithSyncPaused` |
| UI | `lib/ui/screens/backup_restore_screen.dart` | Pantalla de exportar, vista previa y resultado |
| Acceso | `lib/ui/screens/more_screen.dart` | Fila `Respaldo y restauración (.zip)` en `Preferencias y datos` |

---

## 3. Guía de Pruebas en Dispositivo (`Rinde Más Dev`)

> **Paquete de prueba:** `Rinde Más Dev` (`rindemas-dev-apk`) — `build 784 · run #779` (run `50976098020`, SHA `19519d9`, `v1.7.0+5`).

1. **Acceso:** abrir pestaña **Más** → tocar **Preferencias y datos** → tocar **Respaldo y restauración (.zip)** (`lib/ui/screens/more_screen.dart:1391-1431`).
2. **Exportar respaldo:** verificar el aviso *"El archivo .zip no va cifrado"*, probar los interruptores **Incluir comprobantes** e **Incluir textos de búsqueda (OCR)** y pulsar **Exportar y compartir (.zip)** (`lib/ui/screens/backup_restore_screen.dart:693-717`). Guardar el `.zip` en Google Drive o en *Descargas*.
3. **Vista previa y fusión idempotente:** en la misma pantalla, pulsar **Seleccionar archivo (.zip)** (`lib/ui/screens/backup_restore_screen.dart:748-769`) y elegir el `.zip` recién creado. Verificar que muestra `0` gastos nuevos y el conteo exacto en *Ya existen en este teléfono (se omiten)* con botón deshabilitado **Todo ya está al día**.
4. **Restauración real:** borrar un gasto o probar en otra instalación limpia de `Rinde Más Dev`, seleccionar el `.zip`, confirmar la vista previa (probar el interruptor *Revivir N gastos borrados* si borraste uno localmente) y pulsar **Restaurar N gastos** (`lib/ui/screens/backup_restore_screen.dart:937-965`).
5. **Post-restauración:** verificar que los gastos, comprobantes, presupuestos, lista de compras y hábitos aparecen de inmediato en Inicio/Historial/Galería. Con cuenta Google, tocar **Sincronizar ahora** (`lib/ui/screens/backup_restore_screen.dart:1060-1077`) y confirmar que no duplica registros.
