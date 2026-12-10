import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:resonance/main.dart';
import 'package:resonance/providers/app_providers.dart';
import 'package:resonance/providers/player_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'widget_test.dart' show FakePlayerController;

http.Response _json(Object body, [int status = 200]) =>
    http.Response(jsonEncode(body), status, headers: {'content-type': 'application/json; charset=utf-8'});

/// A backend with a PIN set: only requests carrying the session token are let in.
MockClient lockedBackend({required List<String> attempts}) => MockClient((request) async {
      final desktop = request.headers['Authorization'] == 'Bearer desktop-key';
      final unlocked = desktop || request.headers['Authorization'] == 'Bearer session-1';
      switch (request.url.path) {
        case '/auth/status':
          return _json(
              {'pin_set': true, 'unlocked': unlocked, 'retry_after': 0, 'is_local': true, 'desktop_app': desktop});
        case '/auth/unlock':
          final pin = (jsonDecode(request.body) as Map)['pin'] as String;
          attempts.add(pin);
          return pin == '246810' ? _json({'token': 'session-1'}) : _json({'detail': 'Wrong PIN.'}, 401);
      }
      if (!unlocked) return _json({'detail': 'Resonance is locked.', 'locked': true}, 401);
      return switch (request.url.path) {
        '/library/home' => _json({'greeting': 'Good evening', 'recently_played': [], 'quick_picks': [], 'made_for_you': []}),
        '/settings' => _json({'check_new_episodes_on_open': false}),
        _ => _json([]),
      };
    });

void main() {
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({'backend_url': 'http://192.168.1.20:8090'});
    _prefs = await SharedPreferences.getInstance();
  });

  testWidgets('a locked backend shows the PIN screen until the right PIN is entered', (tester) async {
    SharedPreferences.setMockInitialValues({'disclaimer_accepted': true});
    final prefs = await SharedPreferences.getInstance();
    final attempts = <String>[];
    await tester.pumpWidget(ProviderScope(
      overrides: [
        prefsProvider.overrideWithValue(prefs),
        httpClientProvider.overrideWithValue(lockedBackend(attempts: attempts)),
        playerProvider.overrideWith(FakePlayerController.new),
      ],
      child: const ResonanceApp(),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Resonance is locked'), findsOneWidget);
    expect(find.text('Good evening'), findsNothing);

    await tester.enterText(find.byType(TextField), '111111');
    await tester.tap(find.text('Unlock'));
    await tester.pumpAndSettle();
    expect(find.text('Wrong PIN.'), findsOneWidget);
    expect(find.text('Resonance is locked'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '246810');
    await tester.tap(find.text('Unlock'));
    await tester.pumpAndSettle();
    expect(attempts, ['111111', '246810']);
    expect(find.text('Resonance is locked'), findsNothing);
    expect(find.text('Good evening'), findsOneWidget);
  });

  testWidgets('the PIN field only accepts digits', (tester) async {
    SharedPreferences.setMockInitialValues({'disclaimer_accepted': true});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        prefsProvider.overrideWithValue(prefs),
        httpClientProvider.overrideWithValue(lockedBackend(attempts: [])),
        playerProvider.overrideWith(FakePlayerController.new),
      ],
      child: const ResonanceApp(),
    ));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '12ab34');
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, '1234');
  });

  testWidgets('the desktop app opens without the PIN (the lock is for the website)', (tester) async {
    SharedPreferences.setMockInitialValues({'disclaimer_accepted': true, 'backend_url': 'http://127.0.0.1:8090'});
    final prefs = await SharedPreferences.getInstance();
    final attempts = <String>[];
    await tester.pumpWidget(ProviderScope(
      overrides: [
        prefsProvider.overrideWithValue(prefs),
        appKeyProvider.overrideWithValue('desktop-key'),
        httpClientProvider.overrideWithValue(lockedBackend(attempts: attempts)),
        playerProvider.overrideWith(FakePlayerController.new),
      ],
      child: const ResonanceApp(),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Resonance is locked'), findsNothing);
    expect(find.text('Good evening'), findsOneWidget);
    expect(attempts, isEmpty);
  });

  test('the app key is never sent to a backend on another machine', () {
    final container = ProviderContainer(overrides: [
      prefsProvider.overrideWithValue(_prefs!),
      appKeyProvider.overrideWithValue('desktop-key'),
    ]);
    addTearDown(container.dispose);
    expect(container.read(apiProvider).token, isNot('desktop-key'));
  });
}

SharedPreferences? _prefs;
