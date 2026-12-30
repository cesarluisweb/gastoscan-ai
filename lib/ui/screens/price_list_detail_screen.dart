import 'dart:io';
import 'package:flutter/material.dart';
import '../../core/constants/app_colors.dart';
import '../../data/datasources/local/database_helper.dart';
import '../../domain/radar/price_radar_engine.dart';
import '../../domain/radar/price_radar_models.dart';
import '../widgets/receipt_viewer_dialog.dart';
import 'review_price_list_screen.dart';

/// Resultado devuelto al cerrar [PriceListDetailScreen].
class PriceListDetailResult {
  final String? compareProductBaseKey;
  final bool modified;

  const PriceListDetailResult({
    this.compareProductBaseKey,
    this.modified = false,
  });
}

typedef RadarPriceListDeleter = Future<int> Function({
  String? listaId,
  required String comercioNorm,
  required String fecha,
});

/// Vista de lista de precios completa por comercio (`RADAR-04 v2`).
class PriceListDetailScreen extends StatefulWidget {
  final RadarPriceListSummary summary;
  final double bcvRate;
  final DateTime? currentDate;
  final RadarPriceListDeleter? onDeleteList;
  final RadarObservationsBatchSaver? onSaveBatch;

  const PriceListDetailScreen({
    super.key,
    required this.summary,
    required this.bcvRate,
    this.currentDate,
    this.onDeleteList,
    this.onSaveBatch,
  });

  @override
  State<PriceListDetailScreen> createState() => _PriceListDetailScreenState();
}

