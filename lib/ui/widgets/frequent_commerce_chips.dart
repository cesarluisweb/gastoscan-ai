import 'package:flutter/material.dart';
import '../../core/constants/app_colors.dart';
import '../../data/datasources/local/database_helper.dart';

/// Fila horizontal de chips de comercios frecuentes que aparece bajo el campo
/// de comercio cuando tiene foco, filtra en vivo al escribir y se oculta si no
/// hay historial o si el texto coincide exactamente con un comercio.
class FrequentCommerceChips extends StatelessWidget {
  const FrequentCommerceChips({
    super.key,
    required this.commerces,
    required this.query,
    required this.isVisible,
    required this.onSelected,
    this.maxVisible = 6,
  });

  final List<String> commerces;
  final String query;
  final bool isVisible;
  final ValueChanged<String> onSelected;
  final int maxVisible;

  /// Normaliza una cadena para filtrado en vivo (minúsculas, sin diacríticos,
  /// sin puntuación), preservando tokens cortos que el usuario pueda estar escribiendo.
  static String normalizeForFilter(String text) {
    return text
        .toLowerCase()
        .replaceAll('á', 'a')
        .replaceAll('é', 'e')
        .replaceAll('í', 'i')
        .replaceAll('ó', 'o')
        .replaceAll('ú', 'u')
        .replaceAll('ü', 'u')
        .replaceAll('ñ', 'n')
        .replaceAll('ç', 'c')
        .replaceAll(RegExp(r'[^\w\s]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  /// Filtra y ordena los comercios frecuentes (prefijo primero, luego "contiene").
  /// Devuelve lista vacía si hay coincidencia exacta con algún comercio de la lista.
  static List<String> filterCommerces(
    List<String> commerces,
    String query, {
    int maxVisible = 6,
  }) {
    if (commerces.isEmpty || maxVisible <= 0) return const [];

    final queryFilter = normalizeForFilter(query);
    if (queryFilter.isEmpty) {
      return commerces.take(maxVisible).toList();
    }

    final queryCanonical = DatabaseHelper.normalizeCommerce(query);
    for (final c in commerces) {
      if (normalizeForFilter(c) == queryFilter) {
        return const [];
      }
      if (queryCanonical.isNotEmpty &&
          DatabaseHelper.normalizeCommerce(c) == queryCanonical) {
        return const [];
      }
    }

    final List<String> startsWithMatches = [];
    final List<String> containsMatches = [];

    for (final c in commerces) {
      final candidate = normalizeForFilter(c);
      if (candidate.startsWith(queryFilter)) {
        startsWithMatches.add(c);
      } else if (candidate.contains(queryFilter)) {
        containsMatches.add(c);
      }
    }

    return [...startsWithMatches, ...containsMatches].take(maxVisible).toList();
  }

  static String _foldChar(String ch) {
    switch (ch.toLowerCase()) {
      case 'á':
        return 'a';
      case 'é':
        return 'e';
      case 'í':
        return 'i';
      case 'ó':
        return 'o';
      case 'ú':
      case 'ü':
        return 'u';
      case 'ñ':
        return 'n';
      case 'ç':
        return 'c';
      default:
        return ch.toLowerCase();
    }
  }

  Widget _buildHighlightedLabel(String label, String queryFilter) {
    const baseStyle = TextStyle(
      fontSize: 12,
      fontWeight: FontWeight.w500,
      color: AppColors.textPrimary,
    );
    if (queryFilter.isEmpty) {
      return Text(label, style: baseStyle);
    }

    final buffer = StringBuffer();
    final List<int> indexMap = [];
    for (int i = 0; i < label.length; i++) {
      final folded = _foldChar(label[i]);
      if (RegExp(r'[\w\s]').hasMatch(folded)) {
        buffer.write(folded);
        indexMap.add(i);
      }
    }
    final foldedLabel = buffer.toString();
    final matchStart = foldedLabel.indexOf(queryFilter);
    if (matchStart < 0 || matchStart + queryFilter.length > indexMap.length) {
      return Text(label, style: baseStyle);
    }

    final origStart = indexMap[matchStart];
    final origEnd = indexMap[matchStart + queryFilter.length - 1] + 1;

    return Text.rich(
      TextSpan(
        style: baseStyle,
        children: [
          if (origStart > 0) TextSpan(text: label.substring(0, origStart)),
          TextSpan(
            text: label.substring(origStart, origEnd),
            style: const TextStyle(
              fontWeight: FontWeight.w700,
              color: AppColors.textPrimary,
              backgroundColor: AppColors.primaryLight,
            ),
          ),
          if (origEnd < label.length) TextSpan(text: label.substring(origEnd)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!isVisible) return const SizedBox.shrink();
    final matches = filterCommerces(commerces, query, maxVisible: maxVisible);
    if (matches.isEmpty) return const SizedBox.shrink();

    final queryFilter = normalizeForFilter(query);

    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Focus(
        canRequestFocus: false,
        descendantsAreFocusable: false,
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              for (int i = 0; i < matches.length; i++) ...[
                if (i > 0) const SizedBox(width: 6),
                Material(
                  key: Key('frequent_commerce_chip_$i'),
                  color: AppColors.cardLighter,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20),
                    side: const BorderSide(color: AppColors.border),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    canRequestFocus: false,
                    onTap: () => onSelected(matches[i]),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 11,
                        vertical: 6,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.storefront_outlined,
                            size: 14,
                            color: AppColors.textSecondary,
                          ),
                          const SizedBox(width: 5),
                          _buildHighlightedLabel(matches[i], queryFilter),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
