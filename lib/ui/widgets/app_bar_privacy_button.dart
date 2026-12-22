import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/constants/app_colors.dart';
import '../../providers/settings_provider.dart';

/// Botón circular de Modo Privacidad (UX-22) para la barra superior de las pantallas principales.
/// Alterna [SettingsProvider.modoPrivacidad] para ocultar o mostrar montos sin alterar datos.
class AppBarPrivacyButton extends StatelessWidget {
  final String keyPrefix;

  const AppBarPrivacyButton({
    super.key,
    this.keyPrefix = '',
  });

  SettingsProvider? _maybeSettings(BuildContext context) {
    try {
      return Provider.of<SettingsProvider>(context);
    } on ProviderNotFoundException {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = _maybeSettings(context);
    if (settings == null) return const SizedBox.shrink();

    final bool isPrivate = settings.modoPrivacidad;

    return IconButton(
      key: Key('${keyPrefix}privacy_button'),
      icon: Icon(
        isPrivate ? Icons.visibility_off_outlined : Icons.visibility_outlined,
        size: 19,
        color: AppColors.textPrimary,
      ),
      tooltip: isPrivate ? 'Mostrar montos' : 'Ocultar montos',
      style: IconButton.styleFrom(
        backgroundColor: isPrivate ? AppColors.primaryLight : AppColors.surface,
        side: BorderSide(
          color: isPrivate ? AppColors.primaryDark : AppColors.border,
          width: isPrivate ? 1.2 : 1,
        ),
        shape: const CircleBorder(),
        minimumSize: const Size(34, 34),
        maximumSize: const Size(34, 34),
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      onPressed: () {
        final bool nextState = !isPrivate;
        settings.setModoPrivacidad(nextState);
        final messenger = ScaffoldMessenger.maybeOf(context);
        if (messenger != null) {
          messenger.hideCurrentSnackBar();
          messenger.showSnackBar(
            SnackBar(
              backgroundColor: AppColors.primaryDark,
              duration: const Duration(seconds: 2),
              content: Text(
                nextState ? 'Modo privacidad activado' : 'Montos visibles de nuevo',
                style: const TextStyle(color: Colors.black, fontWeight: FontWeight.w500),
              ),
            ),
          );
        }
      },
    );
  }
}
