import 'dart:io';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gastoscan_ai/data/repositories/gasto_repository.dart';
import 'package:gastoscan_ai/services/backup_zip_service.dart';
import 'package:gastoscan_ai/services/connectivity_service.dart';
import 'package:gastoscan_ai/services/sync_coordinator.dart';
import 'package:gastoscan_ai/services/sync_service.dart';
import 'package:gastoscan_ai/ui/screens/backup_restore_screen.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../helpers/test_database_harness.dart';

class _NoopSyncService extends Fake implements SyncService {
  @override
  User? get currentUser => null;
}

class _FakeConnectivity extends Fake implements ConnectivityService {
  @override
  Future<bool> isConnected() async => true;
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() predicate, {
  int maxAttempts = 60,
}) async {
  for (var i = 0; i < maxAttempts; i++) {
    await tester.pump();
    if (predicate()) return;
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
  }
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('BackupRestoreScreen Widget Tests', () {
    testWidgets('renderiza en 360 dp, exporta .zip y muestra aviso de archivo sin cifrar', (tester) async {
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final tempRoot = Directory.systemTemp.createTempSync('rm_backup_ui_export_');
      addTearDown(() {
        if (tempRoot.existsSync()) {
          tempRoot.deleteSync(recursive: true);
        }
      });

      final harness = SqliteTestHarness();
      await tester.runAsync(() async {
        await harness.setUp();
        await harness.insertGastoFixture(uuid: 'u-ui-export-1', comercio: 'Farmatodo');
      });
      addTearDown(() async {
        await tester.runAsync(() => harness.tearDown());
      });

      final repo = GastoRepository(dbHelper: harness.dbHelper);
      final coordinator = SyncCoordinator(
        syncService: _NoopSyncService(),
        repository: repo,
        connectivityService: _FakeConnectivity(),
      );
      final service = BackupZipService(
        repository: repo,
        syncCoordinator: coordinator,
        appDocsDirProvider: () async => tempRoot,
        tempDirProvider: () async => tempRoot,
        useIsolate: false,
      );

      File? sharedFile;

      await tester.pumpWidget(
        MaterialApp(
          home: BackupRestoreScreen(
            backupService: service,
            isGoogleUserOverride: false,
            shareZipFile: (file) async {
              sharedFile = file;
            },
          ),
        ),
      );
      await _pumpUntil(
        tester,
        () => find.textContaining('1 gastos').evaluate().isNotEmpty,
      );

      expect(find.text('Crear respaldo completo'), findsOneWidget);
      expect(find.textContaining('.zip no va cifrado'), findsOneWidget);
      expect(find.textContaining('Modo sin cuenta'), findsOneWidget);

      await tester.tap(find.byKey(const Key('backup_export_btn')));
      await _pumpUntil(tester, () => sharedFile != null);

      expect(sharedFile, isNotNull);
      expect(sharedFile!.existsSync(), isTrue);
    });

    testWidgets('flujo completo de vista previa, restauración y CTA Sincronizar ahora', (tester) async {
      tester.view.physicalSize = const Size(360, 740);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final tempRoot = Directory.systemTemp.createTempSync('rm_backup_ui_restore_');
      addTearDown(() {
        if (tempRoot.existsSync()) {
          tempRoot.deleteSync(recursive: true);
        }
      });

      final srcDocs = Directory(p.join(tempRoot.path, 'src'))..createSync();
      final dstDocs = Directory(p.join(tempRoot.path, 'dst'))..createSync();
      final tmpDir = Directory(p.join(tempRoot.path, 'tmp'))..createSync();

      late String zipPath;

      // 1. Generar ZIP real desde BD origen dentro de runAsync
      await tester.runAsync(() async {
        final srcHarness = SqliteTestHarness();
        await srcHarness.setUp();
        try {
          await srcHarness.insertGastoFixture(uuid: 'u-ui-res-1', comercio: 'Excelsior');
          await srcHarness.insertGastoFixture(uuid: 'u-ui-res-2', comercio: 'Bodega');
          final srcRepo = GastoRepository(dbHelper: srcHarness.dbHelper);
          final srcCoordinator = SyncCoordinator(
            syncService: _NoopSyncService(),
            repository: srcRepo,
            connectivityService: _FakeConnectivity(),
          );
          final srcService = BackupZipService(
            repository: srcRepo,
            syncCoordinator: srcCoordinator,
            appDocsDirProvider: () async => srcDocs,
            tempDirProvider: () async => tmpDir,
            useIsolate: false,
          );
          final res = await srcService.exportBackupToZip();
          zipPath = res.zipFile.path;
        } finally {
          await srcHarness.tearDown();
        }
      });

      // 2. Abrir BD destino limpia y restaurar desde la UI
      final dstHarness = SqliteTestHarness();
      await tester.runAsync(() => dstHarness.setUp());
      addTearDown(() async {
        await tester.runAsync(() => dstHarness.tearDown());
      });

      final repo = GastoRepository(dbHelper: dstHarness.dbHelper);
      final coordinator = SyncCoordinator(
        syncService: _NoopSyncService(),
        repository: repo,
        connectivityService: _FakeConnectivity(),
      );
      final service = BackupZipService(
        repository: repo,
        syncCoordinator: coordinator,
        appDocsDirProvider: () async => dstDocs,
        tempDirProvider: () async => tmpDir,
        useIsolate: false,
      );

      bool providersReloaded = false;
      bool syncTriggered = false;

      await tester.pumpWidget(
        MaterialApp(
          home: BackupRestoreScreen(
            backupService: service,
            isGoogleUserOverride: true,
            pickZipPath: () async => zipPath,
            onRestoreCompleted: () async {
              providersReloaded = true;
            },
            onSyncNow: () async {
              syncTriggered = true;
            },
          ),
        ),
      );
      await _pumpUntil(
        tester,
        () => find.textContaining('0 gastos').evaluate().isNotEmpty,
      );

      await tester.ensureVisible(find.byKey(const Key('backup_pick_zip_btn')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('backup_pick_zip_btn')));
      await _pumpUntil(
        tester,
        () => find.text('Vista previa del respaldo').evaluate().isNotEmpty,
      );

      expect(find.text('Vista previa del respaldo'), findsOneWidget);
      expect(find.byKey(const Key('backup_preview_new_gastos')), findsOneWidget);

      await tester.ensureVisible(find.byKey(const Key('backup_confirm_restore_btn')));
      await tester.pump();
      await tester.tap(find.byKey(const Key('backup_confirm_restore_btn')));
      await _pumpUntil(
        tester,
        () => find.byKey(const Key('backup_done_title')).evaluate().isNotEmpty,
      );

      expect(providersReloaded, isTrue);
      expect(find.text('2 gastos restaurados'), findsOneWidget);

      await tester.tap(find.byKey(const Key('backup_sync_now_btn')));
      await _pumpUntil(tester, () => syncTriggered);

      expect(syncTriggered, isTrue);
    });
  });
}
