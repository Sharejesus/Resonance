import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../providers/player_provider.dart';
import '../screens/player/player_screen.dart';
import 'common.dart';

class MiniPlayer extends ConsumerWidget {
  const MiniPlayer({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(playerProvider);
    final track = state.current;
    if (track == null) return const SizedBox.shrink();
    final position = ref.watch(positionProvider).value ?? Duration.zero;
    final duration = ref.watch(durationProvider).value ?? track.duration;
    final progress = duration.inMilliseconds == 0 ? 0.0 : position.inMilliseconds / duration.inMilliseconds;
    final controller = ref.read(playerProvider.notifier);
    final scheme = Theme.of(context).colorScheme;

    return Material(
      color: scheme.surfaceContainerHigh,
      child: InkWell(
        onTap: () => openPlayer(context),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          LinearProgressIndicator(value: state.loading ? null : progress.clamp(0, 1), minHeight: 2),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
            child: Row(children: [
              Hero(
                tag: 'artwork',
                child: Artwork(url: track.artworkUrl, size: 44, icon: track.isEpisode ? Icons.podcasts : Icons.music_note),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(track.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.titleSmall),
                  Text(track.subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodySmall),
                ]),
              ),
              IconButton(
                tooltip: state.playing ? 'Pause' : 'Play',
                icon: Icon(state.playing ? Icons.pause : Icons.play_arrow),
                onPressed: controller.togglePlay,
              ),
              IconButton(tooltip: 'Next', icon: const Icon(Icons.skip_next), onPressed: controller.next),
            ]),
          ),
        ]),
      ),
    );
  }
}

void openPlayer(BuildContext context) {
  Navigator.of(context, rootNavigator: true).push(
    PageRouteBuilder<void>(
      pageBuilder: (_, _, _) => const PlayerScreen(),
      transitionsBuilder: (_, animation, _, child) => SlideTransition(
        position: Tween(begin: const Offset(0, 1), end: Offset.zero)
            .animate(CurvedAnimation(parent: animation, curve: Curves.easeOutCubic)),
        child: child,
      ),
    ),
  );
}
