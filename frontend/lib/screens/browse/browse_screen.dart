import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/collections.dart';
import '../../models/track.dart';
import '../../providers/app_providers.dart';
import '../../providers/library_providers.dart';
import '../../providers/player_provider.dart';
import '../../widgets/common.dart';
import '../../widgets/global_search_bar.dart';
import '../../widgets/track_tile.dart';
import 'album_screen.dart';
import 'artist_screen.dart';
import 'podcast_screen.dart';

enum QualityFilter { any, standard, high }

class BrowseScreen extends ConsumerStatefulWidget {
  const BrowseScreen({super.key});

  @override
  ConsumerState<BrowseScreen> createState() => _BrowseScreenState();
}

class _BrowseScreenState extends ConsumerState<BrowseScreen> with SingleTickerProviderStateMixin {
  static const _tabs = ['Songs', 'Podcasts', 'Artists', 'Albums', 'Trending'];
  late final TabController _tabController = TabController(length: _tabs.length, vsync: this);
  final Set<String> _sources = {'catalog', 'youtube', 'soundcloud'};
  QualityFilter _quality = QualityFilter.any;

  @override
  void initState() {
    super.initState();
    _tabController.addListener(() => setState(() {}));
    // With nothing searched yet, Trending is the useful default.
    if (ref.read(searchQueryProvider).isEmpty) _tabController.index = 4;
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  bool _keep(Track t) {
    final group = switch (t.platform) { 'spotify' || 'deezer' || 'itunes' => 'catalog', final p => p };
    if (group.isNotEmpty && !_sources.contains(group) && group != 'rss') return false;
    return switch (_quality) {
      QualityFilter.any => true,
      // Quality is only known once a track has been resolved; unknown passes "standard".
      QualityFilter.standard => t.qualityKbps == 0 || t.qualityKbps >= 128,
      QualityFilter.high => t.qualityKbps >= 256,
    };
  }

  @override
  Widget build(BuildContext context) {
    final query = ref.watch(searchQueryProvider);
    ref.listen(searchQueryProvider, (prev, next) {
      if (next.isNotEmpty && _tabController.index == 4) _tabController.index = 0;
    });
    final results = ref.watch(searchProvider(query));

    return Scaffold(
      body: SafeArea(
        child: NestedScrollView(
          headerSliverBuilder: (context, _) => [
            const SliverToBoxAdapter(child: GlobalSearchBar()),
            SliverToBoxAdapter(child: _filters(context)),
            SliverToBoxAdapter(
              child: TabBar(
                controller: _tabController,
                isScrollable: true,
                tabAlignment: TabAlignment.start,
                tabs: [for (final t in _tabs) Tab(text: t)],
              ),
            ),
          ],
          body: TabBarView(controller: _tabController, children: [
            _results(query, results, (r) => _songs(r)),
            _results(query, results, (r) => _podcasts(r.podcasts)),
            _results(query, results, (r) => _artists(r.artists)),
            _results(query, results, (r) => _albums(r.albums)),
            _trending(),
          ]),
        ),
      ),
    );
  }

  Widget _filters(BuildContext context) {
    Widget sourceChip(String id) => FilterChip(
          label: Text(sourceLabel(id)),
          selected: _sources.contains(id),
          onSelected: (on) => setState(() => on ? _sources.add(id) : _sources.remove(id)),
        );
    Widget formatChip(String label, int tab) => ChoiceChip(
          label: Text(label),
          selected: _tabController.index == tab,
          onSelected: (_) => _tabController.animateTo(tab),
        );
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(spacing: 6, children: [
        sourceChip('catalog'),
        sourceChip('youtube'),
        sourceChip('soundcloud'),
        const SizedBox(height: 24, child: VerticalDivider()),
        formatChip('Song', 0),
        formatChip('Podcast', 1),
        formatChip('Album', 3),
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
      ]),
    );
  }

  Widget _results(String query, AsyncValue<SearchResults> value, Widget Function(SearchResults) build) {
    if (query.isEmpty) {
      return const MessageView(icon: Icons.search, message: 'Search across all sources, or paste a link.');
    }
    return AsyncView(
      value: value,
      loadingLabel: 'Searching all sources…',
      onRetry: () => ref.invalidate(searchProvider(query)),
      builder: (r) => Column(children: [
        if (r.failedSources.isNotEmpty)
          MaterialBanner(
            content: const Text('Some sources are unavailable right now; showing what we found.'),
            actions: [TextButton(onPressed: () => ref.invalidate(searchProvider(query)), child: const Text('Retry'))],
          ),
        Expanded(child: build(r)),
      ]),
    );
  }

  Widget _songs(SearchResults r) {
    final songs = r.songs.where(_keep).toList();
    if (songs.isEmpty) return const MessageView(icon: Icons.music_off, message: 'No songs match these filters.');
    return ListView.builder(
      itemCount: songs.length,
      itemBuilder: (_, i) => TrackTile(
        track: songs[i],
        onTap: () => ref.read(playerProvider.notifier).playTracks(songs, start: i),
      ),
    );
  }

  Widget _podcasts(List<Podcast> podcasts) {
    if (podcasts.isEmpty) return const MessageView(icon: Icons.podcasts, message: 'No podcasts found.');
    return ListView.builder(
      itemCount: podcasts.length,
      itemBuilder: (_, i) => PodcastTile(podcast: podcasts[i]),
    );
  }

  Widget _artists(List<Artist> artists) {
    if (artists.isEmpty) return const MessageView(icon: Icons.person_off, message: 'No artists found.');
    return ListView.builder(
      itemCount: artists.length,
      itemBuilder: (context, i) => ListTile(
        leading: Artwork(url: artists[i].artworkUrl, radius: 24, icon: Icons.person),
        title: Text(artists[i].name),
        subtitle: const Text('Artist'),
        onTap: () => Navigator.of(context)
            .push(MaterialPageRoute<void>(builder: (_) => ArtistScreen(name: artists[i].name))),
      ),
    );
  }

  Widget _albums(List<Album> albums) {
    if (albums.isEmpty) return const MessageView(icon: Icons.album, message: 'No albums found.');
    return GridView.builder(
      padding: const EdgeInsets.all(16),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 180, mainAxisSpacing: 12, crossAxisSpacing: 12, childAspectRatio: 0.75),
      itemCount: albums.length,
      itemBuilder: (context, i) => LayoutBuilder(
        builder: (context, c) => MediaCard(
          size: c.maxWidth,
          title: albums[i].title,
          subtitle: [albums[i].artist, if (albums[i].year != null) '${albums[i].year}'].join(' · '),
          artworkUrl: albums[i].artworkUrl,
          icon: Icons.album,
          onTap: () => Navigator.of(context)
              .push(MaterialPageRoute<void>(builder: (_) => AlbumScreen(albumId: albums[i].id))),
        ),
      ),
    );
  }

  Widget _trending() => AsyncView(
        value: ref.watch(trendingProvider),
        loadingLabel: 'Finding what is popular…',
        onRetry: () => ref.invalidate(trendingProvider),
        builder: (tracks) {
          final shown = tracks.where(_keep).toList();
          return RefreshIndicator(
            onRefresh: () => ref.refresh(trendingProvider.future),
            child: ListView.builder(
              itemCount: shown.length,
              itemBuilder: (_, i) => TrackTile(
                track: shown[i],
                leadingNumber: i + 1,
                onTap: () => ref.read(playerProvider.notifier).playTracks(shown, start: i),
              ),
            ),
          );
        },
      );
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
