import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/constants/app_colors.dart';
import '../../core/utils/date_formatter.dart';
import '../../domain/backup/backup_format.dart';
import '../../domain/backup/backup_restore_plan.dart';
import '../../providers/gasto_provider.dart';
import '../../providers/habitos_provider.dart';
import '../../services/backup_zip_service.dart';
import '../../services/device_file_saver.dart';
import '../../services/export_service.dart';
import '../../services/sync_coordinator.dart';
import 'csv_import_screen.dart';

enum _BackupStep { hub, preview, done }

class _LocalBackupSummary {
  final int gastos;
  final int presupuestos;
  final int shoppingItems;
  final int habitoDias;
  final int photosCount;
  final int photosBytes;

  const _LocalBackupSummary({
    required this.gastos,
    required this.presupuestos,
    required this.shoppingItems,
    required this.habitoDias,
    required this.photosCount,
    required this.photosBytes,
  });
}

/// Pantalla de Respaldo y Restauración completa (`.zip`) — `BACKUP-01`.
class BackupRestoreScreen extends StatefulWidget {
  final BackupZipService? backupService;
  final Future<String?> Function()? pickZipPath;
  final Future<void> Function(File zipFile)? shareZipFile;
  final Future<bool> Function(File zipFile)? saveZipToDevice;
  final bool? isGoogleUserOverride;
  final Future<void> Function()? onSyncNow;
  final Future<void> Function()? onRestoreCompleted;

  const BackupRestoreScreen({
    super.key,
    this.backupService,
    this.pickZipPath,
    this.shareZipFile,
    this.saveZipToDevice,
    this.isGoogleUserOverride,
    this.onSyncNow,
    this.onRestoreCompleted,
  });

  @override
  State<BackupRestoreScreen> createState() => _BackupRestoreScreenState();
}

class _BackupRestoreScreenState extends State<BackupRestoreScreen> {
  static const int _sparkQuotaWarningThreshold = 5000;

  late final BackupZipService _service;

  _BackupStep _step = _BackupStep.hub;
  bool _includePhotos = true;
  bool _includeOcrText = true;
  bool _reviveDeletedLocal = false;
  bool _isBusy = false;
  String? _busyMessage;
  bool _isLoadingSummary = true;
  _LocalBackupSummary? _summary;

  BackupInspectionResult? _inspection;
  BackupRestoreResult? _restoreResult;
  String? _tempPickedZipToClean;

  @override
  void initState() {
    super.initState();
    _service = widget.backupService ??
        BackupZipService(
          appVersionProvider: _readAppVersion,
        );
    _loadLocalSummary();
  }

  @override
  void dispose() {
    _cleanupPickedTempFile();
    super.dispose();
  }

  static Future<String> _readAppVersion() async {
    try {
      final info = await PackageInfo.fromPlatform();
      return '${info.version}+${info.buildNumber}';
    } catch (_) {
      return '1.7.0';
    }
  }

  bool get _isGoogleUser {
    if (widget.isGoogleUserOverride != null) {
      return widget.isGoogleUserOverride!;
    }
    try {
      final user = FirebaseAuth.instance.currentUser;
      return user != null && !user.isAnonymous;
    } catch (_) {
      return false;
    }
  }

  Future<void> _loadLocalSummary() async {
    try {
      final snapshot = await _service.exportBackupToZipSummaryOnly();
      if (!mounted) return;
      setState(() {
        _summary = snapshot;
        _isLoadingSummary = false;
      });
    } catch (e) {
      debugPrint('BackupRestoreScreen: Error cargando resumen local: $e');
      if (!mounted) return;
      setState(() {
        _isLoadingSummary = false;
      });
    }
  }

  String _formatEstimatedSize() {
    final s = _summary;
    if (s == null) return '—';
    final jsonBytes = (s.gastos * 520) + (_includeOcrText ? s.gastos * 380 : 0) + 4096;
    final totalBytes = jsonBytes + (_includePhotos ? s.photosBytes : 0);
    final mb = totalBytes / (1024 * 1024);
    if (mb >= 10) return '~${mb.round()} MB';
    if (mb >= 0.1) return '~${mb.toStringAsFixed(1)} MB';
    return '<0.1 MB';
  }

