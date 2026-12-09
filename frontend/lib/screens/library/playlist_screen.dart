import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/collections.dart';
import '../../providers/app_providers.dart';
import '../../providers/library_providers.dart';
import '../../providers/player_provider.dart';
import '../../widgets/common.dart';
import '../../widgets/track_actions.dart';
import '../../widgets/track_tile.dart';

class PlaylistScreen extends ConsumerWidget {
  const PlaylistScreen({super.key, required this.name});

  final String name;

  Future<void> _rename(BuildContext context, WidgetRef ref) async {
    final newName = await promptForText(context, title: 'Rename playlist', label: 'Name', initial: name);
    if (newName == null || newName == name || !context.mounted) return;
    await runAction(context, () async {
      await ref.read(apiProvider).renamePlaylist(name, newName);
      ref.invalidate(playlistsProvider);
      if (context.mounted) {
        await Navigator.of(context)
            .pushReplacement(MaterialPageRoute<void>(builder: (_) => PlaylistScreen(name: newName)));
      }
    });
  }

  Future<void> _delete(BuildContext context, WidgetRef ref) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Delete "$name"?'),
        content: const Text('The tracks stay in your library; only the playlist is removed.'),
        actions: [
          TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.of(dialogContext).pop(true), child: const Text('Delete')),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    await runAction(context, () async {
      await ref.read(apiProvider).deletePlaylist(name);
      ref.invalidate(playlistsProvider);
      if (context.mounted) Navigator.of(context).pop();
    });
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playlist = ref.watch(playlistProvider(name));
    return Scaffold(
      appBar: AppBar(
        title: Text(name),
        actions: [
          PopupMenuButton<String>(
            onSelected: (value) => value == 'rename' ? _rename(context, ref) : _delete(context, ref),
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'rename', child: Text('Rename')),
              PopupMenuItem(value: 'delete', child: Text('Delete playlist')),
            ],
          ),
        ],
      ),
      body: AsyncView(
        value: playlist,
        onRetry: () => ref.invalidate(playlistProvider(name)),
        builder: (data) => _PlaylistBody(playlist: data),
      ),
    );
  }
}

class _PlaylistBody extends ConsumerWidget {
  const _PlaylistBody({required this.playlist});

  final Playlist playlist;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final tracks = playlist.tracks;
    final player = ref.read(playerProvider.notifier);
    if (tracks.isEmpty) {
      return const MessageView(icon: Icons.queue_music, message: 'This playlist is empty. Add tracks from any "⋮" menu.');
    }
    return Column(children: [
      Padding(
        padding: const EdgeInsets.all(12),
        child: Row(spacing: 12, children: [
          FilledButton.icon(
            icon: const Icon(Icons.play_arrow),
            label: const Text('Play'),
            onPressed: () => player.playTracks(tracks),
          ),
          if (playlist.type != 'podcast')
            OutlinedButton.icon(
              icon: const Icon(Icons.shuffle),
              label: const Text('Shuffle'),
              onPressed: () => player.playTracks([...tracks]..shuffle()),
            ),
          const Spacer(),
          Text('${tracks.length} tracks'),
        ]),
      ),
      Expanded(
        child: ReorderableListView.builder(
          buildDefaultDragHandles: false,
          itemCount: tracks.length,
          onReorderItem: (from, to) {
            final codes = [for (final t in tracks) t.code ?? ''];
            codes.insert(to, codes.removeAt(from));
            runAction(context, () async {
              await ref.read(apiProvider).reorderPlaylist(playlist.name, codes);
              ref.invalidate(playlistProvider(playlist.name));
            });
          },
          itemBuilder: (context, i) => Row(
            key: ValueKey('pl-${tracks[i].id}'),
            children: [
              Expanded(
                child: TrackTile(
                  track: tracks[i],
                  playlistName: playlist.name,
                  onTap: () => player.playTracks(tracks, start: i),
                ),
              ),
              ReorderableDragStartListener(
                index: i,
                child: const Padding(padding: EdgeInsets.only(right: 12), child: Icon(Icons.drag_handle)),
              ),
            ],
          ),
        ),
      ),
    ]);
  }
}
