import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../providers/library_providers.dart';
import '../../providers/player_provider.dart';
import '../../widgets/collection_page.dart';
import '../../widgets/common.dart';
import '../../widgets/track_tile.dart';

class LikedScreen extends ConsumerWidget {
  const LikedScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final liked = ref.watch(likedProvider);
    return switch (liked) {
      AsyncData(:final value) => CollectionPage(
        kind: 'Playlist',
        title: 'Liked Songs',
        subtitle: '${value.length} ${value.length == 1 ? 'song' : 'songs'}',
        icon: Icons.favorite,
        color: const Color(0xFF5B3FD6),
        tracks: value,
        slivers: [
          if (value.isEmpty)
            const SliverToBoxAdapter(
              child: MessageView(
                icon: Icons.favorite_border,
                message: 'Songs you like will appear here. Tap ♡ on any song.',
              ),
            )
          else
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
      ),
      _ => Scaffold(
        appBar: AppBar(),
        body: AsyncView(value: liked, onRetry: () => ref.invalidate(likedProvider), builder: (_) => const SizedBox()),
      ),
    };
  }
}
