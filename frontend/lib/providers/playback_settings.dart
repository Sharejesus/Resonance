import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'app_providers.dart';

/// Equalizer band centre frequencies in Hz.
const eqBands = <int>[60, 150, 400, 1000, 2400, 15000];

String eqBandLabel(int hz) => hz >= 1000 ? '${hz ~/ 1000}${hz % 1000 == 0 ? '' : '.${(hz % 1000) ~/ 100}'}k' : '$hz';

/// Gains in dB for each of [eqBands].
const eqPresets = <String, List<double>>{
  'Flat': [0, 0, 0, 0, 0, 0],
  'Bass booster': [6, 4, 1, 0, 0, 0],
  'Bass reducer': [-6, -4, -1, 0, 0, 0],
  'Treble booster': [0, 0, 0, 1, 4, 6],
  'Vocal': [-2, -1, 1, 3, 3, 0],
  'Acoustic': [3, 2, 1, 1, 3, 2],
  'Electronic': [5, 3, 0, -1, 2, 4],
  'Hip-hop': [5, 4, 0, 1, -1, 2],
  'Rock': [4, 2, -1, 1, 3, 4],
  'Pop': [-1, 1, 3, 3, 1, -1],
  'Classical': [3, 2, 0, 0, -1, 3],
  'Late night': [3, 2, 1, -1, -2, -3],
};

class PlaybackSettings {
  const PlaybackSettings({
    this.fadeSeconds = 0,
    this.normalize = true,
    this.eqEnabled = false,
    this.eqGains = const [0, 0, 0, 0, 0, 0],
    this.autoplay = true,
    this.privateSession = false,
    this.volume = 100,
    this.speed = 1.0,
    this.podcastSpeed = 1.0,
  });

  /// Fade out the end of a song and fade in the next, 0 to 12 seconds (0 = off).
  final int fadeSeconds;

  /// Even out loudness between songs.
  final bool normalize;
  final bool eqEnabled;
  final List<double> eqGains;

  /// Keep playing similar songs when the queue runs out.
  final bool autoplay;

  /// Don't add plays to history, stats or recommendations.
  final bool privateSession;

  /// 0 to 100.
  final double volume;
  final double speed;
  final double podcastSpeed;

  String get eqPresetName =>
      eqPresets.entries.where((e) => _same(e.value, eqGains)).map((e) => e.key).firstOrNull ?? 'Custom';

  static bool _same(List<double> a, List<double> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if ((a[i] - b[i]).abs() > 0.05) return false;
    }
    return true;
  }

  /// mpv audio filter chain for these settings, or '' for none.
  String get audioFilter {
    final filters = <String>[
      if (eqEnabled)
        for (var i = 0; i < eqBands.length && i < eqGains.length; i++)
          if (eqGains[i].abs() > 0.05) 'equalizer=f=${eqBands[i]}:t=q:w=1:g=${eqGains[i].toStringAsFixed(1)}',
      // Aim near the -14 LUFS that streaming services normalise to.
      if (normalize) 'loudnorm=I=-14:TP=-1.5:LRA=11',
    ];
    return filters.isEmpty ? '' : 'lavfi=[${filters.join(',')}]';
  }

  PlaybackSettings copyWith({
    int? fadeSeconds,
    bool? normalize,
    bool? eqEnabled,
    List<double>? eqGains,
    bool? autoplay,
    bool? privateSession,
    double? volume,
    double? speed,
    double? podcastSpeed,
  }) => PlaybackSettings(
    fadeSeconds: fadeSeconds ?? this.fadeSeconds,
    normalize: normalize ?? this.normalize,
    eqEnabled: eqEnabled ?? this.eqEnabled,
    eqGains: eqGains ?? this.eqGains,
    autoplay: autoplay ?? this.autoplay,
    privateSession: privateSession ?? this.privateSession,
    volume: volume ?? this.volume,
    speed: speed ?? this.speed,
    podcastSpeed: podcastSpeed ?? this.podcastSpeed,
  );

  Map<String, Object?> toJson() => {
    'fade_seconds': fadeSeconds,
    'normalize': normalize,
    'eq_enabled': eqEnabled,
    'eq_gains': eqGains,
    'autoplay': autoplay,
    'volume': volume,
    'speed': speed,
    'podcast_speed': podcastSpeed,
    // A private session is deliberately not remembered: it ends when the app closes.
  };

  factory PlaybackSettings.fromJson(Map<String, Object?> json) {
    double number(Object? v, double fallback) => v is num ? v.toDouble() : fallback;
    final gains = json['eq_gains'];
    return PlaybackSettings(
      fadeSeconds: number(json['fade_seconds'], 0).round().clamp(0, 12),
      normalize: json['normalize'] is bool ? json['normalize']! as bool : true,
      eqEnabled: json['eq_enabled'] == true,
      eqGains: gains is List && gains.length == eqBands.length
          ? [for (final g in gains) number(g, 0).clamp(-12, 12).toDouble()]
          : const [0, 0, 0, 0, 0, 0],
      autoplay: json['autoplay'] is bool ? json['autoplay']! as bool : true,
      volume: number(json['volume'], 100).clamp(0, 100).toDouble(),
      speed: number(json['speed'], 1).clamp(0.5, 2).toDouble(),
      podcastSpeed: number(json['podcast_speed'], 1).clamp(0.5, 3).toDouble(),
    );
  }
}

