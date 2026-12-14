import 'dart:async';
import 'dart:convert';

import 'package:audio_service/audio_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart' show Media, NativePlayer, Player;

import '../models/queue_state.dart';
import '../models/track.dart';
import '../services/api_client.dart';
import 'app_providers.dart';
import 'playback_settings.dart';

/// Sleep timer: a time to stop at, or the end of the current track.
class SleepTimer {
  const SleepTimer({this.at, this.endOfTrack = false});

  final DateTime? at;
  final bool endOfTrack;
}

class PlayerViewState {
  const PlayerViewState({
    this.queue = const QueueState(),
    this.playing = false,
    this.loading = false,
    this.sourcePlatform = '',
    this.sleep,
    this.autoplayLoading = false,
    this.radioSeed,
  });

  final QueueState queue;
  final bool playing;
  final bool loading;
  final String sourcePlatform;
  final SleepTimer? sleep;

  /// Fetching similar songs because the queue ran out.
  final bool autoplayLoading;

  /// Set while playing a song radio: the song it started from.
  final Track? radioSeed;

  Track? get current => queue.current;

  PlayerViewState copyWith({
    QueueState? queue,
    bool? playing,
    bool? loading,
    String? sourcePlatform,
    SleepTimer? Function()? sleep,
    bool? autoplayLoading,
    Track? Function()? radioSeed,
  }) => PlayerViewState(
    queue: queue ?? this.queue,
    playing: playing ?? this.playing,
    loading: loading ?? this.loading,
    sourcePlatform: sourcePlatform ?? this.sourcePlatform,
    sleep: sleep == null ? this.sleep : sleep(),
    autoplayLoading: autoplayLoading ?? this.autoplayLoading,
    radioSeed: radioSeed == null ? this.radioSeed : radioSeed(),
  );
}

class PlayerController extends Notifier<PlayerViewState> {
  static const _sessionKey = 'last_session';

  late Player _player;
  final List<StreamSubscription<Object?>> _subs = [];

  /// Bumped on every track change so late results from an older request are ignored.
  int _generation = 0;
  String? _reportedTrackId;

  /// Restored from the last session but not opened yet: opened on the first Play.
  bool _needsOpen = false;
  Duration _resumeAt = Duration.zero;

  /// How far the current song really got, to tell a finished song from one that stopped early.
  Duration _heard = Duration.zero;

  /// The current song stopped early once and was reopened where it stopped.
  bool _reopened = false;

  /// Songs in a row that stopped early: after a few, playback stops instead of racing through the queue.
  int _earlyEnds = 0;

  /// 0..1 multiplier on the volume, used for fading between songs.
  double _fade = 1;
  Timer? _fadeIn;
  Timer? _sleepTimer;
  DateTime _lastSaved = DateTime.fromMillisecondsSinceEpoch(0);

  ApiClient get _api => ref.read(apiProvider);
  PlaybackSettings get _settings => ref.read(playbackSettingsProvider);

  @override
  PlayerViewState build() {
    final handler = ref.watch(audioHandlerProvider);
    _player = handler.player;
    handler
      ..onSkipNext = next
      ..onSkipPrevious = previous
      ..onPlay = resume;
    _subs
      ..add(
        _player.stream.playing.listen((playing) {
          state = state.copyWith(playing: playing);
          if (!playing) _saveSession(force: true);
        }),
      )
      ..add(
        _player.stream.completed.listen((completed) {
          if (completed) unawaited(_onCompleted());
        }),
      )
      ..add(_player.stream.position.listen(_onPosition));
    ref
      ..listen(playbackSettingsProvider, (prev, next) => _applySettings(prev, next))
      ..onDispose(() {
        for (final sub in _subs) {
          unawaited(sub.cancel());
        }
        _subs.clear();
        _fadeIn?.cancel();
        _sleepTimer?.cancel();
      });
    unawaited(_applySettings(null, _settings));
    return _restoreSession();
  }

  // Public API --------------------------------------------------------------

