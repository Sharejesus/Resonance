import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/collections.dart';
import '../models/track.dart';

/// Error with a message that is safe to show to the user.
class ApiException implements Exception {
  ApiException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => message;
}

class ApiClient {
  ApiClient({required this.baseUrl, this.token = '', http.Client? client}) : _client = client ?? http.Client();

  final String baseUrl;

  /// The legacy RESONANCE_TOKEN, if the backend was started with one.
  final String token;
  final http.Client _client;

  Map<String, String> get authHeaders => token.isEmpty ? const {} : {'Authorization': 'Bearer $token'};

  Uri _uri(String path, [Map<String, String>? query]) {
    final base = Uri.parse(baseUrl.endsWith('/') ? baseUrl.substring(0, baseUrl.length - 1) : baseUrl);
    return base.replace(path: '${base.path}$path', queryParameters: query?.isEmpty ?? true ? null : query);
  }

  static String _seg(String value) => Uri.encodeComponent(value);

  /// URL the audio player opens; the backend serves a local file or relays the source.
  String streamUrl(String trackId) => _uri('/playback/${_seg(trackId)}/stream').toString();

  String get exportUrl => _uri('/settings/export').toString();

  Future<Object?> _send(
    String method,
    String path, {
    Map<String, String>? query,
    Object? body,
    Duration timeout = const Duration(seconds: 60),
  }) async {
    final request = http.Request(method, _uri(path, query))..headers.addAll(authHeaders);
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    final http.Response response;
    try {
      response = await http.Response.fromStream(await _client.send(request).timeout(timeout));
    } on TimeoutException {
      throw ApiException('The request took too long. Check that the Resonance backend is running.');
    } on Exception {
      throw ApiException("Can't reach the Resonance backend at $baseUrl.");
    }
    final text = utf8.decode(response.bodyBytes);
    if (response.statusCode >= 400) {
      var message = 'Something went wrong (${response.statusCode}).';
      try {
        final decoded = jsonDecode(text);
        if (decoded is Map && decoded['detail'] is String) message = decoded['detail'] as String;
      } on FormatException {
        // Non-JSON error body: keep the generic message.
      }
      throw ApiException(message, statusCode: response.statusCode);
    }
    if (text.isEmpty) return null;
    return jsonDecode(text);
  }

  Future<Json> _json(String method, String path, {Map<String, String>? query, Object? body, Duration? timeout}) async =>
      (await _send(method, path, query: query, body: body, timeout: timeout ?? const Duration(seconds: 60))
          as Map<String, Object?>?) ??
      <String, Object?>{};

  Future<List<Object?>> _list(
    String path, {
    Map<String, String>? query,
    String method = 'GET',
    Duration? timeout,
  }) async =>
      (await _send(method, path, query: query, timeout: timeout ?? const Duration(seconds: 60)) as List<Object?>?) ??
      <Object?>[];

  // Browse ------------------------------------------------------------------

  Future<bool> health() async {
    try {
      await _send('GET', '/health', timeout: const Duration(seconds: 5));
      return true;
    } on ApiException {
      return false;
    }
  }

  Future<SearchResults> search(String query, {String type = 'all'}) async => SearchResults.fromJson(
    await _json('GET', '/browse/search', query: {'q': query, 'type': type}, timeout: const Duration(seconds: 90)),
  );

  Future<List<Suggestion>> suggest(String query) async =>
      listOf(await _list('/browse/suggest', query: {'q': query}), Suggestion.fromJson);

  Future<List<Track>> trending() async =>
      listOf(await _list('/browse/trending', timeout: const Duration(seconds: 120)), Track.fromJson);

  Future<ArtistPage> artist(String name) async => ArtistPage.fromJson(
    await _json('GET', '/browse/artist', query: {'name': name}, timeout: const Duration(seconds: 90)),
  );

  Future<AlbumPage> album(String id) async => AlbumPage.fromJson(await _json('GET', '/browse/album/${_seg(id)}'));

  Future<PodcastPage> podcast(String id) async =>
      PodcastPage.fromJson(await _json('GET', '/browse/podcast/${_seg(id)}', timeout: const Duration(seconds: 90)));

  Future<Podcast> setFollow(String id, {required bool follow}) async =>
      Podcast.fromJson(await _json(follow ? 'PUT' : 'DELETE', '/browse/podcast/${_seg(id)}/follow'));

  Future<List<Podcast>> followedPodcasts() async => listOf(await _list('/browse/podcasts/followed'), Podcast.fromJson);

  Future<void> checkNewEpisodes() async =>
      _send('POST', '/browse/podcasts/check-new', timeout: const Duration(seconds: 180));

  // Playback ----------------------------------------------------------------

  Future<Track> trackById(String trackId) async =>
      Track.fromJson(await _json('GET', '/playback/track/${_seg(trackId)}'));

  Future<String> prepare(String trackId) async {
    final body = await _json('POST', '/playback/${_seg(trackId)}/prepare', timeout: const Duration(seconds: 120));
    return body['source_platform'] as String? ?? '';
  }

