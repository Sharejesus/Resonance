import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../providers/library_providers.dart';
import '../../providers/player_provider.dart';
import '../../widgets/collection_page.dart';
import '../../widgets/common.dart';
import '../../widgets/track_tile.dart';
import 'album_screen.dart';

class ArtistScreen extends ConsumerStatefulWidget {
  const ArtistScreen({super.key, required this.name});

  final String name;

  @override
  ConsumerState<ArtistScreen> createState() => _ArtistScreenState();
}

class _ArtistScreenState extends ConsumerState<ArtistScreen> {
  bool _showAll = false;

  @override
  Widget build(BuildContext context) {
    final page = ref.watch(artistProvider(widget.name));
    final player = ref.read(playerProvider.notifier);
    if (page case AsyncData(:final value)) {
      final data = value;
      final discography = data.discography.where((t) => !data.topTracks.contains(t)).toList();
      final top = _showAll ? data.topTracks : data.topTracks.take(5).toList();
      return CollectionPage(
        kind: 'Artist',
        title: data.artist.name,
        subtitle: '${data.topTracks.length + discography.length} songs found across your sources',
        artworkUrl: data.artist.artworkUrl,
        icon: Icons.person,
        circleArt: true,
        tracks: [...data.topTracks, ...discography],
        downloadAll: false,
        actions: [
          if (data.topTracks.isNotEmpty)
            IconButton(
              iconSize: 28,
              tooltip: 'Artist radio',
              icon: const Icon(Icons.sensors),
              onPressed: () => player.startRadio(data.topTracks.first),
            ),
        ],
        slivers: [
          const SliverToBoxAdapter(child: SectionHeader(title: 'Popular')),
          if (data.topTracks.isEmpty)
            const SliverToBoxAdapter(
              child: Padding(padding: EdgeInsets.all(16), child: Text('No tracks found for this artist.')),
            )
          else ...[
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              sliver: SliverList.builder(
                itemCount: top.length,
                itemBuilder: (_, i) => TrackTile(
                  track: top[i],
                  leadingNumber: i + 1,
                  onTap: () => player.playTracks(data.topTracks, start: i),
                ),
              ),
            ),
            if (data.topTracks.length > 5)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.only(left: 16),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton(
                      onPressed: () => setState(() => _showAll = !_showAll),
                      child: Text(_showAll ? 'Show less' : 'See more'),
                    ),
                  ),
                ),
              ),
          ],
          if (data.albums.isNotEmpty) ...[
            const SliverToBoxAdapter(child: SectionHeader(title: 'Discography')),
            SliverToBoxAdapter(
              child: Carousel(
                children: [
                  for (final album in data.albums)
                    MediaCard(
                      title: album.title,
                      subtitle: [album.year?.toString() ?? '', 'Album'].where((s) => s.isNotEmpty).join(' • '),
                      artworkUrl: album.artworkUrl,
                      icon: Icons.album,
                      onTap: () =>
                          Navigator.of(context)
                              .push(MaterialPageRoute<void>(builder: (_) => AlbumScreen(albumId: album.id))),
                    ),
                ],
              ),
            ),
          ],
          if (discography.isNotEmpty) ...[
            const SliverToBoxAdapter(child: SectionHeader(title: 'More songs')),
            SliverToBoxAdapter(child: TrackList(tracks: discography)),
          ],
        ],
      );
    }
    return Scaffold(
      appBar: AppBar(),
      body: AsyncView(
        value: page,
        loadingLabel: 'Gathering tracks from every source…',
        onRetry: () => ref.invalidate(artistProvider(widget.name)),
        builder: (_) => const SizedBox(),
      ),
    );
  }
}
