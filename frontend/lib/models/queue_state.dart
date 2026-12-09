import 'dart:math';

import 'track.dart';

enum LoopMode { off, all, one }

/// Immutable play queue. All queue rules live here so they can be unit-tested
/// without an audio backend.
class QueueState {
  const QueueState({
    this.tracks = const [],
    this.index = -1,
    this.shuffle = false,
    this.repeat = LoopMode.off,
    this.unshuffled = const [],
  });

  final List<Track> tracks;
  final int index;
  final bool shuffle;
  final LoopMode repeat;

  /// Order to restore when shuffle is turned off.
  final List<Track> unshuffled;

  Track? get current => index >= 0 && index < tracks.length ? tracks[index] : null;

  bool get isEmpty => tracks.isEmpty;

  /// Episodes always play sequentially: no shuffle, no repeat.
  bool get podcastMode => current?.isEpisode ?? false;

  LoopMode get effectiveRepeat => podcastMode ? LoopMode.off : repeat;

  List<Track> get upNext => index + 1 < tracks.length ? tracks.sublist(index + 1) : const [];

  QueueState copyWith({List<Track>? tracks, int? index, bool? shuffle, LoopMode? repeat, List<Track>? unshuffled}) =>
      QueueState(
        tracks: tracks ?? this.tracks,
        index: index ?? this.index,
        shuffle: shuffle ?? this.shuffle,
        repeat: repeat ?? this.repeat,
        unshuffled: unshuffled ?? this.unshuffled,
      );

  QueueState load(List<Track> list, int start, {Random? random}) {
    final base = QueueState(tracks: List.unmodifiable(list), index: start, repeat: repeat);
    final startsWithEpisode = list.isNotEmpty && list[start].isEpisode;
    if (shuffle && !startsWithEpisode) return base._shuffled(random ?? Random());
    return base;
  }

  /// Index to play after the current track ends on its own, or null to stop.
  int? nextIndexOnComplete() {
    if (current == null) return null;
    if (effectiveRepeat == LoopMode.one) return index;
    return nextIndexOnSkip();
  }

  /// Index to play when the user presses next, or null if there is nothing after.
  int? nextIndexOnSkip() {
    if (current == null) return null;
    if (index + 1 < tracks.length) return index + 1;
    if (effectiveRepeat != LoopMode.off && tracks.isNotEmpty) return 0;
    return null;
  }

  int? previousIndex() {
    if (current == null) return null;
    if (index > 0) return index - 1;
    if (effectiveRepeat == LoopMode.all) return tracks.length - 1;
    return null;
  }

  QueueState toggleShuffle({Random? random}) {
    if (podcastMode) return this;
    if (shuffle) {
      final restored = unshuffled.isEmpty ? tracks : unshuffled;
      final cur = current;
      // Tracks queued while shuffled are kept, appended after the original order.
      final extra = tracks.where((t) => !restored.contains(t));
      final merged = List<Track>.unmodifiable([...restored.where(tracks.contains), ...extra]);
      return QueueState(
        tracks: merged,
        index: cur == null ? -1 : merged.indexOf(cur),
        repeat: repeat,
      );
    }
    return _shuffled(random ?? Random());
  }

  QueueState _shuffled(Random random) {
    final cur = current;
    final rest = [...tracks]..removeWhere((t) => t == cur);
    rest.shuffle(random);
    return QueueState(
      tracks: List.unmodifiable([?cur, ...rest]),
      index: cur == null ? -1 : 0,
      shuffle: true,
      repeat: repeat,
      unshuffled: tracks,
    );
  }

  QueueState cycleRepeat() {
    if (podcastMode) return this;
    final next = LoopMode.values[(repeat.index + 1) % LoopMode.values.length];
    return copyWith(repeat: next);
  }

  QueueState insertNext(Track track) {
    final list = [...tracks]..remove(track);
    final cur = current;
    final curIndex = cur == null ? -1 : list.indexOf(cur);
    list.insert(curIndex + 1, track);
    return copyWith(tracks: List.unmodifiable(list), index: curIndex < 0 ? 0 : curIndex);
  }

  QueueState append(Track track) {
    if (tracks.contains(track)) return this;
    return copyWith(tracks: List.unmodifiable([...tracks, track]), index: index < 0 ? 0 : index);
  }

  /// Removes the track at [at]. Removing the current track is the controller's job (it must skip).
  QueueState removeAt(int at) {
    if (at < 0 || at >= tracks.length || at == index) return this;
    final list = [...tracks]..removeAt(at);
    return copyWith(tracks: List.unmodifiable(list), index: at < index ? index - 1 : index);
  }

  /// Moves the track at [from] to [to], where [to] is the index after removal
  /// (ReorderableListView.onReorderItem semantics).
  QueueState reorder(int from, int to) {
    if (from < 0 || from >= tracks.length) return this;
    final list = [...tracks];
    final moved = list.removeAt(from);
    list.insert(to.clamp(0, list.length), moved);
    final cur = current;
    return copyWith(tracks: List.unmodifiable(list), index: cur == null ? index : list.indexOf(cur));
  }

  QueueState clearUpcoming() {
    if (current == null) return const QueueState();
    return copyWith(tracks: List.unmodifiable(tracks.sublist(0, index + 1)));
  }
}
