import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/constants/app_colors.dart';
import '../../core/constants/app_constants.dart';
import '../../core/utils/currency_formatter.dart';
import '../../domain/backup/csv_import_models.dart';
import '../../domain/backup/csv_import_parser.dart';
import '../../domain/backup/historical_rate_book.dart';
import '../../domain/monetary/rate_market.dart';
import '../../providers/gasto_provider.dart';
import '../../providers/habitos_provider.dart';
import '../../services/csv_import_service.dart';
import '../../services/device_file_saver.dart';
import '../../services/historical_rate_book_loader.dart';
import '../../services/sync_coordinator.dart';

enum _CsvStep { start, preview, done }

enum _PreviewFilter { all, ready, warnings, blocked }

/// Pantalla de Importación Masiva CSV y Plantilla Oficial (`BACKUP-02`).
class CsvImportScreen extends StatefulWidget {
  final CsvImportService? importService;
  final HistoricalRateBookLoader? rateLoader;
  final Future<({String name, Uint8List bytes})?> Function()? pickCsvFile;
  final Future<void> Function(String csvContent, String fileName)? shareTemplate;
  final bool? isGoogleUserOverride;
  final Future<void> Function()? onImportCompleted;
  final Future<void> Function()? onSyncNow;

  const CsvImportScreen({
    super.key,
    this.importService,
    this.rateLoader,
    this.pickCsvFile,
    this.shareTemplate,
    this.isGoogleUserOverride,
    this.onImportCompleted,
    this.onSyncNow,
  });

  @override
  State<CsvImportScreen> createState() => _CsvImportScreenState();
}

class _CsvImportScreenState extends State<CsvImportScreen> {
  static const int _pageSize = 50;

  late final CsvImportService _service;
  late final HistoricalRateBookLoader _rateLoader;

  _CsvStep _step = _CsvStep.start;
  bool _isBusy = false;
  String? _busyMessage;
  bool _cancelRequested = false;

  CsvImportUndoRecord? _undoRecord;

  // Estado del archivo CSV cargado en vista previa
  String _fileName = '';
  String _csvText = '';
  Set<String> _existingLocalUuids = const {};
  Map<String, int> _existingLocalSignatureCounts = const {};
  HistoricalRateBook? _rateBook;
  CsvParsePreview? _preview;

  bool _confirmReferenceRates = false;
  final Map<String, ManualDateRates> _manualRatesByDate = {};
  final Map<String, String> _categoryOverrides = {};
  _PreviewFilter _filter = _PreviewFilter.all;
  int _pageIndex = 0;

  CsvImportBatchResult? _batchResult;
  String? _importedDateRangeSummary;

