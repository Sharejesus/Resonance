import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/collections.dart';
import '../../models/track.dart';
import '../../providers/app_providers.dart';
import '../../providers/library_providers.dart';
import '../../providers/player_provider.dart';
import '../../providers/playback_settings.dart';
import '../../widgets/collection_page.dart';
import '../../widgets/common.dart';
import '../../widgets/global_search_bar.dart';
import '../../widgets/playlist_import.dart';
import '../../widgets/track_tile.dart';
import 'album_screen.dart';
import 'artist_screen.dart';
import 'podcast_screen.dart';

enum QualityFilter { any, standard, high }

/// "Browse all" categories: (label, search query, colour, opens podcast results).
const _categories = <(String, String, int, bool)>[
  ('Pop', 'pop hits', 0xFFDC148C, false),
  ('Hip-Hop', 'hip hop hits', 0xFFBA5D07, false),
  ('Rock', 'rock classics', 0xFFE8115B, false),
  ('Dance / Electronic', 'electronic dance music', 0xFF0D73EC, false),
  ('Indie', 'indie hits', 0xFF608108, false),
  ('R&B', 'r&b hits', 0xFF8C1932, false),
  ('Chill', 'chill lofi beats', 0xFF477D95, false),
  ('Workout', 'workout music', 0xFF777777, false),
  ('Jazz', 'jazz classics', 0xFF1E3264, false),
  ('Classical', 'classical music', 0xFF7D4B32, false),
  ('Country', 'country hits', 0xFFAF2896, false),
  ('Latin', 'latin hits', 0xFFE1118C, false),
  ('Metal', 'metal', 0xFF503750, false),
  ('Focus', 'focus music instrumental', 0xFF503750, false),
  ('Comedy', 'comedy', 0xFFE91429, true),
  ('News', 'daily news', 0xFF148A08, true),
  ('True Crime', 'true crime', 0xFF8D67AB, true),
  ('Tech', 'technology', 0xFF006450, true),
  ('Business', 'business', 0xFF1E3264, true),
  ('Health', 'health and wellness', 0xFF509BF5, true),
];

class BrowseScreen extends ConsumerStatefulWidget {
  const BrowseScreen({super.key});

  @override
  ConsumerState<BrowseScreen> createState() => _BrowseScreenState();
}

class _BrowseScreenState extends ConsumerState<BrowseScreen> with SingleTickerProviderStateMixin {
  static const _tabs = ['Songs', 'Podcasts', 'Artists', 'Albums'];
  late final TabController _tabController = TabController(length: _tabs.length, vsync: this);
  final Set<String> _sources = {'catalog', 'youtube', 'soundcloud'};
  QualityFilter _quality = QualityFilter.any;
  bool _showFilters = false;

  /// Keeps one search bar when the page switches between "Browse all" and results,
  /// so its suggestions view can finish closing.
  final _searchBarKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    _tabController.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  bool _keep(Track t) {
    final group = switch (t.platform) {
      'spotify' || 'deezer' || 'itunes' => 'catalog',
      final p => p,
    };
    if (group.isNotEmpty && !_sources.contains(group) && group != 'rss') return false;
    return switch (_quality) {
      QualityFilter.any => true,
      // Quality is only known once a track has been resolved; unknown passes "standard".
      QualityFilter.standard => t.qualityKbps == 0 || t.qualityKbps >= 128,
      QualityFilter.high => t.qualityKbps >= 256,
    };
  }

  void _search(String query, {bool podcasts = false}) {
    _tabController.index = podcasts ? 1 : 0;
    ref.read(searchQueryProvider.notifier).submit(query);
  }

