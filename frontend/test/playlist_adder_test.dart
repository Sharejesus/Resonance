import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:resonance/providers/app_providers.dart';
import 'package:resonance/providers/player_provider.dart';
import 'package:resonance/screens/library/playlist_screen.dart';
import 'package:resonance/services/api_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'widget_test.dart' show FakePlayerController;

Map<String, Object?> _song(String id, String title, String key) => {
  'id': id,
  'kind': 'song',
  'title': title,
  'artist': 'Daft Punk',
  'duration': 300,
  'platform': 'youtube',
  'song_key': key,
};

http.Response _json(Object body) =>
    http.Response(jsonEncode(body), 200, headers: {'content-type': 'application/json; charset=utf-8'});

void main() {
  testWidgets('a playlist suggests songs and searches for more, each with an Add button', (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final inPlaylist = [_song('yt:1', 'One More Time', 'daftpunk:onemoretime')];
    final added = <String>[];
    final radioExcludes = <String>[];
    final backend = MockClient((request) async {
      final path = Uri.decodeComponent(request.url.path);
      if (path == '/library/playlists/Road trip/tracks' && request.method == 'POST') {
        final id = (jsonDecode(request.body) as Map<String, Object?>)['track_id']! as String;
        added.add(id);
        inPlaylist.add(_song(id, 'Added $id', 'k:$id'));
        return _json({'name': 'Road trip', 'type': 'music', 'tracks': inPlaylist});
      }
      if (path == '/library/playlists/Road trip') {
        return _json({'name': 'Road trip', 'type': 'music', 'tracks': inPlaylist});
      }
      if (path.startsWith('/recommendations/radio/')) {
        radioExcludes.add(request.url.queryParameters['exclude'] ?? '');
        return _json([
          // Another copy of a song already in the playlist: never suggested.
          _song('sc:9', 'One More Time (Official Audio)', 'daftpunk:onemoretime'),
          _song('yt:2', 'Digital Love', 'daftpunk:digitallove'),
        ]);
      }
      if (path == '/browse/search') {
        return _json({
          'query': request.url.queryParameters['q'],
          'songs': [_song('yt:3', 'Around the World', 'daftpunk:aroundtheworld')],
        });
      }
      return _json([]);
    });
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          prefsProvider.overrideWithValue(prefs),
          apiProvider.overrideWithValue(ApiClient(baseUrl: 'http://test', client: backend)),
          playerProvider.overrideWith(FakePlayerController.new),
        ],
        child: const MaterialApp(home: PlaylistScreen(name: 'Road trip')),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Recommended'), findsOneWidget);
    expect(radioExcludes.single, 'yt:1');
    expect(find.text('Digital Love'), findsOneWidget);
    expect(find.text('One More Time (Official Audio)'), findsNothing);

    await tester.tap(find.widgetWithText(OutlinedButton, 'Add'));
    await tester.pumpAndSettle();
    expect(added, ['yt:2']);
    expect(find.text('Added'), findsOneWidget);

    // The header's "Add songs" button opens the search.
    await tester.tap(find.byTooltip('Add songs'));
    await tester.pumpAndSettle();
    expect(find.text("Let's find something for your playlist"), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Search for songs'), 'around');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(find.text('Around the World'), findsOneWidget);
    await tester.tap(find.widgetWithText(OutlinedButton, 'Add'));
    await tester.pumpAndSettle();
    expect(added, ['yt:2', 'yt:3']);
  });
}
