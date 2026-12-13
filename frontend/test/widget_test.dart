import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:resonance/main.dart';
import 'package:resonance/models/track.dart';
import 'package:resonance/providers/app_providers.dart';
import 'package:resonance/providers/player_provider.dart';
import 'package:resonance/services/api_client.dart';
import 'package:resonance/widgets/now_playing_bar.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Player controller that records requests instead of driving a native audio backend.
class FakePlayerController extends PlayerController {
  static final List<List<Track>> played = [];

  @override
  PlayerViewState build() => const PlayerViewState();

  @override
  Future<void> playTracks(List<Track> tracks, {int start = 0}) async {
    played.add(tracks.sublist(start));
    state = state.copyWith(queue: state.queue.load(tracks, start));
  }
}

Map<String, Object?> _song(String id, String title) => {
  'id': id,
  'kind': 'song',
  'title': title,
  'artist': 'Daft Punk',
  'duration': 300,
  'platform': 'youtube',
};

http.Response _json(Object body) =>
    http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json; charset=utf-8'});

final backend = MockClient((request) async {
  return switch (request.url.path) {
    '/library/home' => _json({
      'greeting': 'Good evening',
      'recently_played': [_song('yt:1', 'One More Time')],
      'quick_picks': [],
      'made_for_you': [],
    }),
    '/browse/search' => _json({
      'query': request.url.queryParameters['q'],
      'songs': [_song('yt:1', 'One More Time'), _song('yt:2', 'Digital Love')],
      'podcasts': [],
      'artists': [],
      'albums': [],
      'failed_sources': [],
    }),
    '/browse/trending' ||
    '/browse/suggest' ||
    '/library/playlists' ||
    '/browse/podcasts/followed' ||
    '/playback/liked' => _json([]),
    '/settings' => _json({'check_new_episodes_on_open': false}),
    _ => http.Response('{"detail":"not found"}', 404),
  };
});

Future<void> pumpApp(WidgetTester tester, {bool acceptedDisclaimer = true}) async {
  SharedPreferences.setMockInitialValues({'disclaimer_accepted': acceptedDisclaimer});
  final prefs = await SharedPreferences.getInstance();
  FakePlayerController.played.clear();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        prefsProvider.overrideWithValue(prefs),
        apiProvider.overrideWithValue(ApiClient(baseUrl: 'http://test', client: backend)),
        playerProvider.overrideWith(FakePlayerController.new),
      ],
      child: const ResonanceApp(),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('first launch shows the personal-use disclaimer once', (tester) async {
    await pumpApp(tester, acceptedDisclaimer: false);
    expect(find.textContaining('personal-use player'), findsOneWidget);
    await tester.ensureVisible(find.text('Get started'));
    await tester.tap(find.text('Get started'));
    await tester.pumpAndSettle();
    expect(find.textContaining('personal-use player'), findsNothing);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('disclaimer_accepted'), isTrue);
  });

  testWidgets('home shows greeting and recently played', (tester) async {
    await pumpApp(tester);
    expect(find.text('Good evening'), findsOneWidget);
    expect(find.text('Recently played'), findsOneWidget);
    expect(find.text('One More Time'), findsOneWidget);
  });

  testWidgets('searching opens Browse results and tapping a song plays from it', (tester) async {
    await pumpApp(tester);
    await tester.tap(find.text('Search').last);
    await tester.pumpAndSettle();
    expect(find.text('Browse all'), findsOneWidget);
    await tester.tap(find.byType(SearchBar).first);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'daft punk');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    expect(find.text('Songs'), findsWidgets);
    expect(find.text('Digital Love'), findsOneWidget);
    await tester.tap(find.text('Digital Love'));
    await tester.pumpAndSettle();
    expect(FakePlayerController.played.single.map((t) => t.id), ['yt:2']);
    expect(find.byType(NavigationBar), findsOneWidget);

    // The search is remembered for next time.
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList('recent_searches'), ['daft punk']);
  });

  testWidgets('a wide window uses the sidebar and the player bar instead of tabs', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await pumpApp(tester);
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.text('Your Library'), findsOneWidget);
    expect(find.text('Liked Songs'), findsWidgets);
    expect(find.byType(NowPlayingBar), findsOneWidget);
  });
}