class _PriceListDetailScreenState extends State<PriceListDetailScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  String _query = '';
  bool _modified = false;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  String _formatDate(String iso) {
    final parts = iso.split('-');
    if (parts.length == 3) {
      return '${parts[2]}/${parts[1]}/${parts[0]}';
    }
    return iso;
  }

  DateTime? _parseIsoDate(String iso) {
    final parts = iso.split('-');
    if (parts.length != 3) return null;
    final y = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    final d = int.tryParse(parts[2]);
    if (y == null || m == null || d == null) return null;
    return DateTime(y, m, d);
  }

  Future<void> _confirmDeleteList() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text(
          '¿Eliminar esta lista?',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.bold,
            color: AppColors.textPrimary,
          ),
        ),
        content: Text(
          'Se quitarán los ${widget.summary.itemCount} precios guardados de ${widget.summary.comercio} (${_formatDate(widget.summary.fecha)}) del Radar.',
          style: const TextStyle(fontSize: 13.5, color: AppColors.textSecondary),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text(
              'Cancelar',
              style: TextStyle(color: AppColors.textSecondary),
            ),
          ),
          TextButton(
            key: const Key('price_list_detail_confirm_delete_btn'),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text(
              'Eliminar',
              style: TextStyle(
                color: AppColors.error,
                fontWeight: FontWeight.bold,
              ),
            ),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    try {
      final deleter = widget.onDeleteList ??
          DatabaseHelper.instance.softDeleteRadarPriceList;
      await deleter(
        listaId: widget.summary.listaId,
        comercioNorm: widget.summary.comercioNorm,
        fecha: widget.summary.fecha,
      );
      if (!mounted) return;
      Navigator.pop(
        context,
        const PriceListDetailResult(modified: true),
      );
    } catch (e, stackTrace) {
      debugPrint('Error eliminando lista de precios: $e\n$stackTrace');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'No pudimos eliminar la lista.',
            style: TextStyle(color: Colors.black),
          ),
          backgroundColor: AppColors.primaryDark,
          duration: Duration(seconds: 2),
        ),
      );
    }
  }

  Future<void> _addItemsToThisList() async {
    final saved = await Navigator.push<int>(
      context,
      MaterialPageRoute<int>(
        builder: (_) => ReviewPriceListScreen(
          extraction: PriceListExtractionResult(
            comercioSugerido: widget.summary.comercio,
            items: const [],
          ),
          bcvRate: widget.bcvRate,
          existingListaId: widget.summary.listaId,
          existingPhotoPath: widget.summary.rutaFotoLocal,
          initialDate: _parseIsoDate(widget.summary.fecha),
          currentDate: widget.currentDate,
          onSaveBatch: widget.onSaveBatch,
        ),
      ),
    );
    if (!mounted) return;
    if (saved != null && saved > 0) {
      _modified = true;
      Navigator.pop(
        context,
        const PriceListDetailResult(modified: true),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final qNorm = PriceRadarEngine.normalizeSearchText(_query);
    final filtered = qNorm.isEmpty
        ? widget.summary.entries
        : widget.summary.entries.where((e) {
            final descNorm = PriceRadarEngine.normalizeSearchText(e.descripcion);
            return descNorm.contains(qNorm);
          }).toList();

    final rawPhoto = widget.summary.rutaFotoLocal?.trim();
    final File? photoFile = (rawPhoto != null && rawPhoto.isNotEmpty)
        ? File(rawPhoto)
        : null;
    final bool hasExistingPhoto =
        photoFile != null && photoFile.existsSync();

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        Navigator.pop(context, PriceListDetailResult(modified: _modified));
      },
      child: Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(
          backgroundColor: AppColors.surface,
          foregroundColor: AppColors.textPrimary,
          elevation: 0,
          surfaceTintColor: Colors.transparent,
          titleSpacing: 0,
          leading: IconButton(
            icon: const Icon(Icons.arrow_back_rounded),
            onPressed: () => Navigator.pop(
              context,
              PriceListDetailResult(modified: _modified),
            ),
          ),
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.summary.comercio,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.bold,
                  color: AppColors.textPrimary,
                ),
              ),
              Text(
                'Lista del ${_formatDate(widget.summary.fecha)} · ${widget.summary.itemCount} precios',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 11.5,
                  color: AppColors.textSecondary,
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              key: const Key('price_list_detail_delete_btn'),
              onPressed: _confirmDeleteList,
              child: const Text(
                'Borrar',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.bold,
                  color: AppColors.error,
                ),
              ),
            ),
          ],
        ),
        body: ListView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          children: [
            if (hasExistingPhoto) ...[
              GestureDetector(
                key: const Key('price_list_detail_photo'),
                onTap: () => ReceiptViewerDialog.show(
                  context,
                  imagePath: photoFile.path,
                  title: widget.summary.comercio,
                  subtitle: 'Lista del ${_formatDate(widget.summary.fecha)}',
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: Container(
                    height: 124,
                    width: double.infinity,
                    color: Colors.black,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        Image.file(
                          photoFile,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => const Center(
                            child: Icon(
                              Icons.broken_image_outlined,
                              color: Colors.white54,
                              size: 32,
                            ),
                          ),
                        ),
                        Positioned(
                          right: 10,
                          bottom: 10,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.65),
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(color: Colors.white24),
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.zoom_in, color: Colors.white, size: 15),
                                SizedBox(width: 4),
                                Text(
                                  'Ver foto original',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
            ],

            // Buscador interno dentro de la lista
            Container(
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.border),
              ),
              child: TextField(
                key: const Key('price_list_detail_search_field'),
                controller: _searchCtrl,
                cursorColor: AppColors.textPrimary,
                onChanged: (v) => setState(() => _query = v),
                style: const TextStyle(
                  fontSize: 13.5,
                  color: AppColors.textPrimary,
                ),
                decoration: InputDecoration(
                  hintText: 'Filtrar en esta lista...',
                  hintStyle: const TextStyle(
                    fontSize: 13,
                    color: AppColors.textMuted,
                  ),
                  prefixIcon: const Icon(
                    Icons.search,
                    size: 19,
                    color: AppColors.textSecondary,
                  ),
                  suffixIcon: _query.isNotEmpty
                      ? IconButton(
                          icon: const Icon(
                            Icons.close,
                            size: 18,
                            color: AppColors.textSecondary,
                          ),
                          onPressed: () {
                            _searchCtrl.clear();
                            setState(() => _query = '');
                          },
                        )
                      : null,
                  border: InputBorder.none,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 11,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),

            OutlinedButton.icon(
              key: const Key('price_list_detail_add_more_btn'),
              onPressed: _addItemsToThisList,
              icon: const Icon(
                Icons.add_rounded,
                size: 18,
                color: AppColors.textPrimary,
              ),
              label: const Text(
                'Agregar artículo a esta lista',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.bold,
                  color: AppColors.textPrimary,
                ),
              ),
              style: OutlinedButton.styleFrom(
                backgroundColor: AppColors.surface,
                side: const BorderSide(color: AppColors.border),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                padding: const EdgeInsets.symmetric(vertical: 10),
              ),
            ),
            const SizedBox(height: 12),

            if (filtered.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Text(
                  'No hay artículos que coincidan con tu búsqueda.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13,
                    color: AppColors.textSecondary,
                  ),
                ),
              )
            else
              ...filtered.map((entry) {
                final priceDisplay = entry.hasNormalizedPrice
                    ? '\$${entry.normalizedPriceUsd.toStringAsFixed(2)}'
                    : '\$${entry.unitPriceUsd.toStringAsFixed(2)}';
                final suffix = entry.normalizedSuffix;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Material(
                    color: AppColors.surface,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: const BorderSide(color: AppColors.border),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => Navigator.pop(
                        context,
                        PriceListDetailResult(
                          compareProductBaseKey: entry.baseKey,
                          modified: _modified,
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    entry.descripcion,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.bold,
                                      color: AppColors.textPrimary,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '${entry.packLabel} · Comparar en Radar ›',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 11.5,
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text.rich(
                              TextSpan(
                                children: [
                                  TextSpan(
                                    text: priceDisplay,
                                    style: const TextStyle(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w800,
                                      color: AppColors.textPrimary,
                                    ),
                                  ),
                                  TextSpan(
                                    text: suffix,
                                    style: const TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              }),
          ],
        ),
      ),
    );
  }
}