  Future<void> playTracks(List<Track> tracks, {int start = 0}) async {
    if (tracks.isEmpty) return;
    _reportProgress(skippedByUser: true);
    state = state.copyWith(queue: state.queue.load(tracks, start.clamp(0, tracks.length - 1)), radioSeed: () => null);
    await _playCurrent();
  }

  Future<void> playTrack(Track track) => playTracks([track]);

  /// Plays [seed] followed by songs like it ("Go to song radio").
  Future<void> startRadio(Track seed) async {
    await playTracks([seed]);
    state = state.copyWith(radioSeed: () => seed);
    try {
      final similar = await _api.radio(seed.id);
      if (state.current?.id != seed.id) return;
      for (final t in similar) {
        state = state.copyWith(queue: state.queue.append(t));
      }
      _syncSessionControls();
      _preloadNext();
    } on ApiException catch (error) {
      ref.read(messageProvider.notifier).show(error.message);
    }
  }

  /// Plays an entry already in the queue without rebuilding (or reshuffling) it.
  Future<void> jumpTo(int index) async {
    if (index < 0 || index >= state.queue.tracks.length) return;
    _reportProgress(skippedByUser: true);
    state = state.copyWith(queue: state.queue.copyWith(index: index));
    await _playCurrent();
  }

  /// Returns false when the song is the one playing right now (nothing to do).
  bool playNext(Track track) {
    if (state.queue.isEmpty) {
      unawaited(playTrack(track));
      return true;
    }
    final updated = state.queue.insertNext(track);
    if (identical(updated, state.queue)) return false;
    state = state.copyWith(queue: updated);
    _syncSessionControls();
    return true;
  }

  /// Returns false when the song (any copy of it) is already in the queue.
  bool addToQueue(Track track) {
    if (state.queue.isEmpty) {
      unawaited(playTrack(track));
      return true;
    }
    if (state.queue.hasSong(track)) return false;
    state = state.copyWith(queue: state.queue.append(track));
    _syncSessionControls();
    return true;
  }

  Future<void> removeAt(int index) async {
    if (index == state.queue.index) {
      await next();
      final idx = state.queue.tracks.indexWhere((t) => t == state.queue.tracks[index]);
      if (idx >= 0) state = state.copyWith(queue: state.queue.removeAt(idx));
      return;
    }
    state = state.copyWith(queue: state.queue.removeAt(index));
    _syncSessionControls();
  }

  void reorder(int from, int to) => state = state.copyWith(queue: state.queue.reorder(from, to));

  void clearUpcoming() {
    state = state.copyWith(queue: state.queue.clearUpcoming());
    _syncSessionControls();
  }

  void toggleShuffle() {
    if (state.queue.podcastMode) {
      ref.read(messageProvider.notifier).show('Episodes play in order; shuffle is off for podcasts.');
      return;
    }
    state = state.copyWith(queue: state.queue.toggleShuffle());
    _syncSessionControls();
  }

  void cycleRepeat() {
    if (state.queue.podcastMode) {
      ref.read(messageProvider.notifier).show('Repeat is off for podcast episodes.');
      return;
    }
    state = state.copyWith(queue: state.queue.cycleRepeat());
    _syncSessionControls();
  }

  Future<void> togglePlay() async {
    if (state.current == null) return;
    if (_needsOpen) {
      await _playCurrent(startAt: _resumeAt);
      return;
    }
    await _player.playOrPause();
  }

  /// Plays (never pauses), e.g. from a headset or the lock screen.
  Future<void> resume() async {
    if (state.current == null) return;
    if (_needsOpen) {
      await _playCurrent(startAt: _resumeAt);
      return;
    }
    await _player.play();
  }

  Future<void> seek(Duration position) async {
    if (_needsOpen) {
      _resumeAt = position;
      return;
    }
    await _player.seek(position);
  }

  Future<void> seekBy(Duration offset) async {
    final target = _player.state.position + offset;
    await seek(target < Duration.zero ? Duration.zero : target);
  }

  Future<void> next() async {
    final target = state.queue.nextIndexOnSkip();
    _reportProgress(skippedByUser: true);
    if (target == null) {
      if (await _continueWithAutoplay()) return;
      await _player.pause();
      await _player.seek(Duration.zero);
      return;
    }
    state = state.copyWith(queue: state.queue.copyWith(index: target));
    await _playCurrent();
  }

