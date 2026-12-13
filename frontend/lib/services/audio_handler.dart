import 'dart:async';

import 'package:audio_service/audio_service.dart';
import 'package:media_kit/media_kit.dart';

/// Bridges the media_kit [Player] to the OS media session (lock screen, notification,
/// headset buttons) through audio_service. Queue logic lives in the player controller;
/// this class only forwards transport commands to it.
class ResonanceAudioHandler extends BaseAudioHandler with SeekHandler {
  ResonanceAudioHandler() : player = Player(configuration: const PlayerConfiguration(title: 'Resonance')) {
    _subscriptions.addAll([
      player.stream.playing.listen((_) => _broadcast()),
      player.stream.buffering.listen((_) => _broadcast()),
      player.stream.completed.listen((_) => _broadcast()),
      player.stream.duration.listen((duration) {
        final item = mediaItem.value;
        if (item != null && duration > Duration.zero && item.duration != duration) {
          mediaItem.add(item.copyWith(duration: duration));
        }
      }),
    ]);
  }

  final Player player;
  final List<StreamSubscription<Object?>> _subscriptions = [];

  Future<void> Function()? onSkipNext;
  Future<void> Function()? onSkipPrevious;
  Future<void> Function()? onPlay;
  bool canSkipNext = false;

  void _broadcast() {
    final playing = player.state.playing;
    playbackState.add(
      playbackState.value.copyWith(
        controls: [
          MediaControl.skipToPrevious,
          if (playing) MediaControl.pause else MediaControl.play,
          if (canSkipNext) MediaControl.skipToNext,
        ],
        systemActions: const {MediaAction.seek, MediaAction.seekForward, MediaAction.seekBackward},
        androidCompactActionIndices: canSkipNext ? const [0, 1, 2] : const [0, 1],
        processingState: player.state.buffering
            ? AudioProcessingState.buffering
            : player.state.completed
            ? AudioProcessingState.completed
            : AudioProcessingState.ready,
        playing: playing,
        updatePosition: player.state.position,
        bufferedPosition: player.state.buffer,
        speed: player.state.rate,
      ),
    );
  }

  void setNowPlaying(MediaItem item, {required bool hasNext}) {
    canSkipNext = hasNext;
    mediaItem.add(item);
    _broadcast();
  }

  @override
  Future<void> play() => onPlay?.call() ?? player.play();

  @override
  Future<void> pause() => player.pause();

  @override
  Future<void> seek(Duration position) async {
    await player.seek(position);
    _broadcast();
  }

  @override
  Future<void> skipToNext() async => onSkipNext?.call();

  @override
  Future<void> skipToPrevious() async => onSkipPrevious?.call();

  @override
  Future<void> stop() async {
    await player.stop();
    await super.stop();
  }

  Future<void> dispose() async {
    for (final sub in _subscriptions) {
      await sub.cancel();
    }
    await player.dispose();
  }
}

/// Registers the handler with the OS media session where audio_service supports it
/// (Android, iOS, macOS, web). Elsewhere playback still works, just without OS controls.
Future<ResonanceAudioHandler> initAudioHandler() async {
  try {
    return await AudioService.init(
      builder: ResonanceAudioHandler.new,
      config: const AudioServiceConfig(
        androidNotificationChannelId: 'app.resonance.playback',
        androidNotificationChannelName: 'Playback',
        androidNotificationOngoing: true,
        androidStopForegroundOnPause: true,
      ),
    );
  } on Object {
    return ResonanceAudioHandler();
  }
}
