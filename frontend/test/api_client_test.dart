import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:resonance/services/api_client.dart';

void main() {
  test('builds stream URLs with encoded ids', () {
    final api = ApiClient(baseUrl: 'http://127.0.0.1:8090/');
    expect(api.streamUrl('yt:abc'), 'http://127.0.0.1:8090/playback/yt%3Aabc/stream');
  });

  test('parses search results and sends the token', () async {
    late http.Request seen;
    final api = ApiClient(
      baseUrl: 'http://host:8090',
      token: 't0k',
      client: MockClient((request) async {
        seen = request;
        return http.Response(
          jsonEncode({
            'query': 'daft punk',
            'songs': [
              {
                'id': 'yt:1',
                'kind': 'song',
                'title': 'One More Time',
                'artist': 'Daft Punk',
                'duration': 320.5,
                'platform': 'youtube',
                'downloaded': true,
                'code': 'RSN-ABCDE',
              },
            ],
            'podcasts': [
              {'id': 'itunes:9', 'name': 'Show', 'episode_count': 12, 'latest_episode_at': '2026-12-01T10:00:00'},
            ],
            'artists': [],
            'albums': [],
            'failed_sources': ['soundcloud'],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    final results = await api.search('daft punk');
    expect(seen.url.path, '/browse/search');
    expect(seen.url.queryParameters['q'], 'daft punk');
    expect(seen.headers['Authorization'], 'Bearer t0k');
    expect(results.songs.single.duration, const Duration(milliseconds: 320500));
    expect(results.songs.single.downloaded, isTrue);
    expect(results.songs.single.code, 'RSN-ABCDE');
    expect(results.podcasts.single.episodeCount, 12);
    expect(results.failedSources, ['soundcloud']);
  });

  test('turns backend errors into friendly messages', () async {
    final api = ApiClient(
      baseUrl: 'http://host:8090',
      client: MockClient(
        (_) async => http.Response(
          jsonEncode({'detail': "Couldn't find this track. Try again later or search for an alternative."}),
          404,
        ),
      ),
    );
    await expectLater(
      api.prepare('yt:gone'),
      throwsA(
        isA<ApiException>()
            .having((e) => e.message, 'message', startsWith("Couldn't find this track"))
            .having((e) => e.statusCode, 'status', 404),
      ),
    );
  });

  test('reports an unreachable backend without crashing', () async {
    final api = ApiClient(
      baseUrl: 'http://host:8090',
      client: MockClient((_) async => throw http.ClientException('refused')),
    );
    expect(await api.health(), isFalse);
    await expectLater(api.home(), throwsA(isA<ApiException>()));
  });
}
