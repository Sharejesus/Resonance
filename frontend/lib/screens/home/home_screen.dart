import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/collections.dart';
import '../../providers/app_providers.dart';
import '../../providers/library_providers.dart';
import '../../providers/player_provider.dart';
import '../../widgets/common.dart';
import '../../widgets/global_search_bar.dart';
import '../library/playlist_screen.dart';
import '../settings/settings_screen.dart';

class HomeScreen extends ConsumerWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final feed = ref.watch(homeProvider);
    return Scaffold(
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: () => ref.refresh(homeProvider.future),
          child: CustomScrollView(slivers: [
            SliverToBoxAdapter(
              child: GlobalSearchBar(trailing: [
                IconButton(
                  tooltip: 'Settings',
                  icon: const Icon(Icons.settings_outlined),
                  onPressed: () => Navigator.of(context)
                      .push(MaterialPageRoute<void>(builder: (_) => const SettingsScreen())),
                ),
              ]),
            ),
            SliverFillRemaining(
              hasScrollBody: false,
              child: AsyncView(
                value: feed,
                onRetry: () => ref.invalidate(homeProvider),
                builder: (data) => _HomeBody(feed: data),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

class _HomeBody extends ConsumerWidget {
  const _HomeBody({required this.feed});

  final HomeFeed feed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final player = ref.read(playerProvider.notifier);
    final empty = feed.recentlyPlayed.isEmpty && feed.quickPicks.isEmpty && feed.madeForYou.isEmpty;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
        child: Text(feed.greeting, style: Theme.of(context).textTheme.headlineMedium),
      ),
      if (empty)
        Padding(
          padding: const EdgeInsets.all(16),
          child: Card(
            child: ListTile(
              leading: const Icon(Icons.explore_outlined),
              title: const Text('Start listening'),
              subtitle: const Text('Search above or open Browse to see what is trending.'),
              onTap: () => ref.read(tabProvider.notifier).select(1),
            ),
          ),
        ),
      if (feed.quickPicks.isNotEmpty) ...[
        const SectionHeader(title: 'Your playlists'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: LayoutBuilder(builder: (context, c) {
            final width = (c.maxWidth - 8) / 2;
            return Wrap(spacing: 8, runSpacing: 8, children: [
              for (final p in feed.quickPicks)
                SizedBox(
                  width: width,
                  child: Card(
                    margin: EdgeInsets.zero,
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => Navigator.of(context)
                          .push(MaterialPageRoute<void>(builder: (_) => PlaylistScreen(name: p.name))),
                      child: Row(children: [
                        Artwork(url: p.artworkUrls.firstOrNull ?? '', size: 56, radius: 0, icon: Icons.queue_music),
                        const SizedBox(width: 8),
                        Expanded(child: Text(p.name, maxLines: 2, overflow: TextOverflow.ellipsis)),
                      ]),
                    ),
                  ),
                ),
            ]);
          }),
        ),
      ],
      if (feed.recentlyPlayed.isNotEmpty) ...[
        const SectionHeader(title: 'Recently played'),
        Carousel(children: [
          for (var i = 0; i < feed.recentlyPlayed.length; i++)
            MediaCard(
              title: feed.recentlyPlayed[i].title,
              subtitle: feed.recentlyPlayed[i].subtitle,
              artworkUrl: feed.recentlyPlayed[i].artworkUrl,
              icon: feed.recentlyPlayed[i].isEpisode ? Icons.podcasts : Icons.music_note,
              onTap: () => player.playTracks(feed.recentlyPlayed, start: i),
            ),
        ]),
      ],
      if (feed.madeForYou.isNotEmpty) ...[
        SectionHeader(
          title: 'Made for you',
          action: TextButton(onPressed: () => ref.read(tabProvider.notifier).select(3), child: const Text('See all')),
        ),
        Carousel(children: [
          for (var i = 0; i < feed.madeForYou.length; i++)
            MediaCard(
              title: feed.madeForYou[i].title,
              subtitle: feed.madeForYou[i].artist,
              artworkUrl: feed.madeForYou[i].artworkUrl,
              onTap: () => player.playTracks(feed.madeForYou, start: i),
            ),
        ]),
      ],
      const SizedBox(height: 24),
    ]);
  }
}