  Future<void> recordPlay(
    String trackId, {
    required bool completed,
    required bool skipped,
    required double listenedSeconds,
  }) async => _send(
    'POST',
    '/playback/history',
    body: {'track_id': trackId, 'completed': completed, 'skipped': skipped, 'listened_seconds': listenedSeconds},
  );

  Future<List<Track>> history({int limit = 20}) async =>
      listOf(await _list('/playback/history', query: {'limit': '$limit'}), Track.fromJson);

  Future<Lyrics> lyrics(String trackId) async =>
      Lyrics.fromJson(await _json('GET', '/playback/${_seg(trackId)}/lyrics', timeout: const Duration(seconds: 30)));

  /// [days] 0 means all time.
  Future<ListeningStats> stats({int days = 28}) async =>
      ListeningStats.fromJson(await _json('GET', '/playback/stats', query: {'days': '$days'}));

  /// Songs like [trackId]: song radio, and Autoplay when the queue runs out. Songs in
  /// [exclude] (ids), and other copies of them, are left out.
  Future<List<Track>> radio(String trackId, {int limit = 30, List<String> exclude = const []}) async => listOf(
    await _list(
      '/recommendations/radio/${_seg(trackId)}',
      query: {'limit': '$limit', if (exclude.isNotEmpty) 'exclude': exclude.join(',')},
      timeout: const Duration(seconds: 120),
    ),
    Track.fromJson,
  );

  Future<Track> setLiked(String trackId, {required bool liked}) async =>
      Track.fromJson(await _json(liked ? 'PUT' : 'DELETE', '/playback/${_seg(trackId)}/like'));

  Future<List<Track>> liked() async => listOf(await _list('/playback/liked'), Track.fromJson);

  // Library -----------------------------------------------------------------

  Future<HomeFeed> home() async => HomeFeed.fromJson(await _json('GET', '/library/home'));

  Future<List<PlaylistSummary>> playlists() async =>
      listOf(await _list('/library/playlists'), PlaylistSummary.fromJson);

  Future<Playlist> playlist(String name) async =>
      Playlist.fromJson(await _json('GET', '/library/playlists/${_seg(name)}'));

  Future<Playlist> createPlaylist(String name, String type) async =>
      Playlist.fromJson(await _json('POST', '/library/playlists', body: {'name': name, 'type': type}));

  /// Copies audio files from this computer into Resonance, optionally into a playlist.
  Future<UploadResult> uploadFiles(List<String> paths, {String playlist = ''}) async => UploadResult.fromJson(
    await _json(
      'POST',
      '/library/uploads',
      body: {'paths': paths, 'playlist': playlist},
      timeout: const Duration(minutes: 10),
    ),
  );

  /// Copies a Spotify / YouTube Music / YouTube / SoundCloud playlist into a new playlist.
  Future<PlaylistImport> importPlaylist(String url, {String name = ''}) async => PlaylistImport.fromJson(
    await _json(
      'POST',
      '/library/playlists/import',
      body: {'url': url, 'name': name},
      timeout: const Duration(minutes: 4),
    ),
  );

  Future<void> deletePlaylist(String name) async => _send('DELETE', '/library/playlists/${_seg(name)}');

  Future<Playlist> renamePlaylist(String name, String newName) async =>
      Playlist.fromJson(await _json('PATCH', '/library/playlists/${_seg(name)}', body: {'name': newName}));

  Future<Playlist> addToPlaylist(String name, String trackId) async =>
      Playlist.fromJson(await _json('POST', '/library/playlists/${_seg(name)}/tracks', body: {'track_id': trackId}));

  Future<Playlist> reorderPlaylist(String name, List<String> codes) async =>
      Playlist.fromJson(await _json('PUT', '/library/playlists/${_seg(name)}/tracks', body: {'tracks': codes}));

  Future<Playlist> removeFromPlaylist(String name, String code) async =>
      Playlist.fromJson(await _json('DELETE', '/library/playlists/${_seg(name)}/tracks/${_seg(code)}'));

  // Downloads & storage -----------------------------------------------------

  Future<void> download(String trackId) async => _send('POST', '/downloads/${_seg(trackId)}');

  Future<void> deleteDownload(String trackId) async => _send('DELETE', '/downloads/${_seg(trackId)}');

  Future<List<DownloadItem>> downloads() async => listOf(await _list('/downloads'), DownloadItem.fromJson);

  Future<StorageUsage> storage() async => StorageUsage.fromJson(await _json('GET', '/downloads/storage/usage'));

  Future<void> clearCache() async => _send('DELETE', '/cache');

  // Recommendations ---------------------------------------------------------

  Future<Recommendations> recommendations({bool refresh = false}) async => Recommendations.fromJson(
    await _json(
      'GET',
      '/recommendations',
      query: refresh ? {'refresh': 'true'} : null,
      timeout: const Duration(seconds: 120),
    ),
  );

  Future<void> notInterested(String trackId) async => _send('PUT', '/recommendations/not-interested/${_seg(trackId)}');

  // Settings ----------------------------------------------------------------

  Future<ServerSettings> settings() async => ServerSettings.fromJson(await _json('GET', '/settings'));

  Future<ServerSettings> updateSettings(Map<String, Object?> changes) async =>
      ServerSettings.fromJson(await _json('PUT', '/settings', body: changes));
}