  @override
  Widget build(BuildContext context) {
    final query = ref.watch(searchQueryProvider);
    final theme = Theme.of(context);
    final header = [
      SliverToBoxAdapter(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 8, 0),
          child: Row(
            children: [
              Expanded(child: Text('Search', style: theme.textTheme.headlineMedium)),
              if (query.isNotEmpty)
                IconButton(
                  tooltip: _showFilters ? 'Hide filters' : 'Filters',
                  icon: Icon(Icons.tune, color: _showFilters ? theme.colorScheme.primary : null),
                  onPressed: () => setState(() => _showFilters = !_showFilters),
                ),
            ],
          ),
        ),
      ),
      SliverToBoxAdapter(child: GlobalSearchBar(key: _searchBarKey)),
    ];

    if (query.isEmpty) {
      return Scaffold(
        body: SafeArea(bottom: false, child: CustomScrollView(slivers: [...header, ..._browseAll(context)])),
      );
    }

    final results = ref.watch(searchProvider(query));
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: NestedScrollView(
          headerSliverBuilder: (context, _) => [
            ...header,
            if (_showFilters) SliverToBoxAdapter(child: _filters(context)),
            SliverToBoxAdapter(
              child: TabBar(
                controller: _tabController,
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                tabs: [for (final t in _tabs) Tab(text: t)],
              ),
            ),
          ],
          body: TabBarView(
            controller: _tabController,
            children: [
              _results(query, results, (r) => _songs(r)),
              _results(query, results, (r) => _podcasts(r.podcasts)),
              _results(query, results, (r) => _artists(r.artists)),
              _results(query, results, (r) => _albums(r.albums)),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _browseAll(BuildContext context) {
    final recent = ref.watch(recentSearchesProvider);
    return [
      if (recent.isNotEmpty) ...[
        SliverToBoxAdapter(
          child: SectionHeader(
            title: 'Recent searches',
            action: TextButton(
              onPressed: () => ref.read(recentSearchesProvider.notifier).clear(),
              child: const Text('Clear'),
            ),
          ),
        ),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final q in recent)
                  InputChip(
                    label: Text(q),
                    avatar: const Icon(Icons.history, size: 16),
                    onPressed: () => _search(q),
                    onDeleted: () => ref.read(recentSearchesProvider.notifier).remove(q),
                  ),
              ],
            ),
          ),
        ),
      ],
      const SliverToBoxAdapter(child: SectionHeader(title: 'Browse all')),
      SliverPadding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 140),
        sliver: SliverGrid(
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 220,
            mainAxisSpacing: 12,
            crossAxisSpacing: 12,
            childAspectRatio: 1.6,
          ),
          delegate: SliverChildListDelegate([
            _CategoryTile(
              label: 'Trending now',
              color: const Color(0xFF7C4DFF),
              icon: Icons.trending_up,
              onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const TrendingScreen())),
            ),
            for (final (label, q, color, podcasts) in _categories)
              _CategoryTile(
                label: label,
                color: Color(color),
                icon: podcasts ? Icons.podcasts : Icons.music_note,
                onTap: () => _search(podcasts ? '$q podcast' : q, podcasts: podcasts),
              ),
          ]),
        ),
      ),
    ];
  }

  Widget _filters(BuildContext context) {
    Widget sourceChip(String id) => FilterChip(
      label: Text(sourceLabel(id)),
      selected: _sources.contains(id),
      onSelected: (on) => setState(() => on ? _sources.add(id) : _sources.remove(id)),
    );
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        spacing: 6,
        children: [
          sourceChip('catalog'),
          sourceChip('youtube'),
          sourceChip('soundcloud'),
          const SizedBox(height: 24, child: VerticalDivider()),
          DropdownButton<QualityFilter>(
            value: _quality,
            underline: const SizedBox.shrink(),
            items: const [
              DropdownMenuItem(value: QualityFilter.any, child: Text('Any quality')),
              DropdownMenuItem(value: QualityFilter.standard, child: Text('128 kbps+')),
              DropdownMenuItem(value: QualityFilter.high, child: Text('256 kbps+')),
            ],
            onChanged: (q) => setState(() => _quality = q ?? QualityFilter.any),
          ),
        ],
      ),
    );
  }

  Widget _results(String query, AsyncValue<SearchResults> value, Widget Function(SearchResults) build) => AsyncView(
    value: value,
    loadingLabel: 'Searching all sources…',
    onRetry: () => ref.invalidate(searchProvider(query)),
    builder: (r) => Column(
      children: [
        if (isPlaylistLink(query))
          MaterialBanner(
            leading: const Icon(Icons.playlist_add),
            content: const Text('This is a playlist link. Import it to keep all its songs in Your Library.'),
            actions: [
              FilledButton(
                onPressed: () => importPlaylist(context, ref, url: query),
                child: const Text('Import playlist'),
              ),
            ],
          ),
        if (r.failedSources.isNotEmpty)
          MaterialBanner(
            content: const Text('Some sources are unavailable right now; showing what we found.'),
            actions: [TextButton(onPressed: () => ref.invalidate(searchProvider(query)), child: const Text('Retry'))],
          ),
        Expanded(child: build(r)),
      ],
    ),
  );

  static String _bare(String text) => text.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '');

  static bool _searchedFor(String artist, String query) {
    final a = _bare(artist), q = _bare(query);
    return a.isNotEmpty && q.length >= 2 && (a == q || (a.startsWith(q) && q.length * 2 >= a.length));
  }

  Widget _songs(SearchResults r) {
    final songs = r.songs.where(_keep).toList();
    if (songs.isEmpty) return const MessageView(icon: Icons.music_off, message: 'No songs match these filters.');
    // Like Spotify: an artist is the top result only when you searched for that artist.
    final top = r.artists.where((a) => _searchedFor(a.name, r.query)).firstOrNull;
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 140),
      itemCount: songs.length + (top == null ? 0 : 1),
      itemBuilder: (context, i) {
        if (top != null && i == 0) return _TopResult(artist: top);
        final index = top == null ? i : i - 1;
        return TrackTile(
          track: songs[index],
          onTap: () => ref.read(playerProvider.notifier).playTracks(songs, start: index),
        );
      },
    );
  }

  Widget _podcasts(List<Podcast> podcasts) {
    if (podcasts.isEmpty) return const MessageView(icon: Icons.podcasts, message: 'No podcasts found.');
    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 140),
      itemCount: podcasts.length,
      itemBuilder: (_, i) => PodcastTile(podcast: podcasts[i]),
    );
  }

  Widget _artists(List<Artist> artists) {
    if (artists.isEmpty) return const MessageView(icon: Icons.person_off, message: 'No artists found.');
    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(6, 8, 6, 140),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 200, childAspectRatio: 0.72),
      itemCount: artists.length,
      itemBuilder: (context, i) => LayoutBuilder(
        builder: (context, c) => MediaCard(
          size: c.maxWidth - 20,
          title: artists[i].name,
          subtitle: 'Artist',
          artworkUrl: artists[i].artworkUrl,
          icon: Icons.person,
          circle: true,
          onTap: () =>
              Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ArtistScreen(name: artists[i].name))),
        ),
      ),
    );
  }

  Widget _albums(List<Album> albums) {
    if (albums.isEmpty) return const MessageView(icon: Icons.album, message: 'No albums found.');
    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(6, 8, 6, 140),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 200, childAspectRatio: 0.72),
      itemCount: albums.length,
      itemBuilder: (context, i) => LayoutBuilder(
        builder: (context, c) => MediaCard(
          size: c.maxWidth - 20,
          title: albums[i].title,
          subtitle: [if (albums[i].year != null) '${albums[i].year}', albums[i].artist].join(' • '),
          artworkUrl: albums[i].artworkUrl,
          icon: Icons.album,
          onTap: () =>
              Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => AlbumScreen(albumId: albums[i].id))),
        ),
      ),
    );
  }
}