  Future<void> previous() async {
    if (_player.state.position > const Duration(seconds: 3)) {
      await _player.seek(Duration.zero);
      return;
    }
    final target = state.queue.previousIndex();
    if (target == null) {
      await _player.seek(Duration.zero);
      return;
    }
    _reportProgress(skippedByUser: true);
    state = state.copyWith(queue: state.queue.copyWith(index: target));
    await _playCurrent();
  }

  /// Keeps list entries (liked/downloaded flags) fresh after an action elsewhere.
  void replaceTrack(Track updated) {
    final tracks = state.queue.tracks;
    final i = tracks.indexOf(updated);
    if (i < 0) return;
    final list = [...tracks]..[i] = updated;
    state = state.copyWith(queue: state.queue.copyWith(tracks: List.unmodifiable(list)));
  }

  void setVolume(double volume) =>
      ref.read(playbackSettingsProvider.notifier).update((s) => s.copyWith(volume: volume.clamp(0, 100)));

  void setSpeed(double speed) {
    final podcast = state.current?.isEpisode ?? false;
    ref
        .read(playbackSettingsProvider.notifier)
        .update((s) => podcast ? s.copyWith(podcastSpeed: speed) : s.copyWith(speed: speed));
  }

  double get currentSpeed => (state.current?.isEpisode ?? false) ? _settings.podcastSpeed : _settings.speed;

  /// [minutes] null cancels the timer; 0 stops at the end of the current track.
  void setSleepTimer(int? minutes) {
    _sleepTimer?.cancel();
    if (minutes == null) {
      state = state.copyWith(sleep: () => null);
      return;
    }
    if (minutes == 0) {
      state = state.copyWith(sleep: () => const SleepTimer(endOfTrack: true));
      return;
    }
    final at = DateTime.now().add(Duration(minutes: minutes));
    state = state.copyWith(sleep: () => SleepTimer(at: at));
    _sleepTimer = Timer(Duration(minutes: minutes), _sleepNow);
  }

  // Internals ---------------------------------------------------------------

