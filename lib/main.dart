import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'firebase_options.dart';
import 'core/theme/app_theme.dart';
import 'providers/gasto_provider.dart';
import 'providers/habitos_provider.dart';
import 'providers/commitments_provider.dart';
import 'providers/settings_provider.dart';
import 'providers/scan_queue_provider.dart';
import 'providers/chat_provider.dart';
import 'providers/shopping_list_provider.dart';
import 'services/notification_service.dart';
import 'ui/screens/main_screen.dart';

/// Punto de entrada oficial de Rinde Más.
void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Fijar orientación vertical exclusiva
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
  ]);

  // Configurar Edge-to-Edge nativo y barras del sistema transparentes (Android 15+)
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.dark,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarIconBrightness: Brightness.dark,
      systemNavigationBarDividerColor: Colors.transparent,
    ),
  );

  // Fase 0: Inicialización imprescindible antes de runApp
  try {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
    FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
  } catch (e) {
    debugPrint("Firebase initialize error: $e");
  }

  // Renderizado instantáneo y local-first: sesiones, notificaciones
  // y sincronización se coordinan en segundo plano tras el primer frame.
  runApp(const GastoScanApp());
}

class GastoScanApp extends StatelessWidget {
  const GastoScanApp({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => SettingsProvider()),
        ChangeNotifierProvider(create: (_) => GastoProvider()),
        ChangeNotifierProxyProvider<GastoProvider, HabitosProvider>(
          create: (_) => HabitosProvider(),
          update: (_, gastoProvider, habitosProvider) {
            final provider = habitosProvider ?? HabitosProvider();
            provider.syncFromGastoProvider(
              gastoProvider.dataMutationCount,
              lastSavedActiveGastoFecha: gastoProvider.lastSavedActiveGastoFecha,
            );
            return provider;
          },
        ),
        ChangeNotifierProxyProvider2<GastoProvider, SettingsProvider, CommitmentsProvider>(
          create: (_) => CommitmentsProvider(),
          update: (_, gastoProvider, settingsProvider, commitmentsProvider) {
            final provider = commitmentsProvider ?? CommitmentsProvider();
            provider.syncFromDependencies(
              gastoMutationCount: gastoProvider.dataMutationCount,
              selectedYear: gastoProvider.selectedYear,
              selectedMonth: gastoProvider.selectedMonth,
              tasaUsd: settingsProvider.tasaCambioVesUsd,
              tasaEur: settingsProvider.tasaCambioVesEur,
              tasaUsdt: settingsProvider.tasaCambioVesUsdt,
              recordatoriosGlobalesActivos: settingsProvider.recordatoriosPagosActivos,
            );
            return provider;
          },
        ),
        ChangeNotifierProvider(create: (_) => ScanQueueProvider()),
        ChangeNotifierProvider(create: (_) => ChatProvider()),
        ChangeNotifierProvider(create: (_) => ShoppingListProvider()),
      ],
      child: MaterialApp(
        title: 'Rinde Más',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.lightTheme,
        home: const MainScreen(),
      ),
    );
  }
}
