import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../models/collections.dart';
import '../models/track.dart';
import '../providers/app_providers.dart';
import '../providers/library_providers.dart';
import '../providers/player_provider.dart';
import '../screens/browse/podcast_screen.dart';
import '../screens/library/downloads_screen.dart';
import '../screens/library/history_screen.dart';
import '../screens/library/liked_screen.dart';
import '../screens/library/playlist_screen.dart';
import '../screens/library/stats_screen.dart';
import 'common.dart';
import 'track_actions.dart';

enum LibraryFilter { all, playlists, podcasts, downloaded }

enum LibrarySort { recents, alphabetical }

class LibraryView {
  const LibraryView({
    this.filter = LibraryFilter.all,
    this.sort = LibrarySort.recents,
    this.grid = false,
    this.query = '',
  });

  final LibraryFilter filter;
  final LibrarySort sort;
  final bool grid;
  final String query;

  LibraryView copyWith({LibraryFilter? filter, LibrarySort? sort, bool? grid, String? query}) => LibraryView(
    filter: filter ?? this.filter,
    sort: sort ?? this.sort,
    grid: grid ?? this.grid,
    query: query ?? this.query,
  );
}

class LibraryViewNotifier extends Notifier<LibraryView> {
  @override
  LibraryView build() {
    final prefs = ref.watch(prefsProvider);
    return LibraryView(
      sort: prefs.getString('library_sort') == 'alphabetical' ? LibrarySort.alphabetical : LibrarySort.recents,
      grid: prefs.getBool('library_grid') ?? false,
    );
  }

  void set(LibraryView view) {
    state = view;
    final prefs = ref.read(prefsProvider);
    prefs.setString('library_sort', view.sort.name);
    prefs.setBool('library_grid', view.grid);
  }
}

final libraryViewProvider = NotifierProvider<LibraryViewNotifier, LibraryView>(LibraryViewNotifier.new);

/// One entry in Your Library.
class LibraryEntry {
  const LibraryEntry({
    required this.title,
    required this.subtitle,
    required this.open,
    this.artworkUrl = '',
    this.icon,
    this.color,
    this.circle = false,
    this.pinned = false,
    this.badge = 0,
    this.play,
  });

  final String title;
  final String subtitle;
  final String artworkUrl;
  final IconData? icon;
  final Color? color;
  final bool circle;
  final bool pinned;
  final int badge;
  final Widget Function() open;
  final Future<List<Track>> Function()? play;
}

List<LibraryEntry> libraryEntries(WidgetRef ref, LibraryView view) {
  final liked = ref.watch(likedProvider).value ?? const <Track>[];
  final playlists = ref.watch(playlistsProvider).value ?? const <PlaylistSummary>[];
  final podcasts = ref.watch(followedProvider).value ?? const <Podcast>[];
  final api = ref.read(apiProvider);

  final pinned = <LibraryEntry>[
    if (view.filter == LibraryFilter.all || view.filter == LibraryFilter.playlists)
      LibraryEntry(
        title: 'Liked Songs',
        subtitle: 'Playlist • ${liked.length} ${liked.length == 1 ? 'song' : 'songs'}',
        icon: Icons.favorite,
        color: const Color(0xFF5B3FD6),
        pinned: true,
        open: () => const LikedScreen(),
        play: () async => ref.read(likedProvider.future),
      ),
    if (view.filter == LibraryFilter.all || view.filter == LibraryFilter.downloaded)
      LibraryEntry(
        title: 'Downloads',
        subtitle: 'Saved on this device',
        icon: Icons.arrow_circle_down,
        color: const Color(0xFF1E7F6E),
        pinned: true,
        open: () => const DownloadsScreen(),
      ),
    if (view.filter == LibraryFilter.all)
      LibraryEntry(
        title: 'Recently played',
        subtitle: 'Your listening history',
        icon: Icons.history,
        color: const Color(0xFF8A5A1E),
        pinned: true,
        open: () => const HistoryScreen(),
        play: () => api.history(limit: 50),
      ),
    if (view.filter == LibraryFilter.all)
      LibraryEntry(
        title: 'Your listening stats',
        subtitle: 'Top songs, artists and minutes',
        icon: Icons.insights,
        color: const Color(0xFF9C2F6B),
        pinned: true,
        open: () => const StatsScreen(),
      ),
  ];

  var rest = <LibraryEntry>[
    if (view.filter == LibraryFilter.all || view.filter == LibraryFilter.playlists)
      for (final p in playlists)
        LibraryEntry(
          title: p.name,
          subtitle: 'Playlist • ${p.trackCount} ${p.trackCount == 1 ? 'song' : 'songs'}',
          artworkUrl: p.artworkUrls.firstOrNull ?? '',
          icon: Icons.queue_music,
          open: () => PlaylistScreen(name: p.name),
          play: () async => (await api.playlist(p.name)).tracks,
        ),
    if (view.filter == LibraryFilter.all || view.filter == LibraryFilter.podcasts)
      for (final p in podcasts)
        LibraryEntry(
          title: p.name,
          subtitle: 'Podcast • ${p.author.isEmpty ? '${p.episodeCount} episodes' : p.author}',
          artworkUrl: p.artworkUrl,
          icon: Icons.podcasts,
          badge: p.newEpisodes,
          open: () => PodcastScreen(podcastId: p.id),
        ),
  ];
  if (view.sort == LibrarySort.alphabetical) {
    rest = [...rest]..sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
  }
  final q = view.query.trim().toLowerCase();
  final all = [...pinned, ...rest];
  return q.isEmpty ? all : all.where((e) => e.title.toLowerCase().contains(q)).toList();
}

