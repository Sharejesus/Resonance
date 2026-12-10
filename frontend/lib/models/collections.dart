import 'track.dart';

class SearchResults {
  const SearchResults({
    required this.query,
    this.songs = const [],
    this.podcasts = const [],
    this.artists = const [],
    this.albums = const [],
    this.failedSources = const [],
  });

  factory SearchResults.fromJson(Json json) => SearchResults(
        query: json['query'] is String ? json['query']! as String : '',
        songs: listOf(json['songs'], Track.fromJson),
        podcasts: listOf(json['podcasts'], Podcast.fromJson),
        artists: listOf(json['artists'], Artist.fromJson),
        albums: listOf(json['albums'], Album.fromJson),
        failedSources: (json['failed_sources'] as List<Object?>? ?? []).whereType<String>().toList(),
      );

  final String query;
  final List<Track> songs;
  final List<Podcast> podcasts;
  final List<Artist> artists;
  final List<Album> albums;
  final List<String> failedSources;
}

class Suggestion {
  const Suggestion({required this.text, required this.kind, this.trackId});

  factory Suggestion.fromJson(Json json) => Suggestion(
        text: json['text'] as String? ?? '',
        kind: json['kind'] as String? ?? 'query',
        trackId: json['track_id'] as String?,
      );

  final String text;
  final String kind;
  final String? trackId;
}

class ArtistPage {
  const ArtistPage({required this.artist, required this.topTracks, required this.discography, required this.albums});

  factory ArtistPage.fromJson(Json json) => ArtistPage(
        artist: Artist.fromJson(json['artist']! as Json),
        topTracks: listOf(json['top_tracks'], Track.fromJson),
        discography: listOf(json['discography'], Track.fromJson),
        albums: listOf(json['albums'], Album.fromJson),
      );

  final Artist artist;
  final List<Track> topTracks;
  final List<Track> discography;
  final List<Album> albums;
}

class AlbumPage {
  const AlbumPage({required this.album, required this.tracks});

  factory AlbumPage.fromJson(Json json) =>
      AlbumPage(album: Album.fromJson(json['album']! as Json), tracks: listOf(json['tracks'], Track.fromJson));

  final Album album;
  final List<Track> tracks;
}

class PodcastPage {
  const PodcastPage({required this.podcast, required this.episodes});

  factory PodcastPage.fromJson(Json json) => PodcastPage(
        podcast: Podcast.fromJson(json['podcast']! as Json),
        episodes: listOf(json['episodes'], Track.fromJson),
      );

  final Podcast podcast;
  final List<Track> episodes;
}

class PlaylistSummary {
  const PlaylistSummary({required this.name, required this.type, required this.trackCount, this.artworkUrls = const []});

  factory PlaylistSummary.fromJson(Json json) => PlaylistSummary(
        name: json['name'] as String? ?? '',
        type: json['type'] as String? ?? 'mixed',
        trackCount: (json['track_count'] as num? ?? 0).toInt(),
        artworkUrls: (json['artwork_urls'] as List<Object?>? ?? []).whereType<String>().toList(),
      );

  final String name;
  final String type;
  final int trackCount;
  final List<String> artworkUrls;
}

class Playlist {
  const Playlist({required this.name, required this.type, required this.tracks, required this.codes});

  factory Playlist.fromJson(Json json) => Playlist(
        name: json['name'] as String? ?? '',
        type: json['type'] as String? ?? 'mixed',
        tracks: listOf(json['tracks'], Track.fromJson),
        codes: (json['codes'] as List<Object?>? ?? []).whereType<String>().toList(),
      );

  final String name;
  final String type;
  final List<Track> tracks;
  final List<String> codes;
}

class HomeFeed {
  const HomeFeed({required this.greeting, required this.recentlyPlayed, required this.quickPicks, required this.madeForYou});

  factory HomeFeed.fromJson(Json json) => HomeFeed(
        greeting: json['greeting'] as String? ?? 'Hello',
        recentlyPlayed: listOf(json['recently_played'], Track.fromJson),
        quickPicks: listOf(json['quick_picks'], PlaylistSummary.fromJson),
        madeForYou: listOf(json['made_for_you'], Track.fromJson),
      );

  final String greeting;
  final List<Track> recentlyPlayed;
  final List<PlaylistSummary> quickPicks;
  final List<Track> madeForYou;
}

class Recommendations {
  const Recommendations({
    required this.generatedAt,
    required this.mixed,
    required this.similar,
    required this.exploratory,
    required this.newEpisodes,
    required this.podcasts,
  });

  factory Recommendations.fromJson(Json json) => Recommendations(
        generatedAt: DateTime.tryParse(json['generated_at'] as String? ?? '') ?? DateTime.now(),
        mixed: listOf(json['mixed'], Track.fromJson),
        similar: listOf(json['similar'], Track.fromJson),
        exploratory: listOf(json['exploratory'], Track.fromJson),
        newEpisodes: listOf(json['new_episodes'], Track.fromJson),
        podcasts: listOf(json['podcasts'], Podcast.fromJson),
      );

