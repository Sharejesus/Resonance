import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/collections.dart';
import '../../providers/library_providers.dart';
import '../../providers/player_provider.dart';
import '../../widgets/common.dart';
import '../../widgets/track_tile.dart';
import '../browse/browse_screen.dart';

class ForYouScreen extends ConsumerWidget {
  const ForYouScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final recs = ref.watch(recommendationsProvider);
    return Scaffold(
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: () => ref.read(recommendationsProvider.notifier).refresh(),
          child: CustomScrollView(
            slivers: [
              SliverFillRemaining(
                hasScrollBody: false,
                child: AsyncView(
                  value: recs,
                  loadingLabel: 'Building your mix…',
                  onRetry: () => ref.read(recommendationsProvider.notifier).refresh(),
                  builder: (data) => _ForYouBody(recs: data),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ForYouBody extends ConsumerWidget {
  const _ForYouBody({required this.recs});

  final Recommendations recs;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final player = ref.read(playerProvider.notifier);
    final theme = Theme.of(context);
    final nothing = recs.mixed.isEmpty && recs.newEpisodes.isEmpty && recs.podcasts.isEmpty;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 8, 0),
          child: Row(
            children: [
              Expanded(child: Text('For You', style: theme.textTheme.headlineMedium)),
              IconButton(
                tooltip: 'Refresh mix',
                icon: const Icon(Icons.refresh),
                onPressed: () => ref.read(recommendationsProvider.notifier).refresh(),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Text(
            'Updated ${formatDate(recs.generatedAt.toLocal())} · built only from your listening on this device',
            style: theme.textTheme.bodySmall,
          ),
        ),
        if (nothing)
          const MessageView(
            icon: Icons.auto_awesome,
            message: 'Play a few songs and your personal mix will appear here.',
          ),
        if (recs.mixed.isNotEmpty) ...[
          SectionHeader(
            title: 'Your daily mix',
            action: FilledButton.tonalIcon(
              icon: const Icon(Icons.play_arrow),
              label: const Text('Play'),
              onPressed: () => player.playTracks(recs.mixed),
            ),
          ),
          TrackList(tracks: recs.mixed.take(10).toList()),
        ],
        if (recs.similar.isNotEmpty) ...[
          const SectionHeader(title: 'More of what you like'),
          Carousel(
            children: [
              for (var i = 0; i < recs.similar.length; i++)
                MediaCard(
                  title: recs.similar[i].title,
                  subtitle: recs.similar[i].artist,
                  artworkUrl: recs.similar[i].artworkUrl,
                  onTap: () => player.playTracks(recs.similar, start: i),
                ),
            ],
          ),
        ],
        if (recs.exploratory.isNotEmpty) ...[
          const SectionHeader(title: 'Something new'),
          Carousel(
            children: [
              for (var i = 0; i < recs.exploratory.length; i++)
                MediaCard(
                  title: recs.exploratory[i].title,
                  subtitle: recs.exploratory[i].artist,
                  artworkUrl: recs.exploratory[i].artworkUrl,
                  onTap: () => player.playTracks(recs.exploratory, start: i),
                ),
            ],
          ),
        ],
        if (recs.newEpisodes.isNotEmpty) ...[
          const SectionHeader(title: 'New from your podcasts'),
          for (final episode in recs.newEpisodes) TrackTile(track: episode, onTap: () => player.playTrack(episode)),
        ],
        if (recs.podcasts.isNotEmpty) ...[
          const SectionHeader(title: 'Podcasts you might like'),
          for (final podcast in recs.podcasts) PodcastTile(podcast: podcast),
        ],
        const SizedBox(height: 140),
      ],
    );
  }
}
