import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../providers/app_providers.dart';
import '../../providers/library_providers.dart';
import '../../providers/player_provider.dart';
import '../../widgets/collection_page.dart';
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
    if (playlist case AsyncData(:final value)) {
      final tracks = value.tracks;
      final total = tracks.fold(Duration.zero, (sum, t) => sum + t.duration);
      return CollectionPage(
        kind: value.type == 'podcast' ? 'Podcast playlist' : 'Playlist',
        title: value.name,
        subtitle: [
          '${tracks.length} ${tracks.length == 1 ? 'song' : 'songs'}',
          if (total > Duration.zero) _approx(total),
        ].join(' • '),
        artworkUrl: tracks.where((t) => t.artworkUrl.isNotEmpty).firstOrNull?.artworkUrl ?? '',
        tracks: tracks,
        shuffle: value.type != 'podcast',
        menu: PopupMenuButton<String>(
          icon: const Icon(Icons.more_horiz),
          tooltip: 'More',
          onSelected: (v) => v == 'rename' ? _rename(context, ref) : _delete(context, ref),
          itemBuilder: (_) => const [
            PopupMenuItem(value: 'rename', child: Text('Rename')),
            PopupMenuItem(value: 'delete', child: Text('Delete playlist')),
          ],
        ),
        slivers: [
          if (tracks.isEmpty)
            const SliverToBoxAdapter(
              child: MessageView(
                icon: Icons.queue_music,
                message: 'This playlist is empty. Add songs from any "…" menu.',
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              sliver: SliverReorderableList(
                itemCount: tracks.length,
                onReorderItem: (from, to) {
                  final codes = [for (final t in tracks) t.code ?? ''];
                  codes.insert(to, codes.removeAt(from));
                  runAction(context, () async {
                    await ref.read(apiProvider).reorderPlaylist(value.name, codes);
                    ref.invalidate(playlistProvider(value.name));
                  });
                },
                itemBuilder: (context, i) => TrackTile(
                  key: ValueKey('pl-${tracks[i].id}'),
                  track: tracks[i],
                  leadingNumber: i + 1,
                  playlistName: value.name,
                  onTap: () => ref.read(playerProvider.notifier).playTracks(tracks, start: i),
                  trailingExtra: ReorderableDragStartListener(
                    index: i,
                    child: const Padding(padding: EdgeInsets.all(8), child: Icon(Icons.drag_handle, size: 20)),
                  ),
                ),
              ),
            ),
        ],
      );
    }
    return Scaffold(
      appBar: AppBar(),
      body: AsyncView(
        value: playlist,
        onRetry: () => ref.invalidate(playlistProvider(name)),
        builder: (_) => const SizedBox(),
      ),
    );
  }
}

String _approx(Duration d) => d.inHours > 0
    ? '${d.inHours} hr ${d.inMinutes.remainder(60)} min'
    : '${d.inMinutes} min ${d.inSeconds.remainder(60)} sec';
