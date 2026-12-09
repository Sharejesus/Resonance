import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:media_kit/media_kit.dart' show Media, Player;

import '../models/queue_state.dart';
import '../models/track.dart';
import '../services/api_client.dart';
import 'app_providers.dart';

class PlayerViewState {
  const PlayerViewState({
    this.queue = const QueueState(),
    this.playing = false,
    this.loading = false,
    this.sourcePlatform = '',
  });

  final QueueState queue;
  final bool playing;
  final bool loading;
  final String sourcePlatform;

  Track? get current => queue.current;

  PlayerViewState copyWith({QueueState? queue, bool? playing, bool? loading, String? sourcePlatform}) =>
      PlayerViewState(
        queue: queue ?? this.queue,
        playing: playing ?? this.playing,
        loading: loading ?? this.loading,
        sourcePlatform: sourcePlatform ?? this.sourcePlatform,
      );
}

class PlayerController extends Notifier<PlayerViewState> {
  late Player _player;
  final List<StreamSubscription<Object?>> _subs = [];

  /// Bumped on every track change so late results from an older request are ignored.
  int _generation = 0;
  String? _reportedTrackId;

  ApiClient get _api => ref.read(apiProvider);

  @override
  PlayerViewState build() {
    final handler = ref.watch(audioHandlerProvider);
    _player = handler.player;
    handler
      ..onSkipNext = next
      ..onSkipPrevious = previous;
    _subs
      ..add(_player.stream.playing.listen((playing) => state = state.copyWith(playing: playing)))
      ..add(_player.stream.completed.listen((completed) {
        if (completed) unawaited(_onCompleted());
      }));
    ref.onDispose(() {
      for (final sub in _subs) {
        unawaited(sub.cancel());
      }
      _subs.clear();
    });
    return const PlayerViewState();
  }

  // Public API --------------------------------------------------------------

  Future<void> playTracks(List<Track> tracks, {int start = 0}) async {
    if (tracks.isEmpty) return;
    _reportProgress(skippedByUser: true);
    state = state.copyWith(queue: state.queue.load(tracks, start.clamp(0, tracks.length - 1)));
    await _playCurrent();
  }

  Future<void> playTrack(Track track) => playTracks([track]);

  /// Plays an entry already in the queue without rebuilding (or reshuffling) it.
  Future<void> jumpTo(int index) async {
    if (index < 0 || index >= state.queue.tracks.length) return;
    _reportProgress(skippedByUser: true);
    state = state.copyWith(queue: state.queue.copyWith(index: index));
    await _playCurrent();
  }

  void playNext(Track track) {
    if (state.queue.isEmpty) {
      unawaited(playTrack(track));
      return;
    }
    state = state.copyWith(queue: state.queue.insertNext(track));
    _syncSessionControls();
  }

  void addToQueue(Track track) {
    if (state.queue.isEmpty) {
      unawaited(playTrack(track));
      return;
    }
    state = state.copyWith(queue: state.queue.append(track));
    _syncSessionControls();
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
    await _player.playOrPause();
  }

  Future<void> seek(Duration position) => _player.seek(position);

  Future<void> next() async {
    final target = state.queue.nextIndexOnSkip();
    _reportProgress(skippedByUser: true);
    if (target == null) {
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

  // Internals ---------------------------------------------------------------

  Future<void> _onCompleted() async {
    final finished = state.current;
    if (finished == null) return;
    _report(finished, completed: true, skipped: false, listened: _player.state.duration);
    final target = state.queue.nextIndexOnComplete();
    if (target == null) {
      state = state.copyWith(playing: false);
      return;
    }
    state = state.copyWith(queue: state.queue.copyWith(index: target));
    await _playCurrent();
  }

  Future<void> _playCurrent({int failures = 0}) async {
    final track = state.current;
    if (track == null) return;
    final generation = ++_generation;
    _reportedTrackId = null;
    state = state.copyWith(loading: true, sourcePlatform: '');
    final handler = ref.read(audioHandlerProvider);
    handler.setNowPlaying(_mediaItem(track), hasNext: state.queue.nextIndexOnSkip() != null);
    await _player.pause();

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

    await _player.open(Media(_api.streamUrl(track.id), httpHeaders: _api.authHeaders));
    if (generation != _generation) return;
    state = state.copyWith(loading: false, sourcePlatform: platform);
    _preloadNext();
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
  }

  void _reportProgress({required bool skippedByUser}) {
    final track = state.current;
    if (track == null) return;
    final position = _player.state.position;
    final duration = _player.state.duration > Duration.zero ? _player.state.duration : track.duration;
    final fraction = duration.inMilliseconds == 0 ? 0.0 : position.inMilliseconds / duration.inMilliseconds;
    if (position < const Duration(seconds: 2)) return; // never really started
    _report(track, completed: fraction >= 0.9, skipped: skippedByUser && fraction < 0.5, listened: position);
  }

  void _report(Track track, {required bool completed, required bool skipped, required Duration listened}) {
    if (_reportedTrackId == track.id) return;
    _reportedTrackId = track.id;
    unawaited(_api
        .recordPlay(track.id, completed: completed, skipped: skipped, listenedSeconds: listened.inMilliseconds / 1000)
        .then((_) {}, onError: (Object _) {}));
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
