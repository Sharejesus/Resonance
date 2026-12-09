import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../providers/library_providers.dart';
import '../../providers/player_provider.dart';
import '../../widgets/common.dart';
import '../../widgets/track_tile.dart';

class AlbumScreen extends ConsumerWidget {
  const AlbumScreen({super.key, required this.albumId});

  final String albumId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final page = ref.watch(albumProvider(albumId));
    return Scaffold(
      appBar: AppBar(),
      body: AsyncView(
        value: page,
        onRetry: () => ref.invalidate(albumProvider(albumId)),
        builder: (data) {
          final total = data.tracks.fold(Duration.zero, (sum, t) => sum + t.duration);
          return ListView(children: [
            Center(child: Artwork(url: data.album.artworkUrl, size: 200, radius: 8, icon: Icons.album)),
            Padding(
              padding: const EdgeInsets.all(16),
              child: Column(children: [
                Text(data.album.title, style: Theme.of(context).textTheme.headlineSmall, textAlign: TextAlign.center),
                const SizedBox(height: 4),
                Text(
                  [
                    if (data.album.artist.isNotEmpty) data.album.artist,
                    '${data.tracks.length} tracks',
                    if (total > Duration.zero) formatDuration(total),
                  ].join(' · '),
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  icon: const Icon(Icons.play_arrow),
                  label: const Text('Play album'),
                  onPressed: data.tracks.isEmpty ? null : () => ref.read(playerProvider.notifier).playTracks(data.tracks),
                ),
              ]),
            ),
            // Original album order is preserved from the source playlist.
            TrackList(tracks: data.tracks, numbered: true),
            const SizedBox(height: 24),
          ]);
        },
      ),
    );
  }
}
