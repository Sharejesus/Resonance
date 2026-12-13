import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/track.dart';
import '../../providers/player_provider.dart';
import '../../widgets/collection_page.dart';
import '../../widgets/track_tile.dart';

/// A generated mix (Daily Mix, On Repeat, Discover...) shown like a playlist.
class MixScreen extends ConsumerWidget {
  const MixScreen({
    super.key,
    required this.title,
    required this.description,
    required this.tracks,
    required this.color,
  });

  final String title;
  final String description;
  final List<Track> tracks;
  final Color color;

  @override
  Widget build(BuildContext context, WidgetRef ref) => CollectionPage(
    kind: 'Made for you',
    title: title,
    subtitle: '$description • ${tracks.length} songs',
    artworkUrl: tracks.where((t) => t.artworkUrl.isNotEmpty).firstOrNull?.artworkUrl ?? '',
    color: color,
    tracks: tracks,
    slivers: [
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
