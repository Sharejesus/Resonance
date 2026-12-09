import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../providers/library_providers.dart';
import '../../providers/player_provider.dart';
import '../../widgets/common.dart';
import '../../widgets/track_tile.dart';
import 'album_screen.dart';

class ArtistScreen extends ConsumerWidget {
  const ArtistScreen({super.key, required this.name});

  final String name;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final page = ref.watch(artistProvider(name));
    return Scaffold(
      appBar: AppBar(title: Text(name)),
      body: AsyncView(
        value: page,
        loadingLabel: 'Gathering tracks from every source…',
        onRetry: () => ref.invalidate(artistProvider(name)),
        builder: (data) {
          final discography = data.discography.where((t) => !data.topTracks.contains(t)).toList();
          return ListView(children: [
            Center(child: Artwork(url: data.artist.artworkUrl, size: 160, radius: 80, icon: Icons.person)),
            const SizedBox(height: 12),
            Center(child: Text(data.artist.name, style: Theme.of(context).textTheme.headlineMedium)),
            const SizedBox(height: 12),
            Row(mainAxisAlignment: MainAxisAlignment.center, spacing: 12, children: [
              FilledButton.icon(
                icon: const Icon(Icons.play_arrow),
                label: const Text('Play'),
                onPressed: data.topTracks.isEmpty
                    ? null
                    : () => ref.read(playerProvider.notifier).playTracks(data.topTracks),
              ),
              OutlinedButton.icon(
                icon: const Icon(Icons.shuffle),
                label: const Text('Shuffle'),
                onPressed: data.topTracks.isEmpty
                    ? null
                    : () {
                        final all = [...data.topTracks, ...discography]..shuffle();
                        ref.read(playerProvider.notifier).playTracks(all);
                      },
              ),
            ]),
            const SectionHeader(title: 'Top tracks'),
            if (data.topTracks.isEmpty)
              const Padding(padding: EdgeInsets.all(16), child: Text('No tracks found for this artist.'))
            else
              TrackList(tracks: data.topTracks, numbered: true),
            if (data.albums.isNotEmpty) ...[
              const SectionHeader(title: 'Albums'),
              Carousel(children: [
                for (final album in data.albums)
                  MediaCard(
                    title: album.title,
                    subtitle: album.year?.toString() ?? 'Album',
                    artworkUrl: album.artworkUrl,
                    icon: Icons.album,
                    onTap: () => Navigator.of(context)
                        .push(MaterialPageRoute<void>(builder: (_) => AlbumScreen(albumId: album.id))),
                  ),
              ]),
            ],
            if (discography.isNotEmpty) ...[
              const SectionHeader(title: 'Discography'),
              TrackList(tracks: discography),
            ],
            const SizedBox(height: 24),
          ]);
        },
      ),
    );
  }
}
