import 'backup_format.dart';

/// Instantánea de claves existentes en SQLite para calcular el plan de fusión
/// antes de modificar la base de datos o mostrar la vista previa al usuario.
class BackupLocalState {
  /// Gastos locales activos (`eliminado_en IS NULL`): `uuid -> id`.
  final Map<String, int> activeGastoIdByUuid;

  /// Gastos locales activos cuya `ruta_foto_local` está vacía/nula o no apunta a un archivo existente.
  final Set<String> activeGastoUuidsWithoutPhoto;

  /// Gastos locales borrados lógicamente (`eliminado_en IS NOT NULL`): `uuid -> id`.
  final Map<String, int> deletedGastoIdByUuid;

  /// Meses (`YYYY-MM`) que ya tienen filas en `presupuestos_mensuales` o `presupuestos_categorias_mensuales`.
  final Set<String> existingBudgetMonths;

  /// Nombres canónicos ya presentes en la tabla `categorias`.
  final Set<String> existingCategorias;

  /// Claves `name_lower|created_at` ya presentes en `shopping_items`.
  final Set<String> existingShoppingKeys;

  /// Fechas `YYYY-MM-DD` ya presentes en `habito_dias` (activas o borradas).
  final Set<String> existingHabitoFechas;

  /// Claves ya presentes en `habito_meta`.
  final Set<String> existingHabitoMetaClaves;

  const BackupLocalState({
    required this.activeGastoIdByUuid,
    required this.activeGastoUuidsWithoutPhoto,
    required this.deletedGastoIdByUuid,
    required this.existingBudgetMonths,
    required this.existingCategorias,
    required this.existingShoppingKeys,
    required this.existingHabitoFechas,
    required this.existingHabitoMetaClaves,
  });
}

/// Plan puro y determinista de restauración aditiva/idempotente.
class BackupRestorePlan {
  final List<BackupGasto> gastosToInsert;
  final List<BackupGasto> gastosAlreadyActive;
  final List<BackupGasto> gastosDeletedLocal;
  final List<BackupGasto> gastosToRevive;

  /// Gastos locales activos sin foto que recibirán el comprobante desde el respaldo.
  /// Nunca incluye gastos borrados localmente.
  final List<BackupGasto> photoBackfillsForActiveGastos;

  final List<BackupPresupuestoMensual> presupuestosToInsert;
  final List<BackupPresupuestoMensual> presupuestosSkippedExistingMonth;
  final List<BackupCategoria> categoriasToInsert;
  final List<BackupShoppingItem> shoppingItemsToInsert;
  final List<BackupHabitoDia> habitoDiasToInsert;
  final List<BackupHabitoMeta> habitoMetaToInsert;
  final int remappedCategoriesCount;
  final List<String> warnings;

  const BackupRestorePlan({
    required this.gastosToInsert,
    required this.gastosAlreadyActive,
    required this.gastosDeletedLocal,
    required this.gastosToRevive,
    required this.photoBackfillsForActiveGastos,
    required this.presupuestosToInsert,
    required this.presupuestosSkippedExistingMonth,
    required this.categoriasToInsert,
    required this.shoppingItemsToInsert,
    required this.habitoDiasToInsert,
    required this.habitoMetaToInsert,
    required this.remappedCategoriesCount,
    required this.warnings,
  });

  /// Total de fotos que necesitan extraerse del ZIP (gastos nuevos + revividos + backfill de activos).
  int get totalPhotosToExtract {
    int count = 0;
    for (final g in gastosToInsert) {
      if (g.foto != null && g.foto!.isNotEmpty) count++;
    }
    for (final g in gastosToRevive) {
      if (g.foto != null && g.foto!.isNotEmpty) count++;
    }
    count += photoBackfillsForActiveGastos.length;
    return count;
  }

  /// Conjunto de `uuid` cuyas fotos deben extraerse del ZIP.
  Set<String> get targetPhotoUuids {
    final uuids = <String>{};
    for (final g in gastosToInsert) {
      if (g.foto != null && g.foto!.isNotEmpty) uuids.add(g.uuid);
    }
    for (final g in gastosToRevive) {
      if (g.foto != null && g.foto!.isNotEmpty) uuids.add(g.uuid);
    }
    for (final g in photoBackfillsForActiveGastos) {
      uuids.add(g.uuid);
    }
    return uuids;
  }

