import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../models/track.dart';
import '../providers/app_providers.dart';
import '../providers/library_providers.dart';
import '../providers/player_provider.dart';
import '../screens/browse/album_screen.dart';
import '../screens/browse/artist_screen.dart';
import '../screens/browse/podcast_screen.dart';
import '../services/api_client.dart';
import 'common.dart';
import 'upload_songs.dart';

void showMessage(BuildContext context, String text) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text)));
}

Future<void> runAction(BuildContext context, Future<void> Function() action, {String? success}) async {
  try {
    await action();
    if (success != null && context.mounted) showMessage(context, success);
  } on ApiException catch (error) {
    if (context.mounted) showMessage(context, error.message);
  }
}

Future<void> showTrackActions(
  BuildContext context,
  WidgetRef ref,
  Track track, {
  String? playlistName,
  VoidCallback? onChanged,
}) async {
  final api = ref.read(apiProvider);
  final player = ref.read(playerProvider.notifier);
  final artist = track.artist.split(RegExp(r',\s*')).first;

  void changed(Track updated) {
    player.replaceTrack(updated);
    refreshTrackLists(ref);
    onChanged?.call();
  }

  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    useRootNavigator: true,
    builder: (sheetContext) {
      void close() => Navigator.of(sheetContext).pop();
      return SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: Artwork(url: track.artworkUrl, icon: track.isEpisode ? Icons.podcasts : Icons.music_note),
                title: Text(track.title, maxLines: 2, overflow: TextOverflow.ellipsis),
                subtitle: Text([track.subtitle, if (track.code != null) track.code!].join(' · ')),
              ),
              const Divider(),
              ListTile(
                leading: const Icon(Icons.playlist_play),
                title: const Text('Play next'),
                onTap: () {
                  close();
                  showMessage(context, player.playNext(track) ? 'Playing next' : 'Already playing');
                },
              ),
              ListTile(
                leading: const Icon(Icons.queue_music),
                title: const Text('Add to queue'),
                onTap: () {
                  close();
                  showMessage(context, player.addToQueue(track) ? 'Added to queue' : 'Already in queue');
                },
              ),
              if (!track.isEpisode)
                ListTile(
                  leading: const Icon(Icons.sensors),
                  title: const Text('Go to song radio'),
                  subtitle: const Text('This song, then more like it'),
                  onTap: () {
                    close();
                    player.startRadio(track);
                  },
                ),
              ListTile(
                leading: const Icon(Icons.playlist_add),
                title: const Text('Add to playlist'),
                onTap: () {
                  close();
                  showAddToPlaylist(context, ref, track);
                },
              ),
              ListTile(
                leading: Icon(track.liked ? Icons.favorite : Icons.favorite_border),
                title: Text(track.liked ? 'Remove from Liked Songs' : 'Save to Liked Songs'),
                onTap: () {
                  close();
                  runAction(context, () async => changed(await api.setLiked(track.id, liked: !track.liked)));
                },
              ),
              if (track.isUpload)
                ListTile(
                  leading: const Icon(Icons.delete_outline),
                  title: const Text('Delete upload'),
                  onTap: () async {
                    close();
                    if (await deleteUpload(context, ref, track)) changed(track.copyWith(downloaded: false));
                  },
                )
              else if (track.downloaded)
                ListTile(
                  leading: const Icon(Icons.delete_outline),
                  title: const Text('Remove download'),
                  onTap: () {
                    close();
                    runAction(context, () async {
                      await api.deleteDownload(track.id);
                      changed(track.copyWith(downloaded: false));
                    }, success: 'Download removed');
                  },
                )
              else
                ListTile(
                  leading: const Icon(Icons.download),
                  title: const Text('Download'),
                  onTap: () {
                    close();
                    runAction(context, () async {
                      await api.download(track.id);
                      refreshTrackLists(ref);
                    }, success: 'Downloading… see Your Library › Downloads');
                  },
                ),
              if (!track.isEpisode && artist.isNotEmpty)
                ListTile(
                  leading: const Icon(Icons.person_outline),
                  title: Text('Go to $artist'),
                  onTap: () {
                    close();
                    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ArtistScreen(name: artist)));
                  },
                ),
              if (track.albumId.isNotEmpty)
                ListTile(
                  leading: const Icon(Icons.album_outlined),
                  title: const Text('Go to album'),
                  onTap: () {
                    close();
                    Navigator.of(context)
                        .push(MaterialPageRoute<void>(builder: (_) => AlbumScreen(albumId: track.albumId)));
                  },
                ),
              if (track.isEpisode && track.podcastId.isNotEmpty)
                ListTile(
                  leading: const Icon(Icons.podcasts),
                  title: const Text('Go to podcast'),
                  onTap: () {
                    close();
                    Navigator.of(context)
                        .push(MaterialPageRoute<void>(builder: (_) => PodcastScreen(podcastId: track.podcastId)));
                  },
                ),
              if (playlistName != null && track.code != null)
                ListTile(
                  leading: const Icon(Icons.remove_circle_outline),
                  title: const Text('Remove from this playlist'),
                  onTap: () {
                    close();
                    runAction(context, () async {
                      await api.removeFromPlaylist(playlistName, track.code!);
                      refreshTrackLists(ref);
                      ref.invalidate(playlistProvider(playlistName));
                      onChanged?.call();
                    });
                  },
                ),
              ListTile(
                leading: const Icon(Icons.not_interested),
                title: const Text('Not interested'),
                subtitle: const Text('Show less like this in For You'),
                onTap: () {
                  close();
                  runAction(context, () async {
                    await api.notInterested(track.id);
                    ref.read(recommendationsProvider.notifier).dropTrack(track.id);
                    onChanged?.call();
                  }, success: "Got it. You'll see less like this.");
                },
              ),
            ],
          ),
        ),
      );
    },
  );
}

