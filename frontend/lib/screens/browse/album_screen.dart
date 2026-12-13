import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../providers/library_providers.dart';
import '../../providers/player_provider.dart';
import '../../widgets/collection_page.dart';
import '../../widgets/common.dart';
import '../../widgets/track_tile.dart';

class AlbumScreen extends ConsumerWidget {
  const AlbumScreen({super.key, required this.albumId});

  final String albumId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final page = ref.watch(albumProvider(albumId));
    if (page case AsyncData(:final value)) {
      final album = value.album;
      final tracks = value.tracks;
      final total = tracks.fold(Duration.zero, (sum, t) => sum + t.duration);
      return CollectionPage(
        kind: 'Album',
        title: album.title,
        subtitle: [
          if (album.artist.isNotEmpty) album.artist,
          if (album.year != null) '${album.year}',
          '${tracks.length} songs',
          if (total > Duration.zero) formatDuration(total),
        ].join(' • '),
        artworkUrl: album.artworkUrl,
        icon: Icons.album,
        tracks: tracks,
        slivers: [
          // Original album order is preserved from the source playlist.
          SliverPadding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            sliver: SliverList.builder(
              itemCount: tracks.length,
              itemBuilder: (_, i) => TrackTile(
                track: tracks[i],
                leadingNumber: i + 1,
                onTap: () => ref.read(playerProvider.notifier).playTracks(tracks, start: i),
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
        onRetry: () => ref.invalidate(albumProvider(albumId)),
        builder: (_) => const SizedBox(),
      ),
    );
  }
}
