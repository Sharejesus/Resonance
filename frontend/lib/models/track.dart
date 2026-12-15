typedef Json = Map<String, Object?>;

String _str(Object? value) => value is String ? value : '';
double _num(Object? value) => value is num ? value.toDouble() : 0;
bool _bool(Object? value) => value is bool && value;
DateTime? _date(Object? value) => value is String ? DateTime.tryParse(value) : null;

List<T> listOf<T>(Object? value, T Function(Json json) parse) {
  if (value is! List) return <T>[];
  return value.whereType<Map<String, Object?>>().map(parse).toList();
}

enum TrackKind { song, episode }

class Track {
  const Track({
    required this.id,
    required this.kind,
    required this.title,
    this.artist = '',
    this.album = '',
    this.albumId = '',
    this.podcastId = '',
    this.podcastName = '',
    this.duration = Duration.zero,
    this.artworkUrl = '',
    this.platform = '',
    this.genre = '',
    this.publishedAt,
    this.qualityKbps = 0,
    this.liked = false,
    this.downloaded = false,
    this.cached = false,
    this.code,
    this._songKey = '',
  });

  factory Track.fromJson(Json json) => Track(
    id: _str(json['id']),
    kind: json['kind'] == 'episode' ? TrackKind.episode : TrackKind.song,
    title: _str(json['title']),
    artist: _str(json['artist']),
    album: _str(json['album']),
    albumId: _str(json['album_id']),
    podcastId: _str(json['podcast_id']),
    podcastName: _str(json['podcast_name']),
    duration: Duration(milliseconds: (_num(json['duration']) * 1000).round()),
    artworkUrl: _str(json['artwork_url']),
    platform: _str(json['platform']),
    genre: _str(json['genre']),
    publishedAt: _date(json['published_at']),
    qualityKbps: _num(json['quality_kbps']),
    liked: _bool(json['liked']),
    downloaded: _bool(json['downloaded']),
    cached: _bool(json['cached']),
    code: json['code'] is String ? json['code']! as String : null,
    songKey: _str(json['song_key']),
  );

  final String id;
  final TrackKind kind;
  final String title;
  final String artist;
  final String album;
  final String albumId;
  final String podcastId;
  final String podcastName;
  final Duration duration;
  final String artworkUrl;
  final String platform;
  final String genre;
  final DateTime? publishedAt;
  final double qualityKbps;
  final bool liked;
  final bool downloaded;
  final bool cached;
  final String? code;
  final String _songKey;

  /// The same for every copy of one song (the catalog's, a video...), from the backend;
  /// falls back to the id for tracks saved before it existed.
  String get songKey => _songKey.isNotEmpty ? _songKey : 'id:$id';

  /// Another copy of the same song (or the same track).
  bool sameSong(Track other) => songKey == other.songKey;

  bool get isEpisode => kind == TrackKind.episode;

  /// Uploaded from this computer (see backend services/upload_service.py).
  bool get isUpload => id.startsWith('local:');

  /// Inverse of [Track.fromJson], used to remember the queue between launches.
  Json toJson() => {
    'id': id,
    'kind': isEpisode ? 'episode' : 'song',
    'title': title,
    'artist': artist,
    'album': album,
    'album_id': albumId,
    'podcast_id': podcastId,
    'podcast_name': podcastName,
    'duration': duration.inMilliseconds / 1000,
    'artwork_url': artworkUrl,
    'platform': platform,
    'genre': genre,
    'published_at': publishedAt?.toIso8601String(),
    'quality_kbps': qualityKbps,
    'liked': liked,
    'downloaded': downloaded,
    'cached': cached,
    'code': code,
    'song_key': _songKey,
  };

  String get subtitle => isEpisode ? (podcastName.isNotEmpty ? podcastName : artist) : artist;

  Track copyWith({bool? liked, bool? downloaded}) => Track(
    id: id,
    kind: kind,
    title: title,
    artist: artist,
    album: album,
    albumId: albumId,
    podcastId: podcastId,
    podcastName: podcastName,
    duration: duration,
    artworkUrl: artworkUrl,
    platform: platform,
    genre: genre,
    publishedAt: publishedAt,
    qualityKbps: qualityKbps,
    liked: liked ?? this.liked,
    downloaded: downloaded ?? this.downloaded,
    cached: cached,
    code: code,
    songKey: _songKey,
  );

  @override
  bool operator ==(Object other) => other is Track && other.id == id;

  @override
  int get hashCode => id.hashCode;
}

class Podcast {
  const Podcast({
    required this.id,
    required this.name,
    this.author = '',
    this.artworkUrl = '',
    this.platform = '',
    this.genre = '',
    this.episodeCount = 0,
    this.latestEpisodeAt,
    this.followed = false,
    this.newEpisodes = 0,
  });

  factory Podcast.fromJson(Json json) => Podcast(
    id: _str(json['id']),
    name: _str(json['name']),
    author: _str(json['author']),
    artworkUrl: _str(json['artwork_url']),
    platform: _str(json['platform']),
    genre: _str(json['genre']),
    episodeCount: _num(json['episode_count']).round(),
    latestEpisodeAt: _date(json['latest_episode_at']),
    followed: _bool(json['followed']),
    newEpisodes: _num(json['new_episodes']).round(),
  );

  final String id;
  final String name;
  final String author;
  final String artworkUrl;
  final String platform;
  final String genre;
  final int episodeCount;
  final DateTime? latestEpisodeAt;
  final bool followed;
  final int newEpisodes;
}

class Artist {
  const Artist({required this.id, required this.name, this.artworkUrl = ''});

  factory Artist.fromJson(Json json) =>
      Artist(id: _str(json['id']), name: _str(json['name']), artworkUrl: _str(json['artwork_url']));

  final String id;
  final String name;
  final String artworkUrl;
}

class Album {
  const Album({required this.id, required this.title, this.artist = '', this.artworkUrl = '', this.year});

  factory Album.fromJson(Json json) => Album(
    id: _str(json['id']),
    title: _str(json['title']),
    artist: _str(json['artist']),
    artworkUrl: _str(json['artwork_url']),
    year: json['year'] is int ? json['year']! as int : null,
  );

  final String id;
  final String title;
  final String artist;
  final String artworkUrl;
  final int? year;
}