  bool get hasChanges =>
      gastosToInsert.isNotEmpty ||
      gastosToRevive.isNotEmpty ||
      photoBackfillsForActiveGastos.isNotEmpty ||
      presupuestosToInsert.isNotEmpty ||
      categoriasToInsert.isNotEmpty ||
      shoppingItemsToInsert.isNotEmpty ||
      habitoDiasToInsert.isNotEmpty ||
      habitoMetaToInsert.isNotEmpty;

  /// Calcula el plan puro de fusión sin efectos secundarios.
  factory BackupRestorePlan.compute({
    required BackupDocument document,
    required BackupLocalState localState,
    bool reviveDeletedLocal = false,
  }) {
    final gastosToInsert = <BackupGasto>[];
    final gastosAlreadyActive = <BackupGasto>[];
    final gastosDeletedLocal = <BackupGasto>[];
    final gastosToRevive = <BackupGasto>[];
    final photoBackfills = <BackupGasto>[];

    for (final g in document.gastos) {
      if (localState.activeGastoIdByUuid.containsKey(g.uuid)) {
        gastosAlreadyActive.add(g);
        if (localState.activeGastoUuidsWithoutPhoto.contains(g.uuid) &&
            g.foto != null &&
            g.foto!.isNotEmpty) {
          photoBackfills.add(g);
        }
      } else if (localState.deletedGastoIdByUuid.containsKey(g.uuid)) {
        gastosDeletedLocal.add(g);
        if (reviveDeletedLocal) {
          gastosToRevive.add(g);
        }
      } else {
        gastosToInsert.add(g);
      }
    }

    final presupuestosToInsert = <BackupPresupuestoMensual>[];
    final presupuestosSkipped = <BackupPresupuestoMensual>[];
    for (final p in document.presupuestos) {
      if (localState.existingBudgetMonths.contains(p.monthKey)) {
        presupuestosSkipped.add(p);
      } else {
        presupuestosToInsert.add(p);
      }
    }

    final categoriasToInsert = <BackupCategoria>[];
    for (final c in document.categorias) {
      if (!localState.existingCategorias.contains(c.nombre)) {
        categoriasToInsert.add(c);
      }
    }

    final shoppingToInsert = <BackupShoppingItem>[];
    final plannedShoppingKeys = <String>{...localState.existingShoppingKeys};
    for (final s in document.shoppingItems) {
      if (plannedShoppingKeys.add(s.dedupKey)) {
        shoppingToInsert.add(s);
      }
    }

    final habitoDiasToInsert = <BackupHabitoDia>[];
    for (final h in document.habitoDias) {
      if (!localState.existingHabitoFechas.contains(h.fecha)) {
        habitoDiasToInsert.add(h);
      }
    }

    final habitoMetaToInsert = <BackupHabitoMeta>[];
    for (final m in document.habitoMeta) {
      if (!localState.existingHabitoMetaClaves.contains(m.clave)) {
        habitoMetaToInsert.add(m);
      }
    }

    return BackupRestorePlan(
      gastosToInsert: gastosToInsert,
      gastosAlreadyActive: gastosAlreadyActive,
      gastosDeletedLocal: gastosDeletedLocal,
      gastosToRevive: gastosToRevive,
      photoBackfillsForActiveGastos: photoBackfills,
      presupuestosToInsert: presupuestosToInsert,
      presupuestosSkippedExistingMonth: presupuestosSkipped,
      categoriasToInsert: categoriasToInsert,
      shoppingItemsToInsert: shoppingToInsert,
      habitoDiasToInsert: habitoDiasToInsert,
      habitoMetaToInsert: habitoMetaToInsert,
      remappedCategoriesCount: document.remappedCategoriesCount,
      warnings: List.unmodifiable(document.warnings),
    );
  }
}

/// Resultado real aplicado dentro de la transacción SQLite.
class BackupRestoreResult {
  final int gastosInserted;
  final int gastosRevived;
  final int gastosSkippedActive;
  final int gastosSkippedDeleted;
  final int photosAttached;
  final int presupuestosInserted;
  final int presupuestosSkipped;
  final int categoriasInserted;
  final int shoppingItemsInserted;
  final int habitoDiasInserted;
  final int habitoMetaInserted;
  final Map<String, String> registeredPhotoPathsByUuid;

  const BackupRestoreResult({
    required this.gastosInserted,
    required this.gastosRevived,
    required this.gastosSkippedActive,
    required this.gastosSkippedDeleted,
    required this.photosAttached,
    required this.presupuestosInserted,
    required this.presupuestosSkipped,
    required this.categoriasInserted,
    required this.shoppingItemsInserted,
    required this.habitoDiasInserted,
    required this.habitoMetaInserted,
    required this.registeredPhotoPathsByUuid,
  });
}
