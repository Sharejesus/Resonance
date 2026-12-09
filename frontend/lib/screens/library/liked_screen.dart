import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../providers/library_providers.dart';
import '../../providers/player_provider.dart';
import '../../widgets/common.dart';
import '../../widgets/track_tile.dart';

class LikedScreen extends ConsumerWidget {
  const LikedScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final liked = ref.watch(likedProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Liked Songs')),
      body: AsyncView(
        value: liked,
        onRetry: () => ref.invalidate(likedProvider),
        builder: (tracks) => tracks.isEmpty
            ? const MessageView(icon: Icons.favorite_border, message: 'Songs you like will appear here.')
            : ListView(children: [
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(spacing: 12, children: [
                    FilledButton.icon(
                      icon: const Icon(Icons.play_arrow),
                      label: const Text('Play'),
                      onPressed: () => ref.read(playerProvider.notifier).playTracks(tracks),
                    ),
                    OutlinedButton.icon(
                      icon: const Icon(Icons.shuffle),
                      label: const Text('Shuffle'),
                      onPressed: () => ref.read(playerProvider.notifier).playTracks([...tracks]..shuffle()),
                    ),
                  ]),
                ),
                TrackList(tracks: tracks),
              ]),
      ),
    );
  }
}
