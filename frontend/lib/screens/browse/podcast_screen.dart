import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../providers/app_providers.dart';
import '../../providers/library_providers.dart';
import '../../providers/player_provider.dart';
import '../../widgets/common.dart';
import '../../widgets/track_actions.dart';
import '../../widgets/track_tile.dart';

class PodcastScreen extends ConsumerWidget {
  const PodcastScreen({super.key, required this.podcastId});

  final String podcastId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final page = ref.watch(podcastProvider(podcastId));
    return Scaffold(
      appBar: AppBar(),
      body: AsyncView(
        value: page,
        loadingLabel: 'Loading episodes…',
        onRetry: () => ref.invalidate(podcastProvider(podcastId)),
        builder: (data) {
          final podcast = data.podcast;
          final episodes = data.episodes; // newest first
          return ListView.builder(
            itemCount: episodes.length + 1,
            itemBuilder: (context, i) {
              if (i == 0) {
                return Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Artwork(url: podcast.artworkUrl, size: 120, radius: 8, icon: Icons.podcasts),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(podcast.name, style: Theme.of(context).textTheme.titleLarge),
                        if (podcast.author.isNotEmpty) Text(podcast.author),
                        Text([if (podcast.genre.isNotEmpty) podcast.genre, '${episodes.length} episodes'].join(' · '),
                            style: Theme.of(context).textTheme.bodySmall),
                        const SizedBox(height: 8),
                        Wrap(spacing: 8, children: [
                          podcast.followed
                              ? OutlinedButton(
                                  onPressed: () => _follow(context, ref, follow: false),
                                  child: const Text('Following'),
                                )
                              : FilledButton(
                                  onPressed: () => _follow(context, ref, follow: true),
                                  child: const Text('Follow'),
                                ),
                          if (episodes.isNotEmpty)
                            IconButton.filledTonal(
                              tooltip: 'Play latest',
                              icon: const Icon(Icons.play_arrow),
                              onPressed: () => ref.read(playerProvider.notifier).playTracks(episodes),
                            ),
                        ]),
                      ]),
                    ),
                  ]),
                );
              }
              final index = i - 1;
              return TrackTile(
                track: episodes[index],
                showArtwork: false,
                // Episodes play sequentially from the one tapped, going back in time.
                onTap: () => ref.read(playerProvider.notifier).playTracks(episodes, start: index),
              );
            },
          );
        },
      ),
    );
  }

  Future<void> _follow(BuildContext context, WidgetRef ref, {required bool follow}) => runAction(context, () async {
        await ref.read(apiProvider).setFollow(podcastId, follow: follow);
        ref
          ..invalidate(podcastProvider(podcastId))
          ..invalidate(followedProvider);
      }, success: follow ? 'Pinned to your Library' : 'Unfollowed');
}
