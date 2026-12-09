import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../providers/app_providers.dart';
import '../../providers/library_providers.dart';
import '../../widgets/common.dart';
import '../../widgets/global_search_bar.dart';
import '../../widgets/track_actions.dart';
import '../browse/browse_screen.dart';
import 'downloads_screen.dart';
import 'liked_screen.dart';
import 'playlist_screen.dart';

class LibraryScreen extends ConsumerWidget {
  const LibraryScreen({super.key});

  Future<void> _createPlaylist(BuildContext context, WidgetRef ref) async {
    final name = await promptForText(context, title: 'New playlist', label: 'Name');
    if (name == null || !context.mounted) return;
    await runAction(context, () async {
      await ref.read(apiProvider).createPlaylist(name, 'mixed');
      ref.invalidate(playlistsProvider);
    });
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final playlists = ref.watch(playlistsProvider);
    final followed = ref.watch(followedProvider);
    final liked = ref.watch(likedProvider);

    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        heroTag: 'new-playlist',
        icon: const Icon(Icons.add),
        label: const Text('Playlist'),
        onPressed: () => _createPlaylist(context, ref),
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: () async {
            ref
              ..invalidate(playlistsProvider)
              ..invalidate(followedProvider)
              ..invalidate(likedProvider);
            await ref.read(playlistsProvider.future);
          },
          child: ListView(children: [
            const GlobalSearchBar(),
            ListTile(
              leading: const _IconTile(icon: Icons.favorite),
              title: const Text('Liked Songs'),
              subtitle: Text(liked.value == null ? 'Your favourites' : '${liked.value!.length} tracks'),
              onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const LikedScreen())),
            ),
            ListTile(
              leading: const _IconTile(icon: Icons.download_done),
              title: const Text('Downloads'),
              subtitle: const Text('Saved on this device · manage storage'),
              onTap: () =>
                  Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const DownloadsScreen())),
            ),
            const SectionHeader(title: 'Playlists'),
            ...switch (playlists) {
              AsyncData(:final value) when value.isEmpty => [
                  const ListTile(title: Text('No playlists yet'), subtitle: Text('Tap "Playlist" to create one.')),
                ],
              AsyncData(:final value) => [
                  for (final p in value)
                    ListTile(
                      leading: Artwork(url: p.artworkUrls.firstOrNull ?? '', size: 52, icon: Icons.queue_music),
                      title: Text(p.name),
                      subtitle: Text('${p.trackCount} tracks · ${p.type}'),
                      onTap: () => Navigator.of(context)
                          .push(MaterialPageRoute<void>(builder: (_) => PlaylistScreen(name: p.name))),
                    ),
                ],
              AsyncError() => [
                  ListTile(
                    leading: const Icon(Icons.cloud_off),
                    title: const Text("Couldn't load playlists"),
                    trailing: TextButton(onPressed: () => ref.invalidate(playlistsProvider), child: const Text('Retry')),
                  ),
                ],
              _ => [const Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator()))],
            },
            const SectionHeader(title: 'Podcasts you follow'),
            ...switch (followed) {
              AsyncData(:final value) when value.isEmpty => [
                  const ListTile(title: Text('Not following any podcasts'), subtitle: Text('Follow one from Browse › Podcasts.')),
                ],
              AsyncData(:final value) => [for (final p in value) PodcastTile(podcast: p)],
              AsyncError() => [const ListTile(leading: Icon(Icons.cloud_off), title: Text("Couldn't load podcasts"))],
              _ => [const SizedBox.shrink()],
            },
            const SizedBox(height: 96),
          ]),
        ),
      ),
    );
  }
}

class _IconTile extends StatelessWidget {
  const _IconTile({required this.icon});

  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      width: 52,
      height: 52,
      decoration: BoxDecoration(color: scheme.primaryContainer, borderRadius: BorderRadius.circular(6)),
      child: Icon(icon, color: scheme.onPrimaryContainer),
    );
  }
}
