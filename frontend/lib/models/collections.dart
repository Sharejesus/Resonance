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
  const PlaylistSummary({
    required this.name,
    required this.type,
    required this.trackCount,
    this.artworkUrls = const [],
  });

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

/// Result of importing a playlist from another service (`POST /library/playlists/import`).
class PlaylistImport {
  const PlaylistImport({
    required this.playlist,
    required this.source,
    required this.added,
    required this.duplicates,
    this.truncated = false,
  });

  factory PlaylistImport.fromJson(Json json) => PlaylistImport(
    playlist: Playlist.fromJson(json['playlist'] as Json? ?? const {}),
    source: json['source'] as String? ?? '',
    added: (json['added'] as num? ?? 0).toInt(),
    duplicates: (json['duplicates'] as num? ?? 0).toInt(),
    truncated: json['truncated'] as bool? ?? false,
  );

  final Playlist playlist;
  final String source;
  final int added;
  final int duplicates;

  /// The service only shared part of the playlist (Spotify without an API key: 100 songs).
  final bool truncated;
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
  const HomeFeed({
    required this.greeting,
    required this.recentlyPlayed,
    required this.quickPicks,
    required this.madeForYou,
  });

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
  const DownloadItem({
    required this.track,
    required this.status,
    required this.progress,
    required this.sizeBytes,
    this.error = '',
  });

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
    checkNewEpisodesOnOpen: json['check_new_episodes_on_open'] as bool? ?? true,
    cookiesFile: json['cookies_file'] as String? ?? '',
    cookiesFromBrowser: json['cookies_from_browser'] as String? ?? '',
  );

  final String audioQuality;
  final bool cacheEnabled;
  final int cacheLimitMb;
  final bool catboxEnabled;
  final String catboxUserhash;
  final bool checkNewEpisodesOnOpen;
  final String cookiesFile;
  final String cookiesFromBrowser;
}

class LyricLine {
  const LyricLine(this.time, this.text);

  final Duration time;
  final String text;
}

class Lyrics {
  const Lyrics({
    this.found = false,
    this.instrumental = false,
    this.synced = const [],
    this.plain = '',
    this.source = '',
  });

  factory Lyrics.fromJson(Json json) => Lyrics(
    found: json['found'] == true,
    instrumental: json['instrumental'] == true,
    synced: [
      for (final line in (json['synced'] as List<Object?>? ?? const []).whereType<Map<String, Object?>>())
        LyricLine(
          Duration(milliseconds: (((line['time'] as num?) ?? 0) * 1000).round()),
          line['text'] as String? ?? '',
        ),
    ],
    plain: json['plain'] as String? ?? '',
    source: json['source'] as String? ?? '',
  );

  final bool found;
  final bool instrumental;
  final List<LyricLine> synced;
  final String plain;
  final String source;

  bool get isSynced => synced.isNotEmpty;

  /// Index of the line being sung at [position], or -1 before the first line.
  int lineAt(Duration position) {
    var lo = 0;
    var hi = synced.length - 1;
    var found = -1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      if (synced[mid].time <= position) {
        found = mid;
        lo = mid + 1;
      } else {
        hi = mid - 1;
      }
    }
    return found;
  }
}

class CountedTrack {
  const CountedTrack({required this.track, required this.plays, required this.minutes});

  factory CountedTrack.fromJson(Json json) => CountedTrack(
    track: Track.fromJson(json['track']! as Json),
    plays: (json['plays'] as num? ?? 0).toInt(),
    minutes: (json['minutes'] as num? ?? 0).toDouble(),
  );

  final Track track;
  final int plays;
  final double minutes;
}

class CountedName {
  const CountedName({required this.name, required this.plays, required this.minutes, this.artworkUrl = ''});

  factory CountedName.fromJson(Json json) => CountedName(
    name: json['name'] as String? ?? '',
    plays: (json['plays'] as num? ?? 0).toInt(),
    minutes: (json['minutes'] as num? ?? 0).toDouble(),
    artworkUrl: json['artwork_url'] as String? ?? '',
  );

  final String name;
  final int plays;
  final double minutes;
  final String artworkUrl;
}

class ListeningStats {
  const ListeningStats({
    required this.days,
    this.plays = 0,
    this.minutes = 0,
    this.distinctTracks = 0,
    this.distinctArtists = 0,
    this.streakDays = 0,
    this.topTracks = const [],
    this.topArtists = const [],
    this.topGenres = const [],
    this.byHour = const [],
  });

  factory ListeningStats.fromJson(Json json) => ListeningStats(
    days: (json['days'] as num? ?? 0).toInt(),
    plays: (json['plays'] as num? ?? 0).toInt(),
    minutes: (json['minutes'] as num? ?? 0).toDouble(),
    distinctTracks: (json['distinct_tracks'] as num? ?? 0).toInt(),
    distinctArtists: (json['distinct_artists'] as num? ?? 0).toInt(),
    streakDays: (json['streak_days'] as num? ?? 0).toInt(),
    topTracks: listOf(json['top_tracks'], CountedTrack.fromJson),
    topArtists: listOf(json['top_artists'], CountedName.fromJson),
    topGenres: listOf(json['top_genres'], CountedName.fromJson),
    byHour: [for (final n in (json['by_hour'] as List<Object?>? ?? const [])) (n as num? ?? 0).toInt()],
  );

  final int days;
  final int plays;
  final double minutes;
  final int distinctTracks;
  final int distinctArtists;
  final int streakDays;
  final List<CountedTrack> topTracks;
  final List<CountedName> topArtists;
  final List<CountedName> topGenres;
  final List<int> byHour;
}

/// Result of uploading songs from this computer (`POST /library/uploads`).
class UploadResult {
  const UploadResult({
    required this.tracks,
    this.added = 0,
    this.duplicates = 0,
    this.alreadyUploaded = 0,
    this.failed = const [],
  });

  factory UploadResult.fromJson(Json json) => UploadResult(
    tracks: listOf(json['tracks'], Track.fromJson),
    added: (json['added'] as num? ?? 0).toInt(),
    duplicates: (json['duplicates'] as num? ?? 0).toInt(),
    alreadyUploaded: (json['already_uploaded'] as num? ?? 0).toInt(),
    failed: [
      for (final f in (json['failed'] as List<Object?>? ?? []).whereType<Map<String, Object?>>())
        (f['file'] as String? ?? '', f['reason'] as String? ?? ''),
    ],
  );

  final List<Track> tracks;
  final int added;
  final int duplicates;
  final int alreadyUploaded;

  /// (file name, reason) for files that couldn't be added.
  final List<(String, String)> failed;

  String summary(String? playlist) {
    String songs(int n) => '$n ${n == 1 ? 'song' : 'songs'}';
    if (playlist == null) {
      return [
        'Uploaded ${songs(tracks.length - alreadyUploaded)}',
        if (alreadyUploaded > 0) '${songs(alreadyUploaded)} already uploaded',
        'find them in Downloads',
      ].join(' · ');
    }
    return ['Added ${songs(added)} to $playlist', if (duplicates > 0) '${songs(duplicates)} already in it'].join(' · ');
  }
}
