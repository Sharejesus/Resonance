import 'dart:ui' show AppExitResponse;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'providers/app_providers.dart';
import 'screens/lock/lock_screen.dart';
import 'screens/shell.dart';
import 'services/audio_handler.dart';
import 'services/backend_launcher.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  final prefs = await SharedPreferences.getInstance();
  final audioHandler = await initAudioHandler();
  final backendUrl = prefs.getString('backend_url') ?? defaultBackendUrl();
  final backend = await BackendLauncher.ensureRunning(baseUrl: backendUrl);
  final appKey = BackendLauncher.localAppKey(baseUrl: backendUrl);
  if (backend != null) {
    AppLifecycleListener(
      onExitRequested: () async {
        backend.stop();
        return AppExitResponse.exit;
      },
    );
  }
  runApp(
    ProviderScope(
      overrides: [
        prefsProvider.overrideWithValue(prefs),
        audioHandlerProvider.overrideWithValue(audioHandler),
        appKeyProvider.overrideWithValue(appKey),
      ],
      child: const ResonanceApp(),
    ),
  );
}

class ResonanceApp extends StatelessWidget {
  const ResonanceApp({super.key, this.home = const LockGate(child: AppShell())});

  final Widget home;

  static ThemeData theme(Brightness brightness) => ThemeData(
    useMaterial3: true,
    colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF7C4DFF), brightness: brightness),
    visualDensity: VisualDensity.standard,
  );

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Resonance',
    debugShowCheckedModeBanner: false,
    theme: theme(Brightness.light),
    darkTheme: theme(Brightness.dark),
    themeMode: ThemeMode.dark,
    home: home,
  );
}
