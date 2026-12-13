import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../providers/playback_settings.dart';
import '../../providers/player_provider.dart';
import '../../widgets/common.dart';

Future<void> showQueueSheet(BuildContext context) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  useRootNavigator: true,
  builder: (_) => const FractionallySizedBox(heightFactor: 0.85, child: QueueSheet()),
);

class QueueSheet extends ConsumerWidget {
  const QueueSheet({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final queue = ref.watch(playerProvider.select((s) => s.queue));
    final controller = ref.read(playerProvider.notifier);
    final current = queue.current;
    final upNext = queue.upNext;
    final offset = queue.index + 1;
    final autoplay = ref.watch(playbackSettingsProvider.select((s) => s.autoplay));
    final loadingMore = ref.watch(playerProvider.select((s) => s.autoplayLoading));

    return Column(
      children: [
        if (current != null)
          ListTile(
            title: Text('Now playing', style: Theme.of(context).textTheme.titleMedium),
            subtitle: Text('${current.title} · ${current.subtitle}', maxLines: 1, overflow: TextOverflow.ellipsis),
            leading: Artwork(url: current.artworkUrl),
          ),
        ListTile(
          title: Text('Next up', style: Theme.of(context).textTheme.titleMedium),
          trailing: upNext.isEmpty ? null : TextButton(onPressed: controller.clearUpcoming, child: const Text('Clear')),
        ),
        Expanded(
          child: upNext.isEmpty
              ? const MessageView(
                  icon: Icons.queue_music,
                  message: 'Nothing queued. Use "Play next" or "Add to queue".',
                )
              : ReorderableListView.builder(
                  itemCount: upNext.length,
                  onReorderItem: (from, to) => controller.reorder(from + offset, to + offset),
                  itemBuilder: (context, i) {
                    final track = upNext[i];
                    return Dismissible(
                      key: ValueKey('q-${track.id}'),
                      direction: DismissDirection.endToStart,
                      background: Container(
                        color: Theme.of(context).colorScheme.errorContainer,
                        alignment: Alignment.centerRight,
                        padding: const EdgeInsets.only(right: 24),
                        child: const Icon(Icons.delete_outline),
                      ),
                      onDismissed: (_) => controller.removeAt(i + offset),
                      child: ListTile(
                        leading: Artwork(url: track.artworkUrl, size: 40),
                        title: Text(track.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                        subtitle: Text(track.subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
                        trailing: ReorderableDragStartListener(index: i, child: const Icon(Icons.drag_handle)),
                        onTap: () => controller.jumpTo(i + offset),
                      ),
                    );
                  },
                ),
        ),
        if (current != null && !current.isEpisode)
          SwitchListTile(
            secondary: loadingMore
                ? const SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.all_inclusive),
            title: const Text('Autoplay'),
            subtitle: const Text('Keep playing similar songs when your queue ends'),
            value: autoplay,
            onChanged: (v) => ref.read(playbackSettingsProvider.notifier).update((s) => s.copyWith(autoplay: v)),
          ),
      ],
    );
  }
}
