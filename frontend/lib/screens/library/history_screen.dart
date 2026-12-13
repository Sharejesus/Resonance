import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../providers/library_providers.dart';
import '../../providers/player_provider.dart';
import '../../widgets/collection_page.dart';
import '../../widgets/common.dart';
import '../../widgets/track_tile.dart';

class HistoryScreen extends ConsumerWidget {
  const HistoryScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final history = ref.watch(historyProvider);
    if (history case AsyncData(:final value)) {
      return CollectionPage(
        kind: 'History',
        title: 'Recently played',
        subtitle: 'Kept only on this device. Private sessions leave no trace here.',
        icon: Icons.history,
        color: const Color(0xFF8A5A1E),
        tracks: value,
        slivers: [
          if (value.isEmpty)
            const SliverToBoxAdapter(
              child: MessageView(icon: Icons.history, message: 'Nothing played yet.'),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              sliver: SliverList.builder(
                itemCount: value.length,
                itemBuilder: (_, i) => TrackTile(
                  track: value[i],
                  onTap: () => ref.read(playerProvider.notifier).playTracks(value, start: i),
                ),
              ),
            ),
        ],
      );
    }
    return Scaffold(
      appBar: AppBar(),
      body: AsyncView(value: history, onRetry: () => ref.invalidate(historyProvider), builder: (_) => const SizedBox()),
    );
  }
}