Future<void> showAddToPlaylist(BuildContext context, WidgetRef ref, Track track) async {
  final api = ref.read(apiProvider);
  final playlists = await ref.read(playlistsProvider.future).catchError((Object _) => <Never>[]);
  if (!context.mounted) return;
  final chosen = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    useRootNavigator: true,
    builder: (sheetContext) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          ListTile(
            leading: const Icon(Icons.add),
            title: const Text('New playlist'),
            onTap: () async {
              final name = await promptForText(sheetContext, title: 'New playlist', label: 'Name');
              if (name != null && sheetContext.mounted) Navigator.of(sheetContext).pop('+$name');
            },
          ),
          for (final p in playlists)
            ListTile(
              leading: const Icon(Icons.queue_music),
              title: Text(p.name),
              subtitle: Text('${p.trackCount} tracks'),
              onTap: () => Navigator.of(sheetContext).pop(p.name),
            ),
        ],
      ),
    ),
  );
  if (chosen == null || !context.mounted) return;
  var name = chosen;
  await runAction(context, () async {
    if (chosen.startsWith('+')) {
      name = chosen.substring(1);
      await api.createPlaylist(name, track.isEpisode ? 'podcast' : 'music');
    }
    await api.addToPlaylist(name, track.id);
    refreshTrackLists(ref);
    ref.invalidate(playlistProvider(name));
  }, success: 'Added to $name');
}

Future<String?> promptForText(
  BuildContext context, {
  required String title,
  required String label,
  String initial = '',
}) {
  final controller = TextEditingController(text: initial);
  return showDialog<String>(
    context: context,
    builder: (dialogContext) {
      void submit() {
        final value = controller.text.trim();
        if (value.isNotEmpty) Navigator.of(dialogContext).pop(value);
      }

      return AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: InputDecoration(labelText: label),
          onSubmitted: (_) => submit(),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(dialogContext).pop(), child: const Text('Cancel')),
          FilledButton(onPressed: submit, child: const Text('Save')),
        ],
      );
    },
  ).whenComplete(controller.dispose);
}
