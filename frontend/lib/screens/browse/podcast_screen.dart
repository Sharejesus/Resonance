import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../providers/app_providers.dart';
import '../../providers/library_providers.dart';
import '../../providers/player_provider.dart';
import '../../widgets/collection_page.dart';
import '../../widgets/common.dart';
import '../../widgets/track_actions.dart';
import '../../widgets/track_tile.dart';

class PodcastScreen extends ConsumerWidget {
  const PodcastScreen({super.key, required this.podcastId});

  final String podcastId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final page = ref.watch(podcastProvider(podcastId));
    if (page case AsyncData(:final value)) {
      final podcast = value.podcast;
      final episodes = value.episodes; // newest first
      return CollectionPage(
        kind: 'Podcast',
        title: podcast.name,
        subtitle: [
          if (podcast.author.isNotEmpty) podcast.author,
          if (podcast.genre.isNotEmpty) podcast.genre,
          '${episodes.length} episodes',
        ].join(' • '),
        artworkUrl: podcast.artworkUrl,
        icon: Icons.podcasts,
        tracks: episodes,
        shuffle: false,
        actions: [
          Padding(
            padding: const EdgeInsets.only(left: 8),
            child: podcast.followed
                ? OutlinedButton(onPressed: () => _follow(context, ref, follow: false), child: const Text('Following'))
                : OutlinedButton(onPressed: () => _follow(context, ref, follow: true), child: const Text('Follow')),
          ),
        ],
        slivers: [
          const SliverToBoxAdapter(child: SectionHeader(title: 'All episodes')),
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            sliver: SliverList.builder(
              itemCount: episodes.length,
              itemBuilder: (_, i) => TrackTile(
                track: episodes[i],
                showArtwork: false,
                // Episodes play sequentially from the one tapped, going back in time.
                onTap: () => ref.read(playerProvider.notifier).playTracks(episodes, start: i),
              ),
            ),
          ),
        ],
      );
    }
    return Scaffold(
      appBar: AppBar(),
      body: AsyncView(
        value: page,
        loadingLabel: 'Loading episodes…',
        onRetry: () => ref.invalidate(podcastProvider(podcastId)),
        builder: (_) => const SizedBox(),
      ),
    );
  }

  Future<void> _follow(BuildContext context, WidgetRef ref, {required bool follow}) => runAction(context, () async {
    await ref.read(apiProvider).setFollow(podcastId, follow: follow);
    ref
      ..invalidate(podcastProvider(podcastId))
      ..invalidate(followedProvider);
  }, success: follow ? 'Added to Your Library' : 'Unfollowed');
}
