import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:resonance/models/collections.dart';
import 'package:resonance/models/track.dart';
import 'package:resonance/providers/app_providers.dart';
import 'package:resonance/providers/playback_settings.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('synced lyrics find the line being sung', () {
    final lyrics = Lyrics.fromJson({
      'found': true,
      'synced': [
        {'time': 1.0, 'text': 'one'},
        {'time': 5.5, 'text': 'two'},
        {'time': 9.0, 'text': 'three'},
      ],
    });
    expect(lyrics.isSynced, isTrue);
    expect(lyrics.lineAt(Duration.zero), -1);
    expect(lyrics.lineAt(const Duration(seconds: 1)), 0);
    expect(lyrics.lineAt(const Duration(milliseconds: 5499)), 0);
    expect(lyrics.lineAt(const Duration(seconds: 6)), 1);
    expect(lyrics.lineAt(const Duration(minutes: 3)), 2);
  });

  test('equalizer and loudness settings become one mpv filter chain', () {
    const off = PlaybackSettings(normalize: false);
    expect(off.audioFilter, '');
    const loud = PlaybackSettings();
    expect(loud.audioFilter, 'lavfi=[loudnorm=I=-14:TP=-1.5:LRA=11]');
    final bass = const PlaybackSettings(normalize: false, eqEnabled: true).copyWith(eqGains: eqPresets['Bass booster']);
    expect(bass.eqPresetName, 'Bass booster');
    expect(
      bass.audioFilter,
      'lavfi=[equalizer=f=60:t=q:w=1:g=6.0,equalizer=f=150:t=q:w=1:g=4.0,equalizer=f=400:t=q:w=1:g=1.0]',
    );
    // Presets only apply when the equalizer is on.
    expect(bass.copyWith(eqEnabled: false).audioFilter, '');
  });

  test('playback settings survive a restart, but a private session does not', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final first = ProviderContainer(overrides: [prefsProvider.overrideWithValue(prefs)]);
    first
        .read(playbackSettingsProvider.notifier)
        .update(
          (s) => s.copyWith(
            fadeSeconds: 6,
            privateSession: true,
            podcastSpeed: 1.5,
            eqEnabled: true,
            eqGains: eqPresets['Vocal'],
          ),
        );
    first.dispose();

    final second = ProviderContainer(overrides: [prefsProvider.overrideWithValue(prefs)]);
    final s = second.read(playbackSettingsProvider);
    expect(s.fadeSeconds, 6);
    expect(s.podcastSpeed, 1.5);
    expect(s.eqPresetName, 'Vocal');
    expect(s.privateSession, isFalse);
    second.dispose();
  });

  test('recent searches are de-duplicated, newest first, and capped', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final c = ProviderContainer(overrides: [prefsProvider.overrideWithValue(prefs)]);
    final recent = c.read(recentSearchesProvider.notifier);
    for (var i = 0; i < 20; i++) {
      recent.add('query $i');
    }
    recent.add('QUERY 5');
    expect(c.read(recentSearchesProvider).first, 'QUERY 5');
    expect(c.read(recentSearchesProvider).length, 12);
    expect(c.read(recentSearchesProvider).where((q) => q.toLowerCase() == 'query 5').length, 1);
    c.dispose();
  });

  test('episode positions are remembered and cleared when finished', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final c = ProviderContainer(overrides: [prefsProvider.overrideWithValue(prefs)]);
    c.read(episodePositionsProvider.notifier).set('ep:1', 754);
    expect(jsonDecode(prefs.getString('episode_positions')!), {'ep:1': 754});
    c.read(episodePositionsProvider.notifier).clear('ep:1');
    expect(c.read(episodePositionsProvider), isEmpty);
    c.dispose();
  });

  test('a track round-trips through JSON for the saved queue', () {
    final track = Track.fromJson({
      'id': 'yt:1',
      'kind': 'episode',
      'title': 'Ep 1',
      'podcast_name': 'Show',
      'duration': 61.5,
      'published_at': '2026-01-02T03:04:05.000',
      'liked': true,
      'code': 'RSN-ABCDE',
    });
    final again = Track.fromJson(track.toJson());
    expect(again.id, 'yt:1');
    expect(again.isEpisode, isTrue);
    expect(again.duration, const Duration(milliseconds: 61500));
    expect(again.publishedAt, DateTime.parse('2026-01-02T03:04:05.000'));
    expect(again.liked, isTrue);
    expect(again.code, 'RSN-ABCDE');
  });
}