Future<void> createPlaylist(BuildContext context, WidgetRef ref) async {
  final name = await promptForText(context, title: 'Create playlist', label: 'Name');
  if (name == null || !context.mounted) return;
  await runAction(context, () async {
    await ref.read(apiProvider).createPlaylist(name, 'mixed');
    ref.invalidate(playlistsProvider);
  }, success: 'Created "$name"');
}

/// Filter chips, sort and view switch for Your Library.
class LibraryControls extends ConsumerWidget {
  const LibraryControls({super.key, this.showGridToggle = true});

  final bool showGridToggle;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final view = ref.watch(libraryViewProvider);
    final notifier = ref.read(libraryViewProvider.notifier);
    Widget chip(String label, LibraryFilter filter) => Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(
        label: Text(label),
        selected: view.filter == filter,
        onSelected: (on) => notifier.set(view.copyWith(filter: on ? filter : LibraryFilter.all)),
      ),
    );
    return Column(
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              chip('Playlists', LibraryFilter.playlists),
              chip('Podcasts', LibraryFilter.podcasts),
              chip('Downloaded', LibraryFilter.downloaded),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 4, 4, 0),
          child: Row(
            children: [
              TextButton.icon(
                icon: const Icon(Icons.swap_vert, size: 18),
                label: Text(view.sort == LibrarySort.recents ? 'Recents' : 'Alphabetical'),
                onPressed: () => notifier.set(
                  view.copyWith(
                    sort: view.sort == LibrarySort.recents ? LibrarySort.alphabetical : LibrarySort.recents,
                  ),
                ),
              ),
              const Spacer(),
              if (showGridToggle)
                IconButton(
                  tooltip: view.grid ? 'List view' : 'Grid view',
                  icon: Icon(view.grid ? Icons.view_list : Icons.grid_view),
                  onPressed: () => notifier.set(view.copyWith(grid: !view.grid)),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Library rows for the sidebar and the Library tab.
class LibraryEntryTile extends ConsumerWidget {
  const LibraryEntryTile({super.key, required this.entry, required this.onOpen, this.dense = false});

  final LibraryEntry entry;
  final void Function(Widget page) onOpen;
  final bool dense;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final size = dense ? 48.0 : 64.0;
    final art = entry.artworkUrl.isEmpty && entry.icon != null && (entry.pinned || entry.color != null)
        ? GradientIcon(
            icon: entry.icon!,
            color: entry.color ?? Theme.of(context).colorScheme.primaryContainer,
            size: size,
          )
        : Artwork(
            url: entry.artworkUrl,
            size: size,
            radius: entry.circle ? size / 2 : 4,
            icon: entry.icon ?? Icons.queue_music,
          );
    return ListTile(
      contentPadding: EdgeInsets.symmetric(horizontal: dense ? 8 : 16, vertical: dense ? 0 : 2),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      hoverColor: Theme.of(context).colorScheme.surfaceContainerHigh,
      leading: art,
      title: Text(
        entry.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontWeight: FontWeight.w600),
      ),
      subtitle: Row(
        children: [
          if (entry.pinned) ...[
            Icon(Icons.push_pin, size: 13, color: Theme.of(context).colorScheme.primary),
            const SizedBox(width: 4),
          ],
          Expanded(child: Text(entry.subtitle, maxLines: 1, overflow: TextOverflow.ellipsis)),
        ],
      ),
      trailing: entry.badge > 0 ? Badge(label: Text('${entry.badge}')) : null,
      onTap: () => onOpen(entry.open()),
    );
  }
}

class LibraryGridCard extends ConsumerWidget {
  const LibraryGridCard({super.key, required this.entry, required this.onOpen, required this.size});

  final LibraryEntry entry;
  final void Function(Widget page) onOpen;
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (entry.artworkUrl.isEmpty && entry.icon != null && entry.pinned) {
      return GestureDetector(
        onTap: () => onOpen(entry.open()),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              GradientIcon(icon: entry.icon!, color: entry.color!, size: size, radius: 6),
              const SizedBox(height: 8),
              Text(
                entry.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleSmall,
              ),
              Text(
                entry.subtitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      );
    }
    return MediaCard(
      title: entry.title,
      subtitle: entry.subtitle,
      artworkUrl: entry.artworkUrl,
      icon: entry.icon ?? Icons.queue_music,
      size: size,
      circle: entry.circle,
      onTap: () => onOpen(entry.open()),
      onPlay: entry.play == null
          ? null
          : () async {
              final tracks = await entry.play!();
              if (tracks.isNotEmpty) await ref.read(playerProvider.notifier).playTracks(tracks);
            },
    );
  }
}
