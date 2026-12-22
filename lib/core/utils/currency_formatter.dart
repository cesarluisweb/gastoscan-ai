import 'package:intl/intl.dart';

class CurrencyFormatter {
  static const String maskedDots = '••••';

  /// Devuelve el monto enmascarado conservando el símbolo de la moneda (UX-22).
  static String formatMasked(String currency) {
    switch (currency.toUpperCase()) {
      case 'USD':
        return '\$ $maskedDots';
      case 'VES':
        return 'Bs. $maskedDots';
      case 'EUR':
        return '€ $maskedDots';
      case 'USDT':
        return '$maskedDots USDT';
      default:
        return '$currency $maskedDots';
    }
  }

  /// Formatea el monto o devuelve su versión enmascarada cuando [hideAmounts] es true.
  static String formatAmountMaybeMasked(
    double amount,
    String currency, {
    bool hideAmounts = false,
  }) {
    if (hideAmounts) return formatMasked(currency);
    return formatAmount(amount, currency);
  }

  static String formatAmount(double amount, String currency) {
    final formatter = NumberFormat('#,##0.00', 'es_VE');
    final formattedNumber = formatter.format(amount);
    
    switch (currency.toUpperCase()) {
      case 'USD':
        return '\$ $formattedNumber';
      case 'VES':
        return 'Bs. $formattedNumber';
      case 'EUR':
        return '€ $formattedNumber';
      case 'USDT':
        return '$formattedNumber USDT';
      default:
        return '$currency $formattedNumber';
    }
  }

  static String formatUsd(double amount) {
    final formatter = NumberFormat('#,##0.00', 'es_VE');
    return '\$ ${formatter.format(amount)}';
  }

  static String formatVes(double amount) {
    final formatter = NumberFormat('#,##0.00', 'es_VE');
    return 'Bs. ${formatter.format(amount)}';
  }

  static String formatEur(double amount) {
    final formatter = NumberFormat('#,##0.00', 'es_VE');
    return '€ ${formatter.format(amount)}';
  }

  static String formatUsdt(double amount) {
    final formatter = NumberFormat('#,##0.00', 'es_VE');
    return '${formatter.format(amount)} USDT';
  }

  /// Formatea en la moneda preferida del usuario ('USD', 'VES', 'EUR', 'USDT').
  static String formatPreferido(
    double totalUsd,
    double? totalVes,
    double tasaCambio,
    String monedaPreferida, {
    double tasaEur = 0.0,
    double tasaUsdt = 0.0,
    double? totalUsdt,
    double? totalEur,
    String? monedaOrigen,
  }) {
    final double ves = (totalVes != null && totalVes > 0)
        ? totalVes
        : totalUsd * (tasaCambio > 0 ? tasaCambio : 1.0);

    switch (monedaPreferida.toUpperCase()) {
      case 'VES':
        return formatVes(ves);
      case 'EUR':
        if (totalEur != null && totalEur > 0) {
          return formatEur(totalEur);
        }
        // Sin tasa EUR no se inventa ratio: se usa la tasa USD como aproximación
        // solo si existe; si no hay dato, la rama neutra muestra el equivalente en USD.
        final double eurRate = tasaEur > 0 ? tasaEur : 0.0;
        return eurRate > 0 ? formatEur(ves / eurRate) : '—';
      case 'USDT':
        if (totalUsdt != null && totalUsdt > 0) {
          return formatUsdt(totalUsdt);
        }
        if (monedaOrigen == 'VES') {
          final double rate = tasaUsdt > 0 ? tasaUsdt : 0.0;
          return rate > 0 ? formatUsdt(ves / rate) : '—';
        }
        return formatUsdt(totalUsd);
      case 'USD':
      default:
        return formatUsd(totalUsd);
    }
  }

  /// Formatea en la moneda secundaria (Bolívares si es divisa, Dólares si es Bolívares).
  static String formatSecundario(
    double totalUsd,
    double? totalVes,
    double tasaCambio,
    String monedaPreferida,
  ) {
    if (monedaPreferida == 'VES') {
      return formatUsd(totalUsd);
    }
    final ves = (totalVes != null && totalVes > 0)
        ? totalVes
        : totalUsd * tasaCambio;
    return formatVes(ves);
  }

  /// Convierte un monto en USD a la moneda seleccionada.
  static double convertFromUsd(
    double amountUsd,
    String monedaPreferida,
    double tasaCambio, {
    double tasaEur = 0.0,
    double tasaUsdt = 0.0,
  }) {
    if (monedaPreferida == 'VES') {
      return amountUsd * (tasaCambio > 0 ? tasaCambio : 1.0);
    }
    if (monedaPreferida == 'EUR') {
      final ves = amountUsd * (tasaCambio > 0 ? tasaCambio : 1.0);
      // Sin tasa EUR no se inventa ratio: aproximación con tasa USD o neutro.
      final eurRate = tasaEur > 0 ? tasaEur : 0.0;
      return eurRate > 0 ? ves / eurRate : 0.0;
    }
    if (monedaPreferida == 'USDT') {
      // Paridad 1:1 directa con USD
      return amountUsd;
    }
    return amountUsd;
  }

  /// Convierte un monto en VES a la moneda seleccionada.
  static double convertFromVes(
    double amountVes,
    String monedaPreferida,
    double tasaCambio, {
    double tasaEur = 0.0,
    double tasaUsdt = 0.0,
  }) {
    switch (monedaPreferida.toUpperCase()) {
      case 'VES':
        return amountVes;
      case 'EUR':
        final double eurRate = tasaEur > 0 ? tasaEur : 0.0;
        return eurRate > 0 ? amountVes / eurRate : 0.0;
      case 'USDT':
        final double usdtRate = tasaUsdt > 0 ? tasaUsdt : 0.0;
        return usdtRate > 0 ? amountVes / usdtRate : 0.0;
      case 'USD':
      default:
        return tasaCambio > 0 ? amountVes / tasaCambio : 0.0;
    }
  }

  /// Convierte un monto de cualquier moneda origen a la moneda preferida.
  static double convertAmount(
    double amount,
    String fromCurrency,
    String toCurrency,
    double tasaCambioUsd, {
    double tasaEur = 0.0,
    double tasaUsdt = 0.0,
  }) {
    final from = fromCurrency.toUpperCase();
    final to = toCurrency.toUpperCase();
    if (from == to) return amount;

    // Paridad 1:1 directa entre USD y USDT
    if ((from == 'USD' && to == 'USDT') || (from == 'USDT' && to == 'USD')) {
      return amount;
    }

    double ves;
    if (from == 'VES') {
      ves = amount;
    } else if (from == 'EUR') {
      final eurRate = tasaEur > 0 ? tasaEur : 0.0;
      ves = amount * (eurRate > 0 ? eurRate : 1.0);
    } else if (from == 'USDT') {
      final usdtRate = tasaUsdt > 0 ? tasaUsdt : 0.0;
      ves = amount * (usdtRate > 0 ? usdtRate : 1.0);
    } else {
      // USD
      ves = amount * (tasaCambioUsd > 0 ? tasaCambioUsd : 1.0);
    }

    return convertFromVes(ves, to, tasaCambioUsd, tasaEur: tasaEur, tasaUsdt: tasaUsdt);
  }
}