class PlaybackSettingsNotifier extends Notifier<PlaybackSettings> {
  static const _key = 'playback_settings';

  @override
  PlaybackSettings build() {
    final raw = ref.watch(prefsProvider).getString(_key);
    if (raw == null) return const PlaybackSettings();
    try {
      return PlaybackSettings.fromJson(jsonDecode(raw) as Map<String, Object?>);
    } on Object {
      return const PlaybackSettings();
    }
  }

  void update(PlaybackSettings Function(PlaybackSettings current) change) {
    state = change(state);
    ref.read(prefsProvider).setString(_key, jsonEncode(state.toJson()));
  }
}

final playbackSettingsProvider = NotifierProvider<PlaybackSettingsNotifier, PlaybackSettings>(
  PlaybackSettingsNotifier.new,
);

/// Recent searches, newest first (kept on this device only).
class RecentSearchesNotifier extends Notifier<List<String>> {
  static const _key = 'recent_searches';
  static const _max = 12;

  @override
  List<String> build() => ref.watch(prefsProvider).getStringList(_key) ?? const [];

  void add(String query) {
    final q = query.trim();
    if (q.isEmpty) return;
    _save([q, ...state.where((s) => s.toLowerCase() != q.toLowerCase())].take(_max).toList());
  }

  void remove(String query) => _save(state.where((s) => s != query).toList());

  void clear() => _save(const []);

  void _save(List<String> list) {
    state = list;
    ref.read(prefsProvider).setStringList(_key, list);
  }
}

final recentSearchesProvider = NotifierProvider<RecentSearchesNotifier, List<String>>(RecentSearchesNotifier.new);

/// Where each podcast episode was left off, in seconds, so it resumes there.
class EpisodePositionsNotifier extends Notifier<Map<String, int>> {
  static const _key = 'episode_positions';
  static const _max = 300;

  @override
  Map<String, int> build() {
    final raw = ref.watch(prefsProvider).getString(_key);
    if (raw == null) return const {};
    try {
      return {
        for (final e in (jsonDecode(raw) as Map<String, Object?>).entries)
          if (e.value is num) e.key: (e.value! as num).toInt(),
      };
    } on Object {
      return const {};
    }
  }

  void set(String trackId, int seconds) {
    if (state[trackId] == seconds) return;
    final map = {...state}..remove(trackId);
    map[trackId] = seconds; // re-insert so the newest is last
    while (map.length > _max) {
      map.remove(map.keys.first);
    }
    _save(map);
  }

  void clear(String trackId) {
    if (!state.containsKey(trackId)) return;
    _save({...state}..remove(trackId));
  }

  void _save(Map<String, int> map) {
    state = map;
    ref.read(prefsProvider).setString(_key, jsonEncode(map));
  }
}

final episodePositionsProvider = NotifierProvider<EpisodePositionsNotifier, Map<String, int>>(
  EpisodePositionsNotifier.new,
);