  Future<void> _sleepNow() async {
    _sleepTimer?.cancel();
    state = state.copyWith(sleep: () => null);
    // Fade out over a few seconds rather than cutting off.
    for (var i = 10; i >= 0; i--) {
      _fade = i / 10;
      await _applyVolume();
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
    await _player.pause();
    _fade = 1;
    await _applyVolume();
    ref.read(messageProvider.notifier).show('Sleep timer: playback paused.');
  }

  Future<void> _onCompleted() async {
    final finished = state.current;
    if (finished == null) return;
    if (await _endedEarly(finished)) return;
    _earlyEnds = 0;
    _report(finished, completed: true, skipped: false, listened: _player.state.duration);
    if (finished.isEpisode) ref.read(episodePositionsProvider.notifier).clear(finished.id);
    if (state.sleep?.endOfTrack ?? false) {
      state = state.copyWith(sleep: () => null, playing: false);
      ref.read(messageProvider.notifier).show('Sleep timer: stopped at the end of the track.');
      return;
    }
    final target = state.queue.nextIndexOnComplete();
    if (target == null) {
      if (await _continueWithAutoplay()) return;
      state = state.copyWith(playing: false);
      return;
    }
    state = state.copyWith(queue: state.queue.copyWith(index: target));
    await _playCurrent();
  }

  /// A song can "end" long before its length when the connection drops or the sound output fails.
  /// Rather than jumping to the next song (and counting this one as played), reopen it once where
  /// it stopped; if it stops again, say so and move on, and stop after several songs in a row.
  /// Returns whether the early end was handled.
  Future<bool> _endedEarly(Track track) async {
    final reported = _player.state.duration;
    final duration = reported > Duration.zero ? reported : track.duration;
    final heard = _heard;
    if (duration < const Duration(seconds: 30) || heard >= duration - const Duration(seconds: 15)) return false;
    if (!_reopened && heard > const Duration(seconds: 2)) {
      await _playCurrent(startAt: heard, reopening: true);
      return true;
    }
    if (heard > const Duration(seconds: 2)) _report(track, completed: false, skipped: false, listened: heard);
    final messages = ref.read(messageProvider.notifier);
    if (++_earlyEnds >= 3) {
      _earlyEnds = 0;
      _needsOpen = true;
      _resumeAt = Duration.zero;
      state = state.copyWith(playing: false, loading: false);
      messages.show('Songs keep stopping early. Check your internet connection and sound output, then press Play.');
      return true;
    }
    final target = state.queue.nextIndexOnSkip();
    messages.show(
      target == null
          ? "${track.title} stopped playing early."
          : "${track.title} stopped playing early, so it was skipped.",
    );
    if (target == null || target == state.queue.index) {
      _needsOpen = true;
      _resumeAt = heard;
      state = state.copyWith(playing: false, loading: false);
      return true;
    }
    state = state.copyWith(queue: state.queue.copyWith(index: target));
    await _playCurrent();
    return true;
  }

  /// When the queue runs out, keep going with songs like the last one.
  Future<bool> _continueWithAutoplay() async {
    final last = state.current;
    if (last == null || last.isEpisode || !_settings.autoplay || state.autoplayLoading) return false;
    state = state.copyWith(autoplayLoading: true);
    try {
      // The latest queued songs: the backend also skips other copies of them.
      final queued = state.queue.tracks.map((t) => t.id).toList();
      final similar = await _api.radio(
        last.id,
        limit: 20,
        exclude: queued.length > 200 ? queued.sublist(queued.length - 200) : queued,
      );
      final fresh = similar.where((t) => !state.queue.hasSong(t)).toList();
      if (fresh.isEmpty) return false;
      var queue = state.queue;
      for (final t in fresh) {
        queue = queue.append(t);
      }
      state = state.copyWith(queue: queue.copyWith(index: state.queue.index + 1));
      await _playCurrent();
      return true;
    } on ApiException {
      return false;
    } finally {
      state = state.copyWith(autoplayLoading: false);
    }
  }

  Future<void> _playCurrent({int failures = 0, Duration startAt = Duration.zero, bool reopening = false}) async {
    final track = state.current;
    if (track == null) return;
    _needsOpen = false;
    _heard = startAt;
    _reopened = reopening;
    final generation = ++_generation;
    _reportedTrackId = null;
    state = state.copyWith(loading: true, sourcePlatform: '');
    final handler = ref.read(audioHandlerProvider);
    handler.setNowPlaying(_mediaItem(track), hasNext: state.queue.nextIndexOnSkip() != null);
    await _player.pause();
    _saveSession(force: true);

    String platform;
    try {
      platform = await _api.prepare(track.id);
    } on ApiException catch (error) {
      if (generation != _generation) return;
      ref.read(messageProvider.notifier).show('${track.title}: ${error.message}');
      // One unavailable track must not stop the whole queue.
      final target = state.queue.nextIndexOnSkip();
      if (target != null && target != state.queue.index && failures < state.queue.tracks.length) {
        state = state.copyWith(queue: state.queue.copyWith(index: target));
        await _playCurrent(failures: failures + 1);
      } else {
        state = state.copyWith(loading: false, playing: false);
      }
      return;
    }
    if (generation != _generation) return;

    // Episodes pick up where they were left.
    var resume = startAt;
    if (resume == Duration.zero && track.isEpisode) {
      final saved = ref.read(episodePositionsProvider)[track.id] ?? 0;
      if (saved > 10) resume = Duration(seconds: saved);
    }

    final fading = _settings.fadeSeconds > 0 && !track.isEpisode;
    _fade = fading ? 0 : 1;
    await _applyVolume();
    await _player.setRate(track.isEpisode ? _settings.podcastSpeed : _settings.speed);
    await _player.open(Media(_api.streamUrl(track.id), httpHeaders: _api.authHeaders), play: resume == Duration.zero);
    if (resume > Duration.zero) {
      await _waitForDuration();
      await _player.seek(resume);
      await _player.play();
    }
    if (generation != _generation) return;
    state = state.copyWith(loading: false, sourcePlatform: platform);
    if (fading) _startFadeIn(generation);
    _preloadNext();
  }

  Future<void> _waitForDuration() async {
    if (_player.state.duration > Duration.zero) return;
    try {
      await _player.stream.duration.firstWhere((d) => d > Duration.zero).timeout(const Duration(seconds: 15));
    } on Object {
      // Unknown length (a live stream): seeking may not work, play from the start.
    }
  }

  void _startFadeIn(int generation) {
    _fadeIn?.cancel();
    final steps = _settings.fadeSeconds * 10;
    var step = 0;
    _fadeIn = Timer.periodic(const Duration(milliseconds: 100), (timer) {
      if (generation != _generation || ++step >= steps) {
        timer.cancel();
        _fade = 1;
      } else {
        _fade = step / steps;
      }
      unawaited(_applyVolume());
    });
  }

  void _onPosition(Duration position) {
    final track = state.current;
    if (track == null) return;
    if (!state.loading && position > _heard) _heard = position;
    if (position > const Duration(seconds: 30)) _earlyEnds = 0;
    // Fade out the last few seconds of a song.
    final fadeSeconds = _settings.fadeSeconds;
    final duration = _player.state.duration;
    if (fadeSeconds > 0 && !track.isEpisode && duration > Duration.zero && (_fadeIn == null || !_fadeIn!.isActive)) {
      final remaining = (duration - position).inMilliseconds / 1000;
      final factor = remaining >= fadeSeconds ? 1.0 : (remaining / fadeSeconds).clamp(0.0, 1.0);
      if ((factor - _fade).abs() > 0.02) {
        _fade = factor;
        unawaited(_applyVolume());
      }
    }
    if (track.isEpisode && position.inSeconds > 0 && position.inSeconds % 5 == 0) {
      ref.read(episodePositionsProvider.notifier).set(track.id, position.inSeconds);
    }
    _saveSession();
  }

  Future<void> _applyVolume() => _player.setVolume(_settings.volume * _fade);

  Future<void> _applySettings(PlaybackSettings? prev, PlaybackSettings next) async {
    if (prev == null || prev.volume != next.volume) await _applyVolume();
    final track = state.current;
    final speed = (track?.isEpisode ?? false) ? next.podcastSpeed : next.speed;
    final prevSpeed = (track?.isEpisode ?? false) ? prev?.podcastSpeed : prev?.speed;
    if (prevSpeed != speed) await _player.setRate(speed);
    if (prev == null || prev.audioFilter != next.audioFilter) {
      final platform = _player.platform;
      // Equalizer and loudness levelling run as mpv audio filters.
      if (platform is NativePlayer) {
        try {
          await platform.setProperty('af', next.audioFilter);
        } on Object {
          // An audio filter must never stop playback.
        }
      }
    }
  }

  void _preloadNext() {
    final nextIndex = state.queue.nextIndexOnSkip();
    if (nextIndex == null || nextIndex == state.queue.index) return;
    final upcoming = state.queue.tracks[nextIndex];
    // Resolving ahead means the next track starts without the yt-dlp lookup delay.
    unawaited(_api.prepare(upcoming.id).then((_) {}, onError: (Object _) {}));
  }

  void _syncSessionControls() {
    final track = state.current;
    if (track == null) return;
    ref.read(audioHandlerProvider).setNowPlaying(_mediaItem(track), hasNext: state.queue.nextIndexOnSkip() != null);
    _saveSession(force: true);
  }

  void _reportProgress({required bool skippedByUser}) {
    final track = state.current;
    if (track == null || _needsOpen) return;
    final position = _player.state.position;
    final duration = _player.state.duration > Duration.zero ? _player.state.duration : track.duration;
    final fraction = duration.inMilliseconds == 0 ? 0.0 : position.inMilliseconds / duration.inMilliseconds;
    if (position < const Duration(seconds: 2)) return; // never really started
    if (track.isEpisode) ref.read(episodePositionsProvider.notifier).set(track.id, position.inSeconds);
    _report(track, completed: fraction >= 0.9, skipped: skippedByUser && fraction < 0.5, listened: position);
  }

  void _report(Track track, {required bool completed, required bool skipped, required Duration listened}) {
    if (_reportedTrackId == track.id) return;
    _reportedTrackId = track.id;
    // A private session leaves no trace in history, stats or recommendations.
    if (_settings.privateSession) return;
    unawaited(
      _api
          .recordPlay(track.id, completed: completed, skipped: skipped, listenedSeconds: listened.inMilliseconds / 1000)
          .then((_) {}, onError: (Object _) {}),
    );
  }

  // Last session ------------------------------------------------------------

  void _saveSession({bool force = false}) {
    final now = DateTime.now();
    if (!force && now.difference(_lastSaved) < const Duration(seconds: 10)) return;
    _lastSaved = now;
    final queue = state.queue;
    final prefs = ref.read(prefsProvider);
    if (queue.isEmpty) {
      unawaited(prefs.remove(_sessionKey));
      return;
    }
    // Keep the saved queue small: a little history and what's coming up.
    final from = (queue.index - 20).clamp(0, queue.tracks.length);
    final to = (queue.index + 200).clamp(0, queue.tracks.length);
    unawaited(
      prefs.setString(
        _sessionKey,
        jsonEncode({
          'tracks': [for (final t in queue.tracks.sublist(from, to)) t.toJson()],
          'index': queue.index - from,
          'shuffle': queue.shuffle,
          'repeat': queue.repeat.index,
          'position': _needsOpen ? _resumeAt.inSeconds : _player.state.position.inSeconds,
        }),
      ),
    );
  }

  PlayerViewState _restoreSession() {
    final raw = ref.read(prefsProvider).getString(_sessionKey);
    if (raw == null) return const PlayerViewState();
    try {
      final json = jsonDecode(raw) as Map<String, Object?>;
      final tracks = listOf(json['tracks'], Track.fromJson);
      final index = (json['index'] as num? ?? 0).toInt();
      if (tracks.isEmpty || index < 0 || index >= tracks.length) return const PlayerViewState();
      _needsOpen = true;
      _resumeAt = Duration(seconds: (json['position'] as num? ?? 0).toInt());
      final repeat = (json['repeat'] as num? ?? 0).toInt();
      return PlayerViewState(
        queue: QueueState(
          tracks: List.unmodifiable(tracks),
          index: index,
          shuffle: json['shuffle'] == true,
          repeat: LoopMode.values[repeat.clamp(0, LoopMode.values.length - 1)],
        ),
      );
    } on Object {
      return const PlayerViewState();
    }
  }

  MediaItem _mediaItem(Track track) => MediaItem(
    id: track.id,
    title: track.title,
    artist: track.subtitle,
    album: track.isEpisode ? track.podcastName : track.album,
    duration: track.duration > Duration.zero ? track.duration : null,
    artUri: track.artworkUrl.isEmpty ? null : Uri.tryParse(track.artworkUrl),
  );
}

final playerProvider = NotifierProvider<PlayerController, PlayerViewState>(PlayerController.new);

final positionProvider = StreamProvider<Duration>((ref) => ref.watch(audioHandlerProvider).player.stream.position);

final durationProvider = StreamProvider<Duration>((ref) => ref.watch(audioHandlerProvider).player.stream.duration);

/// The current song's position for the progress bar: zero while the next song is loading, so the
/// previous song's position never shows under the new title.
final shownPositionProvider = Provider<Duration>((ref) {
  if (ref.watch(playerProvider.select((s) => s.loading))) return Duration.zero;
  return ref.watch(positionProvider).value ?? Duration.zero;
});

/// The current song's length for the progress bar. The player still reports the previous song's
/// length while the next one loads, so the song's own length is used until it has opened.
final shownDurationProvider = Provider<Duration>((ref) {
  final (known, loading) = ref.watch(playerProvider.select((s) => (s.current?.duration ?? Duration.zero, s.loading)));
  final reported = ref.watch(durationProvider).value ?? Duration.zero;
  return !loading && reported > Duration.zero ? reported : known;
});

final volumeProvider = Provider<double>((ref) => ref.watch(playbackSettingsProvider.select((s) => s.volume)));
