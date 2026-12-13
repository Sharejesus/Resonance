import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/collections.dart';
import '../../models/track.dart';
import '../../providers/app_providers.dart';
import '../../providers/library_providers.dart';
import '../../providers/player_provider.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../browse/browse_screen.dart';
import '../browse/podcast_screen.dart';
import '../library/history_screen.dart';
import '../library/liked_screen.dart';
import '../library/playlist_screen.dart';
import '../library/stats_screen.dart';
import '../settings/settings_screen.dart';
import 'mix_screen.dart';

enum HomeFilter { all, music, podcasts }

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  HomeFilter _filter = HomeFilter.all;

  void _push(Widget page) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  @override
  Widget build(BuildContext context) {
    final feed = ref.watch(homeProvider);
    final theme = Theme.of(context);
    return Scaffold(
      body: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment(0, -0.4),
            colors: [Color(0xFF3B2A66), AppColors.background],
          ),
        ),
        child: SafeArea(
          bottom: false,
          child: RefreshIndicator(
            onRefresh: () => ref.refresh(homeProvider.future),
            child: CustomScrollView(
              slivers: [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
                    child: Row(
                      children: [
                        Expanded(child: Text(feed.value?.greeting ?? 'Hello', style: theme.textTheme.headlineMedium)),
                        IconButton(
                          tooltip: 'Recently played',
                          icon: const Icon(Icons.history),
                          onPressed: () => _push(const HistoryScreen()),
                        ),
                        IconButton(
                          tooltip: 'Your listening stats',
                          icon: const Icon(Icons.insights),
                          onPressed: () => _push(const StatsScreen()),
                        ),
                        IconButton(
                          tooltip: 'Settings',
                          icon: const Icon(Icons.settings_outlined),
                          onPressed: () => _push(const SettingsScreen()),
                        ),
                      ],
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                    child: Row(
                      spacing: 8,
                      children: [
                        for (final (f, label) in const [
                          (HomeFilter.all, 'All'),
                          (HomeFilter.music, 'Music'),
                          (HomeFilter.podcasts, 'Podcasts'),
                        ])
                          ChoiceChip(
                            label: Text(label),
                            selected: _filter == f,
                            onSelected: (_) => setState(() => _filter = f),
                          ),
                      ],
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: AsyncView(
                    value: feed,
                    onRetry: () => ref.invalidate(homeProvider),
                    builder: (data) => _HomeBody(feed: data, filter: _filter, push: _push),
                  ),
                ),
                const SliverToBoxAdapter(child: SizedBox(height: 140)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _HomeBody extends ConsumerWidget {
  const _HomeBody({required this.feed, required this.filter, required this.push});

  final HomeFeed feed;
  final HomeFilter filter;
  final void Function(Widget) push;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final player = ref.read(playerProvider.notifier);
    final music = filter != HomeFilter.podcasts;
    final podcasts = filter != HomeFilter.music;
    final recent = feed.recentlyPlayed.where((t) => t.isEpisode ? podcasts : music).toList();
    final recs = ref.watch(recommendationsProvider).value;
    final onRepeat = music ? (ref.watch(statsProvider(28)).value?.topTracks ?? const []) : const <CountedTrack>[];
    final followed = podcasts ? (ref.watch(followedProvider).value ?? const <Podcast>[]) : const <Podcast>[];
    final liked = ref.watch(likedProvider).value ?? const <Track>[];

    final mixes = <(String, String, List<Track>, Color)>[
      if (music && recs != null && recs.mixed.isNotEmpty)
        ('Daily Mix', 'Your favourites and new finds', recs.mixed, const Color(0xFF7C4DFF)),
      if (music && onRepeat.length >= 3)
        ('On Repeat', 'Songs you can\'t stop playing', [for (final c in onRepeat) c.track], const Color(0xFFD13A6E)),
      if (music && recs != null && recs.similar.isNotEmpty)
        ('More Like This', 'Close to what you play most', recs.similar, const Color(0xFF1E7F6E)),
      if (music && recs != null && recs.exploratory.isNotEmpty)
        ('Discover', 'Something new for you', recs.exploratory, const Color(0xFFE07A1F)),
      if (podcasts && recs != null && recs.newEpisodes.isNotEmpty)
        ('New Episodes', 'From podcasts you follow', recs.newEpisodes, const Color(0xFF2F6BD1)),
    ];

    final quick = <Widget>[
      if (music)
        QuickTile(
          title: 'Liked Songs',
          icon: Icons.favorite,
          color: const Color(0xFF5B3FD6),
          onTap: () => push(const LikedScreen()),
          onPlay: liked.isEmpty ? null : () => player.playTracks(liked),
        ),
      if (music)
        for (final p in feed.quickPicks)
          QuickTile(
            title: p.name,
            artworkUrl: p.artworkUrls.firstOrNull ?? '',
            onTap: () => push(PlaylistScreen(name: p.name)),
            onPlay: () async => player.playTracks((await ref.read(apiProvider).playlist(p.name)).tracks),
          ),
      for (final m in mixes.take(2))
        QuickTile(
          title: m.$1,
          artworkUrl: m.$3.first.artworkUrl,
          onTap: () => push(MixScreen(title: m.$1, description: m.$2, tracks: m.$3, color: m.$4)),
          onPlay: () => player.playTracks(m.$3),
        ),
      for (final p in followed.take(4))
        QuickTile(
          title: p.name,
          artworkUrl: p.artworkUrl,
          onTap: () => push(PodcastScreen(podcastId: p.id)),
        ),
    ].take(8).toList();

    final empty = recent.isEmpty && mixes.isEmpty && feed.quickPicks.isEmpty && followed.isEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (quick.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: LayoutBuilder(
              builder: (context, c) {
                final columns = c.maxWidth >= 900 ? 4 : 2;
                final width = (c.maxWidth - 8 * (columns - 1)) / columns;
                return Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [for (final tile in quick) SizedBox(width: width, child: tile)],
                );
              },
            ),
          ),
        if (empty)
          Padding(
            padding: const EdgeInsets.all(16),
            child: Card(
              color: AppColors.surfaceHigh,
              child: ListTile(
                leading: const Icon(Icons.explore_outlined),
                title: const Text('Start listening'),
                subtitle: const Text('Search for a song, artist or podcast to get going.'),
                onTap: () => ref.read(tabProvider.notifier).select(1),
              ),
            ),
          ),
        if (mixes.isNotEmpty) ...[
          const SectionHeader(title: 'Made for you'),
          Carousel(
            children: [
              for (final m in mixes)
                MediaCard(
                  title: m.$1,
                  subtitle: m.$2,
                  artworkUrl: '',
                  cover: MixCover(title: m.$1, color: m.$4, artworkUrl: m.$3.first.artworkUrl),
                  onTap: () => push(MixScreen(title: m.$1, description: m.$2, tracks: m.$3, color: m.$4)),
                  onPlay: () => player.playTracks(m.$3),
                ),
            ],
          ),
        ],
        if (recent.isNotEmpty) ...[
          const SectionHeader(title: 'Recently played'),
          Carousel(
            children: [
              for (var i = 0; i < recent.length; i++)
                MediaCard(
                  title: recent[i].title,
                  subtitle: recent[i].subtitle,
                  artworkUrl: recent[i].artworkUrl,
                  icon: recent[i].isEpisode ? Icons.podcasts : Icons.music_note,
                  onTap: () => player.playTracks(recent, start: i),
                ),
            ],
          ),
        ],
        if (music && feed.madeForYou.isNotEmpty) ...[
          SectionHeader(
            title: 'Picked for you',
            action: TextButton(
              onPressed: () => ref.read(tabProvider.notifier).select(3),
              child: const Text('Show all'),
            ),
          ),
          Carousel(
            children: [
              for (var i = 0; i < feed.madeForYou.length; i++)
                MediaCard(
                  title: feed.madeForYou[i].title,
                  subtitle: feed.madeForYou[i].artist,
                  artworkUrl: feed.madeForYou[i].artworkUrl,
                  onTap: () => player.playTracks(feed.madeForYou, start: i),
                ),
            ],
          ),
        ],
        if (followed.isNotEmpty) ...[
          const SectionHeader(title: 'Your shows'),
          Carousel(
            children: [
              for (final p in followed)
                MediaCard(
                  title: p.name,
                  subtitle: p.newEpisodes > 0 ? '${p.newEpisodes} new episodes' : p.author,
                  artworkUrl: p.artworkUrl,
                  icon: Icons.podcasts,
                  onTap: () => push(PodcastScreen(podcastId: p.id)),
                ),
            ],
          ),
        ],
        if (podcasts && recs != null && recs.podcasts.isNotEmpty) ...[
          const SectionHeader(title: 'Podcasts you might like'),
          for (final p in recs.podcasts.take(5)) PodcastTile(podcast: p),
        ],
      ],
    );
  }
}