  Future<void> _exportBackup({required bool saveToDevice}) async {
    if (_isBusy) return;
    setState(() {
      _isBusy = true;
      _busyMessage = 'Empaquetando respaldo (.zip)…';
    });

    try {
      final res = await _service.exportBackupToZip(
        includePhotos: _includePhotos,
        includeOcrText: _includeOcrText,
      );
      if (!mounted) return;

      final fileName = p.basename(res.zipFile.path);
      bool savedOnDevice = false;

      if (saveToDevice) {
        if (widget.saveZipToDevice != null) {
          savedOnDevice = await widget.saveZipToDevice!(res.zipFile);
          if (!savedOnDevice) return;
        } else {
          final saved = await DeviceFileSaver.saveFileToDevice(
            sourcePath: res.zipFile.path,
            fileName: fileName,
            mimeType: 'application/zip',
          );
          if (!mounted) return;
          if (saved == false) return;
          if (saved == true) {
            savedOnDevice = true;
          } else {
            // Fallback a SharePlus si el canal nativo no está disponible
            await SharePlus.instance.share(
              ShareParams(
                files: [XFile(res.zipFile.path, mimeType: 'application/zip')],
                subject: 'Respaldo Rinde Más - $fileName',
              ),
            );
          }
        }
      } else if (widget.shareZipFile != null) {
        await widget.shareZipFile!(res.zipFile);
      } else {
        await SharePlus.instance.share(
          ShareParams(
            files: [
              XFile(
                res.zipFile.path,
                mimeType: 'application/zip',
              ),
            ],
            subject: 'Respaldo Rinde Más - $fileName',
          ),
        );
      }

      if (!mounted) return;
      final extra = res.photosMissing > 0
          ? ' (${res.photosMissing} foto(s) locales no encontradas).'
          : '.';
      final prefix = savedOnDevice ? 'Respaldo guardado' : 'Respaldo listo';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '$prefix: ${res.manifest.conteos['gastos'] ?? 0} gastos y ${res.photosExported} comprobantes$extra',
          ),
        ),
      );
    } on BackupFormatException catch (e) {
      if (!mounted) return;
      _showError(e.userMessage);
    } catch (e) {
      debugPrint('BackupRestoreScreen: Error exportando respaldo: $e');
      if (!mounted) return;
      _showError('No se pudo crear el archivo de respaldo. Intenta de nuevo.');
    } finally {
      if (mounted) {
        setState(() {
          _isBusy = false;
          _busyMessage = null;
        });
      }
    }
  }

  Future<String?> _pickZipFile() async {
    if (widget.pickZipPath != null) {
      return await widget.pickZipPath!();
    }
    const zipGroup = XTypeGroup(
      label: 'Respaldo Rinde Más (.zip)',
      extensions: <String>['zip'],
      mimeTypes: <String>[
        'application/zip',
        'application/x-zip-compressed',
        'application/octet-stream',
      ],
    );
    final XFile? picked = await openFile(acceptedTypeGroups: const <XTypeGroup>[zipGroup]);
    if (picked == null) return null;

    if (picked.path.isNotEmpty && File(picked.path).existsSync()) {
      return picked.path;
    }

    // Fallback seguro si el proveedor Android devuelve un stream sin ruta directa legible
    final tempDir = await getTemporaryDirectory();
    final localCopyPath = p.join(
      tempDir.path,
      'picked_backup_${DateTime.now().microsecondsSinceEpoch}.zip',
    );
    final outFile = File(localCopyPath);
    final sink = outFile.openWrite();
    try {
      await sink.addStream(picked.openRead());
      await sink.flush();
    } finally {
      await sink.close();
    }
    _tempPickedZipToClean = localCopyPath;
    return localCopyPath;
  }

  void _cleanupPickedTempFile() {
    final path = _tempPickedZipToClean;
    _tempPickedZipToClean = null;
    if (path == null) return;
    try {
      final f = File(path);
      if (f.existsSync()) {
        f.deleteSync();
      }
    } catch (e) {
      debugPrint('BackupRestoreScreen: No se pudo limpiar ZIP temporal: $e');
    }
  }

  Future<void> _selectAndInspectZip() async {
    if (_isBusy) return;
    _cleanupPickedTempFile();

    setState(() {
      _isBusy = true;
      _busyMessage = 'Validando archivo de respaldo…';
    });

    try {
      final zipPath = await _pickZipFile();
      if (!mounted) return;
      if (zipPath == null || zipPath.trim().isEmpty) {
        setState(() {
          _isBusy = false;
          _busyMessage = null;
        });
        return;
      }

      final inspection = await _service.inspectBackupZip(
        zipPath,
        reviveDeletedLocal: false,
      );
      if (!mounted) return;
      setState(() {
        _inspection = inspection;
        _reviveDeletedLocal = false;
        _step = _BackupStep.preview;
        _isBusy = false;
        _busyMessage = null;
      });
    } on BackupFormatException catch (e) {
      _cleanupPickedTempFile();
      if (!mounted) return;
      setState(() {
        _isBusy = false;
        _busyMessage = null;
      });
      _showError(e.userMessage);
    } catch (e) {
      debugPrint('BackupRestoreScreen: Error inspeccionando ZIP: $e');
      _cleanupPickedTempFile();
      if (!mounted) return;
      setState(() {
        _isBusy = false;
        _busyMessage = null;
      });
      _showError('No se pudo leer el archivo seleccionado. Verifica que sea un .zip de Rinde Más.');
    }
  }

  Future<void> _toggleReviveDeleted(bool value) async {
    final current = _inspection;
    if (current == null || _isBusy) return;
    setState(() {
      _reviveDeletedLocal = value;
    });
    try {
      final updated = await _service.inspectBackupZip(
        current.zipPath,
        reviveDeletedLocal: value,
      );
      if (!mounted) return;
      setState(() {
        _inspection = updated;
      });
    } catch (e) {
      debugPrint('BackupRestoreScreen: Error recalculando vista previa: $e');
    }
  }

  Future<void> _confirmRestore() async {
    final inspection = _inspection;
    if (inspection == null || _isBusy) return;

    setState(() {
      _isBusy = true;
      _busyMessage = 'Restaurando datos y comprobantes…';
    });

    try {
      final result = await _service.restoreBackupFromZip(
        inspection.zipPath,
        reviveDeletedLocal: _reviveDeletedLocal,
      );
      await _invalidateAppProviders();
      _cleanupPickedTempFile();

      if (!mounted) return;
      setState(() {
        _restoreResult = result;
        _step = _BackupStep.done;
        _isBusy = false;
        _busyMessage = null;
      });
      await _loadLocalSummary();
    } on BackupFormatException catch (e) {
      if (!mounted) return;
      setState(() {
        _isBusy = false;
        _busyMessage = null;
      });
      _showError(e.userMessage);
    } catch (e) {
      debugPrint('BackupRestoreScreen: Error restaurando respaldo: $e');
      if (!mounted) return;
      setState(() {
        _isBusy = false;
        _busyMessage = null;
      });
      _showError('No se pudo completar la restauración. Tus datos actuales permanecen intactos.');
    }
  }

  Future<void> _invalidateAppProviders() async {
    if (widget.onRestoreCompleted != null) {
      await widget.onRestoreCompleted!();
      return;
    }
    if (!mounted) return;
    try {
      final gastoProvider = Provider.of<GastoProvider>(context, listen: false);
      await gastoProvider.cargarDatos();
    } catch (e) {
      debugPrint('BackupRestoreScreen: GastoProvider no disponible para recarga: $e');
    }
    if (!mounted) return;
    try {
      final habitosProvider = Provider.of<HabitosProvider>(context, listen: false);
      await habitosProvider.cargarDatos();
    } catch (e) {
      debugPrint('BackupRestoreScreen: HabitosProvider no disponible para recarga: $e');
    }
  }

  Future<void> _triggerManualSync() async {
    if (_isBusy) return;
    setState(() {
      _isBusy = true;
      _busyMessage = 'Sincronizando con tu cuenta de Google…';
    });
    try {
      if (widget.onSyncNow != null) {
        await widget.onSyncNow!();
      } else {
        await SyncCoordinator.instance.request(SyncTrigger.manual, forzar: true);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Sincronización completada.')),
      );
      setState(() {
        _step = _BackupStep.hub;
      });
    } catch (e) {
      debugPrint('BackupRestoreScreen: Error al sincronizar tras restaurar: $e');
      if (!mounted) return;
      _showError('No se pudo sincronizar ahora. Puedes intentarlo más tarde desde Más.');
    } finally {
      if (mounted) {
        setState(() {
          _isBusy = false;
          _busyMessage = null;
        });
      }
    }
  }

  void _showError(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: AppColors.errorStrong,
      ),
    );
  }

  Future<void> _exportarMesCsv() async {
    try {
      final gastoProvider = Provider.of<GastoProvider>(context, listen: false);
      final gastosMes = gastoProvider.gastos;
      if (gastosMes.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No hay gastos en este mes para exportar.')),
        );
        return;
      }
      final csvContent = ExportService.generateCsvData(gastosMes);
      final mes = DateFormatter.getMonthName(gastoProvider.selectedMonth);
      final anio = gastoProvider.selectedYear;
      await ExportService.exportAndShare(
        content: csvContent,
        filename: 'gastos_${mes}_$anio.csv',
        mimeType: 'text/csv',
      );
    } catch (e) {
      debugPrint('BackupRestoreScreen: Error exportando CSV mensual: $e');
      if (!mounted) return;
      _showError('No se pudo exportar el reporte CSV del mes.');
    }
  }

  Future<void> _exportarMesMarkdown() async {
    try {
      final gastoProvider = Provider.of<GastoProvider>(context, listen: false);
      final gastosMes = gastoProvider.gastos;
      if (gastosMes.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('No hay gastos en este mes para exportar.')),
        );
        return;
      }
      final mes = DateFormatter.getMonthName(gastoProvider.selectedMonth);
      final anio = gastoProvider.selectedYear;
      final mdContent = ExportService.generateMarkdownReport(gastosMes, periodo: '$mes $anio');
      await ExportService.exportAndShare(
        content: mdContent,
        filename: 'reporte_${mes}_$anio.md',
        mimeType: 'text/markdown',
      );
    } catch (e) {
      debugPrint('BackupRestoreScreen: Error exportando Markdown mensual: $e');
      if (!mounted) return;
      _showError('No se pudo exportar el reporte en texto del mes.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final String title;
    switch (_step) {
      case _BackupStep.hub:
        title = 'Respaldo y restauración';
        break;
      case _BackupStep.preview:
        title = 'Vista previa del respaldo';
        break;
      case _BackupStep.done:
        title = 'Restauración completada';
        break;
    }

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: Text(title),
        leading: _step == _BackupStep.done
            ? null
            : IconButton(
                icon: const Icon(Icons.arrow_back),
                onPressed: _isBusy
                    ? null
                    : () {
                        if (_step == _BackupStep.preview) {
                          _cleanupPickedTempFile();
                          setState(() {
                            _step = _BackupStep.hub;
                            _inspection = null;
                          });
                        } else {
                          Navigator.of(context).maybePop();
                        }
                      },
              ),
      ),
      body: Stack(
        children: [
          SafeArea(
            top: false,
            child: SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 40),
              child: _buildBodyForStep(),
            ),
          ),
          if (_isBusy)
            Positioned.fill(
              child: ColoredBox(
                color: Colors.black.withValues(alpha: 0.35),
                child: Center(
                  child: Container(
                    margin: const EdgeInsets.symmetric(horizontal: 28),
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const CircularProgressIndicator(color: AppColors.textPrimary),
                        const SizedBox(height: 14),
                        Text(
                          _busyMessage ?? 'Procesando…',
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textPrimary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildBodyForStep() {
    switch (_step) {
      case _BackupStep.hub:
        return _buildHubView();
      case _BackupStep.preview:
        return _buildPreviewView();
      case _BackupStep.done:
        return _buildDoneView();
    }
  }

  Widget _buildHubView() {
    final s = _summary;
    final subtitleSummary = _isLoadingSummary
        ? 'Calculando registros locales…'
        : s == null
            ? 'Gastos, presupuestos, lista y hábitos'
            : '${s.gastos} gastos · ${s.presupuestos} presupuestos · lista · hábitos';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Tarjeta Exportar
        _surfaceCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Crear respaldo completo',
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          subtitleSummary,
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: AppColors.cardLighter,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      _formatEstimatedSize(),
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
              const Divider(height: 22, color: AppColors.divider),
              SwitchListTile(
                key: const Key('backup_switch_photos'),
                contentPadding: EdgeInsets.zero,
                activeThumbColor: AppColors.primary,
                activeTrackColor: AppColors.textPrimary,
                title: const Text(
                  'Incluir comprobantes',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textPrimary,
                  ),
                ),
                subtitle: Text(
                  s == null ? 'Fotos locales de tus facturas' : '${s.photosCount} fotos locales',
                  style: const TextStyle(fontSize: 11, color: AppColors.textSecondary),
                ),
                value: _includePhotos,
                onChanged: (v) => setState(() => _includePhotos = v),
              ),
              const Divider(height: 8, color: AppColors.divider),
              SwitchListTile(
                key: const Key('backup_switch_ocr'),
                contentPadding: EdgeInsets.zero,
                activeThumbColor: AppColors.primary,
                activeTrackColor: AppColors.textPrimary,
                title: const Text(
                  'Incluir textos de búsqueda (OCR)',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textPrimary,
                  ),
                ),
                subtitle: const Text(
                  'Conserva búsqueda profunda en facturas',
                  style: TextStyle(fontSize: 11, color: AppColors.textSecondary),
                ),
                value: _includeOcrText,
                onChanged: (v) => setState(() => _includeOcrText = v),
              ),
              const SizedBox(height: 10),
              // Aviso explícito sin cifrar
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppColors.primaryLight.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.primaryDark),
                ),
                child: const Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.warning_amber_rounded, size: 18, color: AppColors.textPrimary),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'El archivo .zip no va cifrado y contiene tu historial financiero. Guárdalo en un lugar privado.',
                        style: TextStyle(fontSize: 11.5, color: AppColors.textPrimary, height: 1.3),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              ElevatedButton.icon(
                key: const Key('backup_save_device_btn'),
                onPressed: _isBusy ? null : () => _exportBackup(saveToDevice: true),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  foregroundColor: AppColors.textPrimary,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: const BorderSide(color: AppColors.primaryDark),
                  ),
                ),
                icon: const Icon(Icons.save_alt_outlined, size: 18, color: AppColors.textPrimary),
                label: const Text(
                  'Guardar en el teléfono (.zip)',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.bold,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                key: const Key('backup_export_btn'),
                onPressed: _isBusy ? null : () => _exportBackup(saveToDevice: false),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.textPrimary,
                  padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 14),
                  side: const BorderSide(color: AppColors.border),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                icon: const Icon(Icons.share_outlined, size: 17, color: AppColors.textPrimary),
                label: const Text(
                  'Compartir (.zip)',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // Tarjeta Restaurar
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppColors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Restaurar desde respaldo',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                'Solo agrega lo que falta en este teléfono. Nunca borra tus gastos ni presupuestos actuales.',
                style: TextStyle(fontSize: 12, color: AppColors.textSecondary, height: 1.35),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                key: const Key('backup_pick_zip_btn'),
                onPressed: _isBusy ? null : _selectAndInspectZip,
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.textPrimary,
                  padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
                  side: const BorderSide(color: AppColors.textPrimary),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                icon: const Icon(Icons.folder_open_outlined, size: 18, color: AppColors.textPrimary),
                label: const Text(
                  'Seleccionar archivo (.zip)',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // Tarjeta Importación CSV / Excel (BACKUP-02)
        _surfaceCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Importar desde CSV / Excel',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                'Migra gastos históricos desde plantilla oficial o Excel (.csv) con tasas BCV desde 2023 y vista previa por lotes.',
                style: TextStyle(fontSize: 12, color: AppColors.textSecondary, height: 1.35),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                key: const Key('backup_open_csv_import_btn'),
                onPressed: _isBusy
                    ? null
                    : () {
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (_) => const CsvImportScreen(),
                          ),
                        );
                      },
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.textPrimary,
                  padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
                  side: const BorderSide(color: AppColors.border),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                icon: const Icon(Icons.table_chart_outlined, size: 18, color: AppColors.textPrimary),
                label: const Text(
                  'Importar CSV o descargar plantilla',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // Tarjeta Reportes del mes (Excel CSV / Texto MD)
        _surfaceCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Exportar reporte del mes',
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              const Text(
                'Genera un resumen rápido del mes activo para abrir en Excel o compartir en texto.',
                style: TextStyle(fontSize: 12, color: AppColors.textSecondary, height: 1.35),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      key: const Key('backup_monthly_csv_btn'),
                      onPressed: _isBusy ? null : _exportarMesCsv,
                      icon: const Icon(Icons.table_chart_outlined, size: 16, color: AppColors.textPrimary),
                      label: const FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          'Excel (.csv)',
                          style: TextStyle(color: AppColors.textPrimary, fontSize: 12, fontWeight: FontWeight.bold),
                        ),
                      ),
                      style: OutlinedButton.styleFrom(
                        side: const BorderSide(color: AppColors.border),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      key: const Key('backup_monthly_md_btn'),
                      onPressed: _isBusy ? null : _exportarMesMarkdown,
                      icon: const Icon(Icons.description_outlined, size: 16, color: AppColors.textPrimary),
                      label: const FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          'Texto (.md)',
                          style: TextStyle(color: AppColors.textPrimary, fontSize: 12, fontWeight: FontWeight.bold),
                        ),
                      ),
                      style: OutlinedButton.styleFrom(
                        side: const BorderSide(color: AppColors.border),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),

        if (!_isGoogleUser) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.cardLighter,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.border),
            ),
            child: const Text(
              'Modo sin cuenta: si después inicias sesión con Google eligiendo descartar datos locales, se perderá lo restaurado.',
              style: TextStyle(fontSize: 11.5, color: AppColors.textSpent, height: 1.35),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildPreviewView() {
    final inspection = _inspection;
    if (inspection == null) return const SizedBox.shrink();
    final plan = inspection.plan;
    final totalGastosAplicar = plan.gastosToInsert.length + plan.gastosToRevive.length;
    final exportDate = inspection.manifest.exportadoEn.length >= 10
        ? inspection.manifest.exportadoEn.substring(0, 10)
        : inspection.manifest.exportadoEn;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppColors.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Flexible(
                    child: Text(
                      'Archivo verificado (v${inspection.manifest.versionFormato})',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.bold,
                        color: AppColors.savingsReserve,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    exportDate,
                    style: const TextStyle(fontSize: 11.5, color: AppColors.textSecondary),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: _kpiBox(
                      key: const Key('backup_preview_new_gastos'),
                      value: '$totalGastosAplicar',
                      label: 'Gastos a restaurar',
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _kpiBox(
                      value: '${plan.totalPhotosToExtract}',
                      label: 'Comprobantes',
                    ),
                  ),
                ],
              ),
              const Divider(height: 22, color: AppColors.divider),
              _previewRow('Ya existen en este teléfono (se omiten)', '${plan.gastosAlreadyActive.length}'),
              _previewRow('Presupuestos mensuales nuevos', '${plan.presupuestosToInsert.length} meses'),
              _previewRow('Lista de compras', '${plan.shoppingItemsToInsert.length} ítems'),
              _previewRow('Días de hábito nuevos', '${plan.habitoDiasToInsert.length} días'),
              if (plan.remappedCategoriesCount > 0)
                _previewRow('Categorías normalizadas', '${plan.remappedCategoriesCount}'),
            ],
          ),
        ),

        if (plan.gastosDeletedLocal.isNotEmpty) ...[
          const SizedBox(height: 12),
          _surfaceCard(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            child: SwitchListTile(
              key: const Key('backup_switch_revive_deleted'),
              contentPadding: EdgeInsets.zero,
              activeThumbColor: AppColors.primary,
              activeTrackColor: AppColors.textPrimary,
              title: Text(
                'Revivir ${plan.gastosDeletedLocal.length} gastos borrados',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textPrimary,
                ),
              ),
              subtitle: const Text(
                'Están en este respaldo pero los borraste en este teléfono',
                style: TextStyle(fontSize: 11, color: AppColors.textSecondary),
              ),
              value: _reviveDeletedLocal,
              onChanged: _toggleReviveDeleted,
            ),
          ),
        ],

        const SizedBox(height: 12),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: AppColors.cardLighter,
            borderRadius: BorderRadius.circular(12),
          ),
          child: const Text(
            'No se borrará ni sobrescribirá ningún registro actual. Si un mes ya tiene presupuesto local, se conserva intacto.',
            style: TextStyle(fontSize: 11.5, color: AppColors.textSpent, height: 1.35),
          ),
        ),
        const SizedBox(height: 16),

        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: _isBusy
                    ? null
                    : () {
                        _cleanupPickedTempFile();
                        setState(() {
                          _step = _BackupStep.hub;
                          _inspection = null;
                        });
                      },
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.textPrimary,
                  padding: const EdgeInsets.symmetric(vertical: 13),
                  side: const BorderSide(color: AppColors.border),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                child: const Text('Cancelar', style: TextStyle(fontWeight: FontWeight.w600)),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              flex: 2,
              child: ElevatedButton(
                key: const Key('backup_confirm_restore_btn'),
                onPressed: (_isBusy || !plan.hasChanges) ? null : _confirmRestore,
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  foregroundColor: AppColors.textPrimary,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(vertical: 13, horizontal: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                    side: const BorderSide(color: AppColors.primaryDark),
                  ),
                ),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    !plan.hasChanges
                        ? 'Todo ya está al día'
                        : totalGastosAplicar > 0
                            ? 'Restaurar $totalGastosAplicar gastos'
                            : 'Aplicar respaldo',
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.bold,
                      color: AppColors.textPrimary,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildDoneView() {
    final res = _restoreResult;
    if (res == null) return const SizedBox.shrink();
    final totalGastos = res.gastosInserted + res.gastosRevived;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppColors.border),
          ),
          child: Column(
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: AppColors.success.withValues(alpha: 0.16),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.check, size: 28, color: AppColors.savingsReserve),
              ),
              const SizedBox(height: 10),
              Text(
                '$totalGastos gastos restaurados',
                key: const Key('backup_done_title'),
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '${res.photosAttached} comprobantes · ${res.presupuestosInserted} presupuestos · ${res.habitoDiasInserted} días de hábito',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        if (_isGoogleUser) ...[
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppColors.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Respaldo en tu cuenta de Google',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Los datos ya están en tu teléfono. Toca abajo para subirlos a tu cuenta y revisar si hubo cambios en otro dispositivo.',
                  style: TextStyle(fontSize: 12, color: AppColors.textSecondary, height: 1.35),
                ),
                if (totalGastos > _sparkQuotaWarningThreshold) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppColors.primaryLight.withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppColors.primaryDark),
                    ),
                    child: const Text(
                      'Este lote supera los 5.000 gastos. La sincronización en la nube puede tardar varios minutos y distribuirse en más de un intento.',
                      style: TextStyle(fontSize: 11.5, color: AppColors.textPrimary),
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                ElevatedButton(
                  key: const Key('backup_sync_now_btn'),
                  onPressed: _isBusy ? null : _triggerManualSync,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    foregroundColor: AppColors.textPrimary,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: const BorderSide(color: AppColors.primaryDark),
                    ),
                  ),
                  child: const Text(
                    'Sincronizar ahora',
                    style: TextStyle(fontWeight: FontWeight.bold, color: AppColors.textPrimary),
                  ),
                ),
                const SizedBox(height: 8),
                OutlinedButton(
                  onPressed: () => setState(() => _step = _BackupStep.hub),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.textPrimary,
                    padding: const EdgeInsets.symmetric(vertical: 11),
                    side: const BorderSide(color: AppColors.border),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  child: const Text('Hacerlo después', style: TextStyle(fontWeight: FontWeight.w600)),
                ),
              ],
            ),
          ),
        ] else ...[
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppColors.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Tus datos quedaron guardados localmente en este teléfono.',
                  style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
                ),
                const SizedBox(height: 12),
                ElevatedButton(
                  onPressed: () => setState(() => _step = _BackupStep.hub),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    foregroundColor: AppColors.textPrimary,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: const BorderSide(color: AppColors.primaryDark),
                    ),
                  ),
                  child: const Text(
                    'Listo',
                    style: TextStyle(fontWeight: FontWeight.bold, color: AppColors.textPrimary),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _surfaceCard({
    required Widget child,
    EdgeInsetsGeometry padding = const EdgeInsets.all(16),
  }) {
    return Material(
      color: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: AppColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: padding,
        child: child,
      ),
    );
  }

  Widget _kpiBox({Key? key, required String value, required String label}) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            value,
            key: key,
            style: const TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.w800,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: const TextStyle(fontSize: 11.5, color: AppColors.textSecondary),
          ),
        ],
      ),
    );
  }

  Widget _previewRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
            ),
          ),
          const SizedBox(width: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 120),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerRight,
              child: Text(
                value,
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: AppColors.textPrimary,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

extension _BackupSummaryExt on BackupZipService {
  Future<_LocalBackupSummary> exportBackupToZipSummaryOnly() async {
    final snapshot = await readLocalSnapshotForSummary();
    int photosCount = 0;
    int photosBytes = 0;
    for (final g in snapshot.gastos) {
      final path = g.localSourcePhotoPath;
      if (path == null || path.isEmpty) continue;
      final f = File(path);
      if (await f.exists()) {
        photosCount++;
        photosBytes += await f.length();
      }
    }
    return _LocalBackupSummary(
      gastos: snapshot.gastos.length,
      presupuestos: snapshot.presupuestos.length,
      shoppingItems: snapshot.shoppingItems.length,
      habitoDias: snapshot.habitoDias.length,
      photosCount: photosCount,
      photosBytes: photosBytes,
    );
  }
}