class _TopResult extends StatelessWidget {
  const _TopResult({required this.artist});

  final Artist artist;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 4, 4, 12),
    child: Material(
      color: Theme.of(context).colorScheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () =>
            Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ArtistScreen(name: artist.name))),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Artwork(url: artist.artworkUrl, size: 84, radius: 42, icon: Icons.person),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Top result', style: Theme.of(context).textTheme.labelMedium),
                    Text(artist.name, style: Theme.of(context).textTheme.headlineSmall),
                    const SizedBox(height: 4),
                    const Chip(label: Text('Artist'), visualDensity: VisualDensity.compact),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _CategoryTile extends StatelessWidget {
  const _CategoryTile({required this.label, required this.color, required this.icon, required this.onTap});

  final String label;
  final Color color;
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
    color: color,
    borderRadius: BorderRadius.circular(8),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: Stack(
        children: [
          Positioned(
            right: -14,
            bottom: -10,
            child: Transform.rotate(
              angle: 0.45,
              child: Icon(icon, size: 76, color: Colors.black.withValues(alpha: 0.25)),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(14),
            child: Text(label, style: Theme.of(context).textTheme.titleLarge?.copyWith(height: 1.1)),
          ),
        ],
      ),
    ),
  );
}

class TrendingScreen extends ConsumerWidget {
  const TrendingScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final trending = ref.watch(trendingProvider);
    if (trending case AsyncData(:final value)) {
      return CollectionPage(
        kind: 'Chart',
        title: 'Trending now',
        subtitle: 'What is popular across your sources today',
        icon: Icons.trending_up,
        color: const Color(0xFF7C4DFF),
        tracks: value,
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            sliver: SliverList.builder(
              itemCount: value.length,
              itemBuilder: (_, i) => TrackTile(
                track: value[i],
                leadingNumber: i + 1,
                onTap: () => ref.read(playerProvider.notifier).playTracks(value, start: i),
              ),
            ),
          ),
        ],
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Trending now')),
      body: AsyncView(
        value: trending,
        loadingLabel: 'Finding what is popular…',
        onRetry: () => ref.invalidate(trendingProvider),
        builder: (_) => const SizedBox(),
      ),
    );
  }
}

class PodcastTile extends StatelessWidget {
  const PodcastTile({super.key, required this.podcast});

  final Podcast podcast;

  @override
  Widget build(BuildContext context) {
    final details = <String>[
      if (podcast.author.isNotEmpty) podcast.author,
      if (podcast.episodeCount > 0) '${podcast.episodeCount} episodes',
      if (podcast.latestEpisodeAt != null) 'Latest ${formatDate(podcast.latestEpisodeAt!)}',
    ];
    return ListTile(
      leading: Artwork(url: podcast.artworkUrl, size: 56, icon: Icons.podcasts),
      title: Text(podcast.name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(details.join(' · '), maxLines: 2, overflow: TextOverflow.ellipsis),
      trailing: podcast.newEpisodes > 0
          ? Badge(label: Text('${podcast.newEpisodes} new'))
          : (podcast.followed ? const Icon(Icons.check_circle_outline) : null),
      onTap: () =>
          Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => PodcastScreen(podcastId: podcast.id))),
    );
  }
}