  @override
  void initState() {
    super.initState();
    _service = widget.importService ?? CsvImportService();
    _rateLoader = widget.rateLoader ?? const HistoricalRateBookLoader();
    _loadUndoRecord();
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

  Future<void> _loadUndoRecord() async {
    final rec = await _service.readUndoRecord();
    if (!mounted) return;
    setState(() {
      _undoRecord = rec;
    });
  }

  Future<void> _shareOfficialTemplate() async {
    if (_isBusy) return;
    const fileName = 'Plantilla_RindeMas.csv';
    final content = CsvImportParser.generateOfficialTemplateCsv();

    try {
      if (widget.shareTemplate != null) {
        await widget.shareTemplate!(content, fileName);
      } else {
        final tempDir = await getTemporaryDirectory();
        final filePath = p.join(tempDir.path, fileName);
        final file = File(filePath);
        await file.writeAsString(content, flush: true);

        final saved = await DeviceFileSaver.saveFileToDevice(
          sourcePath: filePath,
          fileName: fileName,
          mimeType: 'text/csv',
        );
        if (!mounted) return;
        if (saved == true) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Plantilla guardada en tu teléfono.')),
          );
          return;
        }
        if (saved == false) return;

        await SharePlus.instance.share(
          ShareParams(
            files: [XFile(filePath, mimeType: 'text/csv')],
            subject: 'Plantilla oficial de importación - Rinde Más',
          ),
        );
      }
    } catch (e) {
      debugPrint('CsvImportScreen: Error compartiendo plantilla CSV: $e');
      if (!mounted) return;
      _showError('No se pudo compartir la plantilla CSV.');
    }
  }

  Future<void> _selectAndLoadCsv() async {
    if (_isBusy) return;
    setState(() {
      _isBusy = true;
      _busyMessage = 'Leyendo archivo CSV…';
    });

    try {
      ({String name, Uint8List bytes})? picked;
      if (widget.pickCsvFile != null) {
        picked = await widget.pickCsvFile!();
      } else {
        const csvGroup = XTypeGroup(
          label: 'Archivo CSV (.csv)',
          extensions: <String>['csv', 'txt'],
          mimeTypes: <String>['text/csv', 'text/comma-separated-values', 'text/plain'],
        );
        final XFile? file = await openFile(acceptedTypeGroups: const <XTypeGroup>[csvGroup]);
        if (file != null) {
          final bytes = await file.readAsBytes();
          picked = (name: file.name, bytes: bytes);
        }
      }

      if (!mounted) return;
      if (picked == null) {
        setState(() {
          _isBusy = false;
          _busyMessage = null;
        });
        return;
      }

      final text = CsvImportParser.decodeCsvBytes(picked.bytes);

      setState(() {
        _busyMessage = 'Consultando tasas históricas BCV desde 2023…';
      });

      final dupIndex = await _service.loadLocalDuplicateIndex();
      // Primera pasada rápida para saber si alguna fila es de hoy
      final initialQuick = CsvImportParser.parse(csvText: text);
      final now = DateTime.now();
      final todayIso =
          '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
      final hasToday = initialQuick.rows.any((r) => r.fecha == todayIso);

      final rateBook = await _rateLoader.load(needsTodayLiveRates: hasToday);
      if (!mounted) return;

      _fileName = picked.name;
      _csvText = text;
      _existingLocalUuids = dupIndex.uuids;
      _existingLocalSignatureCounts = dupIndex.signatureCounts;
      _rateBook = rateBook;
      _confirmReferenceRates = false;
      _manualRatesByDate.clear();
      _categoryOverrides.clear();
      _filter = _PreviewFilter.all;
      _pageIndex = 0;

      final preview = _reparseCurrentCsv();
      setState(() {
        _preview = preview;
        _step = _CsvStep.preview;
        _isBusy = false;
        _busyMessage = null;
      });
    } catch (e) {
      debugPrint('CsvImportScreen: Error cargando CSV: $e');
      if (!mounted) return;
      setState(() {
        _isBusy = false;
        _busyMessage = null;
      });
      _showError('No se pudo leer el archivo CSV seleccionado.');
    }
  }

  CsvParsePreview _reparseCurrentCsv() {
    return CsvImportParser.parse(
      csvText: _csvText,
      existingLocalUuids: _existingLocalUuids,
      existingLocalSignatureCounts: _existingLocalSignatureCounts,
      rateBook: _rateBook,
      manualRatesByDate: _manualRatesByDate,
      categoryOverrides: _categoryOverrides,
      confirmReferenceRates: _confirmReferenceRates,
    );
  }

  void _refreshPreview() {
    setState(() {
      _preview = _reparseCurrentCsv();
      _pageIndex = 0;
    });
  }

  Future<void> _openManualRatesDialog(String fechaIso) async {
    final existing = _manualRatesByDate[fechaIso];
    final usdCtrl = TextEditingController(text: existing?.usd?.toString() ?? '');
    final eurCtrl = TextEditingController(text: existing?.eur?.toString() ?? '');
    final usdtCtrl = TextEditingController(text: existing?.usdt?.toString() ?? '');

    final saved = await showDialog<ManualDateRates>(
      context: context,
      builder: (dialogContext) {
        String? errorText;
        return StatefulBuilder(
          builder: (builderContext, setDialogState) {
            return AlertDialog(
              backgroundColor: AppColors.surface,
              title: Text(
                'Tasas para $fechaIso',
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                  color: AppColors.textPrimary,
                ),
              ),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Text(
                      'Ingresa las 3 tasas en bolívares (mayores a 1) para desbloquear las filas de esta fecha.',
                      style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: usdCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(
                        labelText: 'USD BCV (Bs.)',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: eurCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(
                        labelText: 'EUR BCV (Bs.)',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: usdtCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(
                        labelText: 'USDT P2P (Bs.)',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    if (errorText != null) ...[
                      const SizedBox(height: 8),
                      Text(
                        errorText!,
                        style: const TextStyle(fontSize: 11.5, color: AppColors.errorStrong),
                      ),
                    ],
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const Text('Cancelar', style: TextStyle(color: AppColors.textSecondary)),
                ),
                ElevatedButton(
                  onPressed: () {
                    final u = CsvImportParser.parseRegionalAmount(usdCtrl.text);
                    final e = CsvImportParser.parseRegionalAmount(eurCtrl.text);
                    final t = CsvImportParser.parseRegionalAmount(usdtCtrl.text);
                    if (!isValidMonetaryRate(u) ||
                        !isValidMonetaryRate(e) ||
                        !isValidMonetaryRate(t)) {
                      setDialogState(() {
                        errorText = 'Las 3 tasas deben ser números válidos mayores a 1.';
                      });
                      return;
                    }
                    Navigator.of(dialogContext).pop(
                      ManualDateRates(usd: u, eur: e, usdt: t),
                    );
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    foregroundColor: AppColors.textPrimary,
                    elevation: 0,
                  ),
                  child: const Text('Guardar tasas', style: TextStyle(fontWeight: FontWeight.bold)),
                ),
              ],
            );
          },
        );
      },
    );

    usdCtrl.dispose();
    eurCtrl.dispose();
    usdtCtrl.dispose();

    if (saved != null && mounted) {
      _manualRatesByDate[fechaIso] = saved;
      _refreshPreview();
    }
  }

  Future<void> _confirmImport() async {
    final preview = _preview;
    if (preview == null || _isBusy || preview.readyCount == 0) return;

    _cancelRequested = false;
    setState(() {
      _isBusy = true;
      _busyMessage = 'Importando gastos (0/${preview.readyCount})…';
    });

    try {
      final result = await _service.importDraftsInBatches(
        drafts: preview.rows,
        sourceName: _fileName,
        shouldCancel: () => _cancelRequested,
        onProgress: (processed, total) {
          if (!mounted) return;
          setState(() {
            _busyMessage = 'Importando gastos ($processed/$total)…';
          });
        },
      );

      final importedDates = preview.rows
          .where((r) => r.isImportable && r.fecha.isNotEmpty)
          .map((r) => r.fecha)
          .toList()
        ..sort();
      final dateRangeSummary = (result.insertedCount == 0 || importedDates.isEmpty)
          ? null
          : importedDates.first == importedDates.last
              ? 'Fecha importada: ${importedDates.first}'
              : 'Fechas importadas: ${importedDates.first} a ${importedDates.last}';

      await _reloadAppProviders();
      await _loadUndoRecord();

      if (!mounted) return;
      setState(() {
        _batchResult = result;
        _importedDateRangeSummary = dateRangeSummary;
        _step = _CsvStep.done;
        _isBusy = false;
        _busyMessage = null;
      });
    } catch (e) {
      debugPrint('CsvImportScreen: Error importando lotes CSV: $e');
      if (!mounted) return;
      setState(() {
        _isBusy = false;
        _busyMessage = null;
      });
      _showError('Ocurrió un error al importar el archivo.');
    }
  }

  Future<void> _undoLastImport() async {
    final rec = _undoRecord;
    if (rec == null || _isBusy) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text(
          'Deshacer última importación',
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
        ),
        content: Text(
          'Se eliminarán hasta ${rec.uuids.length} gastos de "${rec.sourceName}". Los gastos que editaste manualmente después no se tocarán.',
          style: const TextStyle(fontSize: 12.5, color: AppColors.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancelar', style: TextStyle(color: AppColors.textSecondary)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.errorStrong,
              foregroundColor: Colors.white,
              elevation: 0,
            ),
            child: const Text('Deshacer'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() {
      _isBusy = true;
      _busyMessage = 'Revirtiendo última importación…';
    });

    try {
      final res = await _service.undoLastImport();
      await _reloadAppProviders();
      await _loadUndoRecord();

      if (!mounted) return;
      setState(() {
        _isBusy = false;
        _busyMessage = null;
      });

      final msg = res.skippedEditedCount > 0
          ? 'Se revirtieron ${res.softDeletedCount} gastos (${res.skippedEditedCount} editados se conservaron).'
          : 'Se revirtieron ${res.softDeletedCount} gastos de la última importación.';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    } catch (e) {
      debugPrint('CsvImportScreen: Error deshaciendo importación: $e');
      if (!mounted) return;
      setState(() {
        _isBusy = false;
        _busyMessage = null;
      });
      _showError('No se pudo deshacer la última importación.');
    }
  }

  Future<void> _reloadAppProviders() async {
    if (widget.onImportCompleted != null) {
      await widget.onImportCompleted!();
      return;
    }
    if (!mounted) return;
    try {
      await Provider.of<GastoProvider>(context, listen: false).cargarDatos();
    } catch (e) {
      debugPrint('CsvImportScreen: GastoProvider no disponible: $e');
    }
    if (!mounted) return;
    try {
      await Provider.of<HabitosProvider>(context, listen: false).cargarDatos();
    } catch (e) {
      debugPrint('CsvImportScreen: HabitosProvider no disponible: $e');
    }
  }

  Future<void> _triggerSyncNow() async {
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
        _step = _CsvStep.start;
      });
    } catch (e) {
      debugPrint('CsvImportScreen: Error al sincronizar: $e');
      if (!mounted) return;
      _showError('No se pudo sincronizar ahora.');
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
      SnackBar(content: Text(message), backgroundColor: AppColors.errorStrong),
    );
  }

  @override
  Widget build(BuildContext context) {
    final title = _step == _CsvStep.preview
        ? 'Vista previa CSV'
        : _step == _CsvStep.done
            ? 'Importación completada'
            : 'Importar desde CSV';

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: AppColors.surface,
        foregroundColor: AppColors.textPrimary,
        elevation: 0,
        surfaceTintColor: Colors.transparent,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: AppColors.textPrimary,
              ),
            ),
            if (_step == _CsvStep.preview && _fileName.isNotEmpty)
              Text(
                _fileName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 11, color: AppColors.textSecondary),
              ),
          ],
        ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1),
          child: Container(height: 1, color: AppColors.border),
        ),
      ),
      body: Stack(
        children: [
          SafeArea(
            top: false,
            child: SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 40),
              child: _buildBody(),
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
                        if (_step == _CsvStep.preview) ...[
                          const SizedBox(height: 10),
                          TextButton(
                            onPressed: () => setState(() => _cancelRequested = true),
                            child: const Text(
                              'Detener al terminar este lote',
                              style: TextStyle(color: AppColors.errorStrong, fontSize: 12),
                            ),
                          ),
                        ],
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

  Widget _buildBody() {
    switch (_step) {
      case _CsvStep.start:
        return _buildStartView();
      case _CsvStep.preview:
        return _buildPreviewView();
      case _CsvStep.done:
        return _buildDoneView();
    }
  }

  Widget _buildStartView() {
    final undo = _undoRecord;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _surfaceCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                '1. Selecciona tu archivo (.csv)',
                style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
              ),
              const SizedBox(height: 4),
              const Text(
                'Detectamos automáticamente encabezados, separador (, o ;), formato de fecha y tasas históricas BCV desde 2023. Solo importamos egresos.',
                style: TextStyle(fontSize: 12, color: AppColors.textSecondary, height: 1.35),
              ),
              const SizedBox(height: 12),
              ElevatedButton.icon(
                key: const Key('csv_pick_btn'),
                onPressed: _isBusy ? null : _selectAndLoadCsv,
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
                icon: const Icon(Icons.upload_file_outlined, size: 18, color: AppColors.textPrimary),
                label: const Text(
                  'Seleccionar archivo (.csv)',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _surfaceCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                '¿Vienes de Excel o Google Sheets?',
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
              ),
              const SizedBox(height: 4),
              const Text(
                'Descarga la plantilla oficial de Rinde Más, complétala y guárdala como CSV UTF-8.',
                style: TextStyle(fontSize: 12, color: AppColors.textSecondary, height: 1.35),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                key: const Key('csv_template_btn'),
                onPressed: _isBusy ? null : _shareOfficialTemplate,
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.textPrimary,
                  padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 12),
                  side: const BorderSide(color: AppColors.border),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                icon: const Icon(Icons.table_chart_outlined, size: 17, color: AppColors.textPrimary),
                label: const Text(
                  'Descargar plantilla oficial (.csv)',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
                ),
              ),
            ],
          ),
        ),
        if (undo != null) ...[
          const SizedBox(height: 12),
          _surfaceCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Última importación',
                        style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
                      ),
                    ),
                    Text(
                      '${undo.uuids.length} gastos',
                      style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: AppColors.textSecondary),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  'Archivo: ${undo.sourceName}. Los gastos que editaste después no se borran.',
                  style: const TextStyle(fontSize: 11.5, color: AppColors.textSecondary),
                ),
                const SizedBox(height: 10),
                OutlinedButton(
                  key: const Key('csv_undo_btn'),
                  onPressed: _isBusy ? null : _undoLastImport,
                  style: OutlinedButton.styleFrom(
                    foregroundColor: AppColors.errorStrong,
                    backgroundColor: AppColors.errorTint.withValues(alpha: 0.45),
                    side: const BorderSide(color: AppColors.errorBorder),
                    padding: const EdgeInsets.symmetric(vertical: 11),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  child: const Text(
                    'Deshacer última importación',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildPreviewView() {
    final preview = _preview;
    if (preview == null) return const SizedBox.shrink();

    final filtered = _filteredRows(preview.rows);
    final totalPages = (filtered.length / _pageSize).ceil().clamp(1, 9999);
    final safePage = _pageIndex.clamp(0, totalPages - 1);
    final start = safePage * _pageSize;
    final end = (start + _pageSize < filtered.length) ? start + _pageSize : filtered.length;
    final pageRows = filtered.isEmpty ? const <CsvExpenseDraft>[] : filtered.sublist(start, end);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 3 KPIs
        Row(
          children: [
            Expanded(child: _kpiTile('${preview.readyCount}', 'Listas', AppColors.savingsReserve)),
            const SizedBox(width: 8),
            Expanded(child: _kpiTile('${preview.needsReferenceConfirmCount}', 'Fin de sem.', AppColors.caution)),
            const SizedBox(width: 8),
            Expanded(child: _kpiTile('${preview.blockedMissingRatesCount}', 'Sin tasa', AppColors.errorStrong)),
          ],
        ),

        // Confirmación de fin de semana / feriado
        if (preview.needsReferenceConfirmCount > 0) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: AppColors.primaryLight.withValues(alpha: 0.55),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppColors.primaryDark),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '${preview.needsReferenceConfirmCount} gasto(s) en fin de semana o feriado',
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Se usará la última tasa hábil BCV anterior disponible. Confírmalo para desbloquear estas filas.',
                  style: TextStyle(fontSize: 11.5, color: AppColors.textPrimary),
                ),
                const SizedBox(height: 10),
                ElevatedButton(
                  key: const Key('csv_confirm_ref_btn'),
                  onPressed: () {
                    _confirmReferenceRates = true;
                    _refreshPreview();
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    foregroundColor: AppColors.textPrimary,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10),
                      side: const BorderSide(color: AppColors.primaryDark),
                    ),
                  ),
                  child: Text(
                    'Usar última tasa hábil (${preview.needsReferenceConfirmCount} filas)',
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12),
                  ),
                ),
              ],
            ),
          ),
        ],

        // Fechas sin tasas (< 2023 o sin serie)
        if (preview.datesMissingRates.isNotEmpty) ...[
          const SizedBox(height: 12),
          _surfaceCard(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  '${preview.datesMissingRates.length} fecha(s) sin tasas automáticas',
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold, color: AppColors.errorStrong),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Completa USD, EUR y USDT para desbloquearlas o déjalas fuera (nunca usamos la tasa de hoy).',
                  style: TextStyle(fontSize: 11.5, color: AppColors.textSecondary),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: preview.datesMissingRates.take(10).map((dateIso) {
                    return ActionChip(
                      label: Text(
                        '$dateIso · Completar',
                        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
                      ),
                      backgroundColor: AppColors.cardLighter,
                      side: const BorderSide(color: AppColors.border),
                      onPressed: () => _openManualRatesDialog(dateIso),
                    );
                  }).toList(),
                ),
              ],
            ),
          ),
        ],

        // Remapeo masivo de categorías desconocidas
        if (preview.unmappedSourceCategories.isNotEmpty) ...[
          const SizedBox(height: 12),
          _surfaceCard(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'Categorías del archivo sin coincidencia exacta',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
                ),
                const SizedBox(height: 6),
                ...preview.unmappedSourceCategories.take(6).map((rawCat) {
                  final selected = _categoryOverrides[rawCat] ?? 'Otros';
                  return Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            rawCat,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                          ),
                        ),
                        const SizedBox(width: 8),
                        DropdownButton<String>(
                          value: selected,
                          isDense: true,
                          items: AppConstants.categorias
                              .map((c) => DropdownMenuItem(value: c, child: Text(c, style: const TextStyle(fontSize: 12))))
                              .toList(),
                          onChanged: (val) {
                            if (val == null) return;
                            _categoryOverrides[rawCat] = val;
                            _refreshPreview();
                          },
                        ),
                      ],
                    ),
                  );
                }),
              ],
            ),
          ),
        ],

        const SizedBox(height: 12),
        // Filtros
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              _filterChip(_PreviewFilter.all, 'Todas (${preview.rows.length})'),
              const SizedBox(width: 6),
              _filterChip(_PreviewFilter.ready, 'Listas (${preview.readyCount})'),
              const SizedBox(width: 6),
              _filterChip(
                _PreviewFilter.warnings,
                'Avisos (${preview.needsReferenceConfirmCount + preview.probableDuplicateCount})',
              ),
              const SizedBox(width: 6),
              _filterChip(
                _PreviewFilter.blocked,
                'Bloqueadas (${preview.blockedMissingRatesCount + preview.errorCount})',
              ),
            ],
          ),
        ),

        const SizedBox(height: 10),
        // Lista paginada
        _surfaceCard(
          padding: EdgeInsets.zero,
          child: pageRows.isEmpty
              ? const Padding(
                  padding: EdgeInsets.all(20),
                  child: Text(
                    'No hay filas en este filtro.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
                  ),
                )
              : Column(
                  children: [
                    for (var i = 0; i < pageRows.length; i++) ...[
                      if (i > 0) const Divider(height: 1, color: AppColors.divider),
                      _buildPreviewItemTile(pageRows[i]),
                    ],
                  ],
                ),
        ),

        if (totalPages > 1) ...[
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              TextButton(
                onPressed: safePage > 0 ? () => setState(() => _pageIndex = safePage - 1) : null,
                child: const Text('Anterior'),
              ),
              Text(
                'Página ${safePage + 1} de $totalPages',
                style: const TextStyle(fontSize: 11.5, color: AppColors.textSecondary),
              ),
              TextButton(
                onPressed: safePage < totalPages - 1
                    ? () => setState(() => _pageIndex = safePage + 1)
                    : null,
                child: const Text('Siguiente'),
              ),
            ],
          ),
        ],

        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: _isBusy ? null : () => setState(() => _step = _CsvStep.start),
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
                key: const Key('csv_confirm_import_btn'),
                onPressed: (_isBusy || preview.readyCount == 0) ? null : _confirmImport,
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
                    preview.readyCount == 0
                        ? 'Sin filas listas'
                        : 'Importar ${preview.readyCount} gastos',
                    style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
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
    final res = _batchResult;
    if (res == null) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _surfaceCard(
          padding: const EdgeInsets.all(20),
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
                '${res.insertedCount} gastos importados',
                key: const Key('csv_done_title'),
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
              ),
              const SizedBox(height: 4),
              Text(
                res.cancelled
                    ? 'Importación detenida entre lotes. Puedes reanudar sin duplicar.'
                    : '${res.skippedExistingUuidCount} ya existentes · ${res.skippedNonImportableCount} omitidos',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
              ),
              if (_importedDateRangeSummary != null) ...[
                const SizedBox(height: 6),
                Text(
                  '$_importedDateRangeSummary\nSi estás viendo otro mes en Inicio/Historial, cambia el selector de mes para verlos.',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 11.5, color: AppColors.textSpent),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        _surfaceCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_isGoogleUser) ...[
                ElevatedButton(
                  key: const Key('csv_sync_now_btn'),
                  onPressed: _isBusy ? null : _triggerSyncNow,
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
              ],
              OutlinedButton(
                onPressed: () => setState(() => _step = _CsvStep.start),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.textPrimary,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  side: const BorderSide(color: AppColors.border),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                child: const Text('Listo', style: TextStyle(fontWeight: FontWeight.w600)),
              ),
            ],
          ),
        ),
      ],
    );
  }

  List<CsvExpenseDraft> _filteredRows(List<CsvExpenseDraft> rows) {
    switch (_filter) {
      case _PreviewFilter.all:
        return rows;
      case _PreviewFilter.ready:
        return rows.where((r) => r.status == CsvRowStatus.ready).toList();
      case _PreviewFilter.warnings:
        return rows
            .where((r) =>
                r.status == CsvRowStatus.needsReferenceConfirm ||
                r.status == CsvRowStatus.warningProbableDuplicate)
            .toList();
      case _PreviewFilter.blocked:
        return rows
            .where((r) =>
                r.status == CsvRowStatus.blockedMissingRates ||
                r.status == CsvRowStatus.error)
            .toList();
    }
  }

  Widget _buildPreviewItemTile(CsvExpenseDraft row) {
    final amountText = row.montoOriginalCentavos > 0
        ? CurrencyFormatter.formatAmount(row.montoOriginalCentavos / 100.0, row.moneda)
        : '—';

    final (String label, Color color) = switch (row.status) {
      CsvRowStatus.ready => ('Lista', AppColors.savingsReserve),
      CsvRowStatus.needsReferenceConfirm => ('Confirmar tasa', AppColors.caution),
      CsvRowStatus.blockedMissingRates => ('Sin tasa', AppColors.errorStrong),
      CsvRowStatus.skippedExactDuplicate => ('Ya importada', AppColors.textSecondary),
      CsvRowStatus.warningProbableDuplicate => ('Posible dup.', AppColors.caution),
      CsvRowStatus.skippedNonExpense => ('No egreso', AppColors.textSecondary),
      CsvRowStatus.error => ('Error', AppColors.errorStrong),
    };

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  row.comercio.isEmpty ? 'Fila #${row.sourceRowNumber}' : row.comercio,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
                ),
                const SizedBox(height: 2),
                Text(
                  row.statusMessage ?? '${row.fecha} · ${row.categoria}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11, color: AppColors.textSecondary),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 115),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerRight,
                  child: Text(
                    amountText,
                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.bold, color: AppColors.textPrimary),
                  ),
                ),
                Text(
                  label,
                  style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: color),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _kpiTile(String value, String label, Color valueColor) {
    return _surfaceCard(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
      child: Column(
        children: [
          Text(
            value,
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: valueColor),
          ),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 10.5, color: AppColors.textSecondary),
          ),
        ],
      ),
    );
  }

  Widget _filterChip(_PreviewFilter f, String label) {
    final active = _filter == f;
    return ChoiceChip(
      label: Text(
        label,
        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: AppColors.textPrimary),
      ),
      selected: active,
      selectedColor: AppColors.primaryLight,
      backgroundColor: AppColors.surface,
      side: BorderSide(color: active ? AppColors.primaryDark : AppColors.border),
      onSelected: (_) => setState(() {
        _filter = f;
        _pageIndex = 0;
      }),
    );
  }

  Widget _surfaceCard({
    required Widget child,
    EdgeInsetsGeometry padding = const EdgeInsets.all(14),
  }) {
    return Material(
      color: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: AppColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(padding: padding, child: child),
    );
  }
}
