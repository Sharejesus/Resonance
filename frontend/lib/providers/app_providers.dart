import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../models/collections.dart';
import '../services/api_client.dart';
import '../services/audio_handler.dart';

/// Overridden in main() once SharedPreferences has loaded.
final prefsProvider = Provider<SharedPreferences>((ref) => throw UnimplementedError('prefsProvider not overridden'));

/// Overridden in main() once the audio service is registered.
final audioHandlerProvider =
    Provider<ResonanceAudioHandler>((ref) => throw UnimplementedError('audioHandlerProvider not overridden'));

/// Build-time override, e.g. `flutter run -d chrome --dart-define=RESONANCE_API=http://127.0.0.1:8090`.
const _apiOverride = String.fromEnvironment('RESONANCE_API');

String defaultBackendUrl() {
  if (_apiOverride.isNotEmpty) return _apiOverride;
  // The installed web app (PWA) is served by the backend itself, so the API is same-origin.
  if (kIsWeb && Uri.base.hasScheme && Uri.base.scheme.startsWith('http')) return Uri.base.origin;
  // The Android emulator reaches the host machine's localhost through 10.0.2.2.
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) return 'http://10.0.2.2:8090';
  return 'http://127.0.0.1:8090';
}

class BackendConfig {
  const BackendConfig({required this.url, required this.token});

  final String url;
  final String token;
}

class BackendConfigNotifier extends Notifier<BackendConfig> {
  static const _urlKey = 'backend_url';
  static const _tokenKey = 'backend_token';

  @override
  BackendConfig build() {
    final prefs = ref.watch(prefsProvider);
    return BackendConfig(
      url: prefs.getString(_urlKey) ?? defaultBackendUrl(),
      token: prefs.getString(_tokenKey) ?? '',
    );
  }

  Future<void> update({required String url, required String token}) async {
    final prefs = ref.read(prefsProvider);
    await prefs.setString(_urlKey, url.trim());
    await prefs.setString(_tokenKey, token.trim());
    state = BackendConfig(url: url.trim(), token: token.trim());
  }
}

final backendConfigProvider = NotifierProvider<BackendConfigNotifier, BackendConfig>(BackendConfigNotifier.new);

/// Session from the website's PIN lock. Kept in memory only.
class SessionTokenNotifier extends Notifier<String> {
  @override
  String build() => '';

  void set(String token) => state = token;
}

final sessionTokenProvider = NotifierProvider<SessionTokenNotifier, String>(SessionTokenNotifier.new);

/// Desktop app key (see BackendLauncher.localAppKey): the PIN lock is for the website only,
/// so the desktop app on the backend's own computer is let in with this instead.
final appKeyProvider = Provider<String>((ref) => '');

/// HTTP client for the API; tests swap in a fake backend here.
final httpClientProvider = Provider<http.Client?>((ref) => null);

final apiProvider = Provider<ApiClient>((ref) {
  final config = ref.watch(backendConfigProvider);
  // A new session rebuilds the client, so every screen that failed while locked reloads.
  final session = ref.watch(sessionTokenProvider);
  // Only ever send the app key to the backend on this computer.
  final local = const {'127.0.0.1', 'localhost', '::1'}.contains(Uri.tryParse(config.url)?.host);
  final appKey = local ? ref.watch(appKeyProvider) : '';
  return ApiClient(
    baseUrl: config.url,
    token: session.isNotEmpty ? session : (appKey.isNotEmpty ? appKey : config.token),
    onLocked: () => ref.read(lockProvider.notifier).markLocked(),
    client: ref.watch(httpClientProvider),
  );
});

/// The backend's PIN lock state; the app shows the PIN screen while it is locked.
class LockNotifier extends AsyncNotifier<AuthStatus> {
  @override
  Future<AuthStatus> build() => ref.watch(apiProvider).authStatus();

  ApiClient get _api => ref.read(apiProvider);

  void _open(String token) {
    if (token == ref.read(sessionTokenProvider)) {
      ref.invalidateSelf();
    } else {
      ref.read(sessionTokenProvider.notifier).set(token);
    }
  }

  Future<void> unlock(String pin) async => _open(await _api.unlock(pin));

  Future<void> setUp(String pin) async => _open(await _api.setUpPin(pin));

  Future<void> changePin(String current, String newPin) async => _open(await _api.changePin(current, newPin));

  Future<void> removePin(String pin) async {
    await _api.removePin(pin);
    _open('');
  }

  Future<void> lock() async {
    try {
      await _api.lock();
    } finally {
      _open('');
    }
  }

  /// The backend rejected a request as locked: drop the session and ask for the PIN.
  void markLocked() {
    final current = state.value;
    if (current != null && current.locked) return;
    _open('');
  }
}

final lockProvider = AsyncNotifierProvider<LockNotifier, AuthStatus>(LockNotifier.new);

class DisclaimerNotifier extends Notifier<bool> {
  static const _key = 'disclaimer_accepted';

  @override
  bool build() => ref.watch(prefsProvider).getBool(_key) ?? false;

  Future<void> accept() async {
    await ref.read(prefsProvider).setBool(_key, true);
    state = true;
  }
}

final disclaimerAcceptedProvider = NotifierProvider<DisclaimerNotifier, bool>(DisclaimerNotifier.new);

/// Bottom navigation tab (0 Home, 1 Browse, 2 Library, 3 For You).
class TabNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void select(int index) => state = index;
}

final tabProvider = NotifierProvider<TabNotifier, int>(TabNotifier.new);

/// Query submitted from any screen's search bar; Browse shows its results.
class SearchQueryNotifier extends Notifier<String> {
  @override
  String build() => '';

  void submit(String query) => state = query.trim();
}

final searchQueryProvider = NotifierProvider<SearchQueryNotifier, String>(SearchQueryNotifier.new);

/// One-shot user-facing message (snackbar) raised outside the widget tree. Each message is a
/// new object, so repeating the same text still notifies listeners.
class AppMessage {
  AppMessage(this.text);

  final String text;
}

class MessageNotifier extends Notifier<AppMessage?> {
  @override
  AppMessage? build() => null;

  void show(String text) => state = AppMessage(text);
}

final messageProvider = NotifierProvider<MessageNotifier, AppMessage?>(MessageNotifier.new);