  final DateTime generatedAt;
  final List<Track> mixed;
  final List<Track> similar;
  final List<Track> exploratory;
  final List<Track> newEpisodes;
  final List<Podcast> podcasts;
}

class DownloadItem {
  const DownloadItem({required this.track, required this.status, required this.progress, required this.sizeBytes, this.error = ''});

  factory DownloadItem.fromJson(Json json) => DownloadItem(
        track: Track.fromJson(json['track']! as Json),
        status: json['status'] as String? ?? 'queued',
        progress: (json['progress'] as num? ?? 0).toDouble(),
        sizeBytes: (json['size_bytes'] as num? ?? 0).toInt(),
        error: json['error'] as String? ?? '',
      );

  final Track track;
  final String status;
  final double progress;
  final int sizeBytes;
  final String error;

  bool get active => status == 'queued' || status == 'downloading';
}

class StorageUsage {
  const StorageUsage({
    required this.downloadsBytes,
    required this.downloadsCount,
    required this.cacheBytes,
    required this.cacheCount,
    required this.cacheLimitBytes,
    required this.root,
  });

  factory StorageUsage.fromJson(Json json) => StorageUsage(
        downloadsBytes: (json['downloads_bytes'] as num? ?? 0).toInt(),
        downloadsCount: (json['downloads_count'] as num? ?? 0).toInt(),
        cacheBytes: (json['cache_bytes'] as num? ?? 0).toInt(),
        cacheCount: (json['cache_count'] as num? ?? 0).toInt(),
        cacheLimitBytes: (json['cache_limit_bytes'] as num? ?? 0).toInt(),
        root: json['root'] as String? ?? '',
      );

  final int downloadsBytes;
  final int downloadsCount;
  final int cacheBytes;
  final int cacheCount;
  final int cacheLimitBytes;
  final String root;
}

class ServerSettings {
  const ServerSettings({
    required this.audioQuality,
    required this.cacheEnabled,
    required this.cacheLimitMb,
    this.catboxEnabled = false,
    this.catboxUserhash = '',
    this.networkAccess = false,
    required this.checkNewEpisodesOnOpen,
    required this.cookiesFile,
    required this.cookiesFromBrowser,
  });

  factory ServerSettings.fromJson(Json json) => ServerSettings(
        audioQuality: json['audio_quality'] as String? ?? 'mp3_320',
        cacheEnabled: json['cache_enabled'] as bool? ?? true,
        cacheLimitMb: (json['cache_limit_mb'] as num? ?? 2048).toInt(),
        catboxEnabled: json['catbox_enabled'] as bool? ?? false,
        catboxUserhash: json['catbox_userhash'] as String? ?? '',
        networkAccess: json['network_access'] as bool? ?? false,
        checkNewEpisodesOnOpen: json['check_new_episodes_on_open'] as bool? ?? true,
        cookiesFile: json['cookies_file'] as String? ?? '',
        cookiesFromBrowser: json['cookies_from_browser'] as String? ?? '',
      );

  final String audioQuality;
  final bool cacheEnabled;
  final int cacheLimitMb;
  final bool catboxEnabled;
  final String catboxUserhash;
  final bool networkAccess;
  final bool checkNewEpisodesOnOpen;
  final String cookiesFile;
  final String cookiesFromBrowser;
}

/// State of the backend's PIN lock (`GET /auth/status`).
class AuthStatus {
  const AuthStatus({
    required this.pinSet,
    required this.unlocked,
    this.retryAfter = 0,
    this.canSetUp = false,
    this.isLocal = true,
    this.desktopApp = false,
    this.networkAccess = false,
    this.lanAddresses = const [],
  });

  factory AuthStatus.fromJson(Json json) => AuthStatus(
        pinSet: json['pin_set'] as bool? ?? false,
        unlocked: json['unlocked'] as bool? ?? true,
        retryAfter: (json['retry_after'] as num? ?? 0).toInt(),
        canSetUp: json['can_set_up'] as bool? ?? false,
        isLocal: json['is_local'] as bool? ?? true,
        desktopApp: json['desktop_app'] as bool? ?? false,
        networkAccess: json['network_access'] as bool? ?? false,
        lanAddresses: (json['lan_addresses'] as List<Object?>? ?? []).whereType<String>().toList(),
      );

  /// A backend without the lock feature (or unreachable) behaves as unlocked.
  static const open = AuthStatus(pinSet: false, unlocked: true);

  final bool pinSet;
  final bool unlocked;
  final int retryAfter;
  final bool canSetUp;
  final bool isLocal;

  /// This is the desktop app on the backend's computer, which the website's PIN doesn't lock.
  final bool desktopApp;
  final bool networkAccess;
  final List<String> lanAddresses;

  bool get locked => pinSet && !unlocked;
}
