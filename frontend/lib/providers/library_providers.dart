import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/collections.dart';
import '../models/track.dart';
import 'app_providers.dart';

final homeProvider = FutureProvider.autoDispose<HomeFeed>((ref) => ref.watch(apiProvider).home());

final searchProvider = FutureProvider.autoDispose.family<SearchResults, String>((ref, query) async {
  if (query.isEmpty) return const SearchResults(query: '');
  return ref.watch(apiProvider).search(query);
});

final trendingProvider = FutureProvider<List<Track>>((ref) => ref.watch(apiProvider).trending());

final artistProvider = FutureProvider.autoDispose.family<ArtistPage, String>(
  (ref, name) => ref.watch(apiProvider).artist(name),
);

final albumProvider = FutureProvider.autoDispose.family<AlbumPage, String>(
  (ref, id) => ref.watch(apiProvider).album(id),
);

final podcastProvider = FutureProvider.autoDispose.family<PodcastPage, String>(
  (ref, id) => ref.watch(apiProvider).podcast(id),
);

final playlistsProvider = FutureProvider<List<PlaylistSummary>>((ref) => ref.watch(apiProvider).playlists());

final playlistProvider = FutureProvider.autoDispose.family<Playlist, String>(
  (ref, name) => ref.watch(apiProvider).playlist(name),
);

final likedProvider = FutureProvider<List<Track>>((ref) => ref.watch(apiProvider).liked());

final followedProvider = FutureProvider<List<Podcast>>((ref) => ref.watch(apiProvider).followedPodcasts());

final storageProvider = FutureProvider.autoDispose<StorageUsage>((ref) => ref.watch(apiProvider).storage());

final serverSettingsProvider = FutureProvider.autoDispose<ServerSettings>((ref) => ref.watch(apiProvider).settings());

/// Download list; polls while anything is still in progress.
final downloadsProvider = FutureProvider.autoDispose<List<DownloadItem>>((ref) async {
  final items = await ref.watch(apiProvider).downloads();
  if (items.any((d) => d.active)) {
    final timer = Timer(const Duration(seconds: 2), ref.invalidateSelf);
    ref.onDispose(timer.cancel);
  }
  return items;
});

class RecommendationsNotifier extends AsyncNotifier<Recommendations> {
  @override
  Future<Recommendations> build() => ref.watch(apiProvider).recommendations();

  Future<void> refresh() async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(() => ref.read(apiProvider).recommendations(refresh: true));
  }

  void dropTrack(String trackId) {
    final current = state.value;
    if (current == null) return;
    List<Track> without(List<Track> list) => list.where((t) => t.id != trackId).toList();
    state = AsyncData(
      Recommendations(
        generatedAt: current.generatedAt,
        mixed: without(current.mixed),
        similar: without(current.similar),
        exploratory: without(current.exploratory),
        newEpisodes: without(current.newEpisodes),
        podcasts: current.podcasts,
      ),
    );
  }
}

final recommendationsProvider = AsyncNotifierProvider<RecommendationsNotifier, Recommendations>(
  RecommendationsNotifier.new,
);

/// Refreshes every list that shows per-track flags after a like/download/playlist change.
void refreshTrackLists(WidgetRef ref) {
  ref
    ..invalidate(likedProvider)
    ..invalidate(playlistsProvider)
    ..invalidate(downloadsProvider)
    ..invalidate(homeProvider);
}

final historyProvider = FutureProvider.autoDispose<List<Track>>((ref) => ref.watch(apiProvider).history(limit: 100));

/// Listening stats for the last N days (0 = all time).
final statsProvider = FutureProvider.autoDispose.family<ListeningStats, int>(
  (ref, days) => ref.watch(apiProvider).stats(days: days),
);

/// Lyrics are fetched once per track and kept for the session.
final lyricsProvider = FutureProvider.family<Lyrics, String>((ref, trackId) => ref.watch(apiProvider).lyrics(trackId));
