import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:resonance/models/queue_state.dart';
import 'package:resonance/models/track.dart';

Track song(String id) => Track(id: id, kind: TrackKind.song, title: id);
Track episode(String id) => Track(id: id, kind: TrackKind.episode, title: id);

void main() {
  final songs = [
    for (final id in ['a', 'b', 'c', 'd']) song(id),
  ];

  test('next/previous respect repeat modes', () {
    var q = const QueueState().load(songs, 3);
    expect(q.nextIndexOnSkip(), isNull);
    expect(q.nextIndexOnComplete(), isNull);

    q = q.cycleRepeat(); // all
    expect(q.repeat, LoopMode.all);
    expect(q.nextIndexOnSkip(), 0);

    q = q.cycleRepeat(); // one
    expect(q.nextIndexOnComplete(), 3, reason: 'repeat-one replays when a track ends');
    expect(q.nextIndexOnSkip(), 0, reason: 'pressing next still moves on');

    q = q.copyWith(index: 0, repeat: LoopMode.all);
    expect(q.previousIndex(), 3);
  });

  test('shuffle keeps current first and restores original order', () {
    final q = const QueueState().load(songs, 2);
    final shuffled = q.toggleShuffle(random: Random(1));
    expect(shuffled.shuffle, isTrue);
    expect(shuffled.current, song('c'));
    expect(shuffled.index, 0);
    expect(shuffled.tracks.toSet(), songs.toSet());

    final restored = shuffled.append(song('e')).toggleShuffle();
    expect(restored.shuffle, isFalse);
    expect(restored.tracks.map((t) => t.id), ['a', 'b', 'c', 'd', 'e']);
    expect(restored.current, song('c'));
  });

  test('podcast episodes ignore shuffle and repeat', () {
    final eps = [episode('e1'), episode('e2')];
    final q = const QueueState(repeat: LoopMode.all, shuffle: true).load(eps, 1);
    expect(q.shuffle, isFalse, reason: 'episodes load in order even when shuffle was on');
    expect(q.podcastMode, isTrue);
    expect(q.effectiveRepeat, LoopMode.off);
    expect(q.nextIndexOnComplete(), isNull);
    expect(q.toggleShuffle(), same(q));
    expect(q.cycleRepeat(), same(q));
  });

  test('queue editing keeps the current track playing', () {
    var q = const QueueState().load(songs, 1); // b playing
    q = q.insertNext(song('x'));
    expect(q.tracks.map((t) => t.id), ['a', 'b', 'x', 'c', 'd']);
    expect(q.current, song('b'));

    q = q.insertNext(song('d')); // moving an existing track, not duplicating it
    expect(q.tracks.map((t) => t.id), ['a', 'b', 'd', 'x', 'c']);

    q = q.removeAt(0);
    expect(q.current, song('b'));
    expect(q.index, 0);

    q = q.reorder(3, 0); // c to the front
    expect(q.tracks.map((t) => t.id), ['c', 'b', 'd', 'x']);
    expect(q.current, song('b'));

    q = q.clearUpcoming();
    expect(q.tracks.map((t) => t.id), ['c', 'b']);
    expect(q.upNext, isEmpty);

    expect(q.removeAt(q.index), same(q), reason: 'the controller handles removing the current track');
  });

  group('copies of one song (catalog + video) count once', () {
    Track copy(String id, String key) => Track(id: id, kind: TrackKind.song, title: id, songKey: key);
    final catalog = copy('dz:1', 'daftpunk:instantcrush');
    final video = copy('yt:1', 'daftpunk:instantcrush');
    final other = copy('dz:2', 'daftpunk:getlucky');

    test('loading a list keeps one copy, the one tapped', () {
      final q = const QueueState().load([catalog, other, video], 2);
      expect(q.tracks, [video, other]);
      expect(q.current, video);
    });

    test('add to queue skips a song already queued', () {
      final q = const QueueState().load([catalog, other], 0);
      expect(q.hasSong(video), isTrue);
      expect(q.append(video), same(q));
      expect(q.append(copy('dz:3', 'x:y')).tracks, hasLength(3));
    });

    test('play next moves a queued copy instead of adding it twice', () {
      final third = copy('dz:3', 'daftpunk:veridisquo');
      final q = const QueueState().load([other, third, catalog], 0).insertNext(video);
      expect(q.tracks, [other, video, third]);
      expect(q.current, other);
      expect(q.insertNext(copy('yt:2', 'daftpunk:getlucky')), same(q), reason: 'already playing');
    });

    test('tracks saved without a key fall back to their id', () {
      expect(song('a').songKey, 'id:a');
      expect(Track.fromJson(catalog.toJson()).songKey, catalog.songKey);
    });
  });
}
