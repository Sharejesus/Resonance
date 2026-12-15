import 'dart:async';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../models/track.dart';
import '../providers/app_providers.dart';
import '../providers/library_providers.dart';
import '../providers/player_provider.dart';
import '../services/api_client.dart';
import 'track_actions.dart';
import 'track_tile.dart';
import 'upload_songs.dart';

/// Songs like the ones in a playlist, for its "Recommended" list. [round] picks another seed song
/// so Refresh shows different suggestions.
final playlistSuggestionsProvider = FutureProvider.autoDispose.family<List<Track>, (String, int)>((ref, key) async {
  final (name, round) = key;
  // Read, not watched: adding a song must not reload the whole list.
  final playlist = await ref.read(playlistProvider(name).future);
  final songs = playlist.tracks.where((t) => !t.isEpisode).toList();
  if (songs.isEmpty) return const [];
  // Like Spotify, mix a few songs from the playlist (always one of the latest additions, which say
  // most about where it's going) so the suggestions aren't all one artist.
  final rng = Random(round);
  final recent = songs.length > 8 ? songs.sublist(songs.length - 8) : songs;
  final seeds = <Track>{recent[(recent.length - 1 - round) % recent.length]};
  for (var tries = 0; seeds.length < min(3, songs.length) && tries < 20; tries++) {
    seeds.add(songs[rng.nextInt(songs.length)]);
  }
  final api = ref.read(apiProvider);
  final exclude = [for (final t in songs.reversed.take(300)) t.id];
  final lists = await Future.wait([
    for (final seed in seeds)
      api.radio(seed.id, limit: 12, exclude: exclude).then((l) => l, onError: (Object _) => <Track>[]),
  ]);
  // Take turns between the seeds' lists, skipping other copies of a song already picked.
  final picked = <Track>[];
  for (var i = 0; lists.any((l) => i < l.length); i++) {
    for (final list in lists) {
      if (i < list.length && !picked.any((t) => t.sameSong(list[i]))) picked.add(list[i]);
    }
  }
  return picked;
});

/// The "Let's find something for your playlist" section at the bottom of a playlist: a song search
/// and recommendations, each with an Add button.
class PlaylistAdder extends ConsumerStatefulWidget {
  const PlaylistAdder({super.key, required this.name, required this.tracks});

  final String name;
  final List<Track> tracks;

  @override
  ConsumerState<PlaylistAdder> createState() => PlaylistAdderState();
}

class PlaylistAdderState extends ConsumerState<PlaylistAdder> {
  final _query = TextEditingController();
  final _focus = FocusNode();
  final _searchTitle = GlobalKey();
  Timer? _debounce;
  bool _searchOpen = false;
  bool _searching = false;
  String? _searchError;
  List<Track> _results = const [];
  int _round = 0;

  /// Songs added from here this visit, shown as "Added" until the playlist reloads.
  final Set<String> _adding = {};

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Opens the search box, scrolls to it and focuses it (the header's "Add songs" button).
  void openSearch() {
    setState(() => _searchOpen = true);
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      // Focus first: focusing scrolls just enough to show the field, which would cut short the
      // scroll below.
      _focus.requestFocus();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final title = _searchTitle.currentContext;
      if (title == null || !title.mounted) return;
      // Near the top, leaving room below for the results.
      await Scrollable.ensureVisible(title, duration: const Duration(milliseconds: 350), alignment: 0.05);
    });
  }

  void _onQuery(String text) {
    _debounce?.cancel();
    if (text.trim().length < 2) {
      setState(() {
        _results = const [];
        _searching = false;
        _searchError = null;
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 450), () => _search(text.trim()));
  }

  Future<void> _search(String query) async {
    setState(() {
      _searching = true;
      _searchError = null;
    });
    try {
      final results = await ref.read(apiProvider).search(query, type: 'songs');
      if (!mounted || _query.text.trim() != query) return;
      setState(() {
        _results = results.songs.take(12).toList();
        _searching = false;
      });
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _searching = false;
        _searchError = error.message;
      });
    }
  }

  bool _inPlaylist(Track track) => widget.tracks.any((t) => t.id == track.id || t.sameSong(track));

  Future<void> _add(Track track) async {
    setState(() => _adding.add(track.id));
    await runAction(context, () async {
      try {
        await ref.read(apiProvider).addToPlaylist(widget.name, track.id);
      } on ApiException {
        if (mounted) setState(() => _adding.remove(track.id));
        rethrow;
      }
      ref.invalidate(playlistProvider(widget.name));
      ref.invalidate(playlistsProvider);
    }, success: 'Added to ${widget.name}');
  }

  /// YouTube Music-style upload: audio files from this computer, straight into this playlist.
  /// [compact] is the small link next to "Find more"; otherwise a tile beside the search box.
  Widget _uploadButton({bool compact = false}) {
    void upload() => uploadSongs(context, ref, playlist: widget.name);
    if (compact) {
      return TextButton.icon(
        onPressed: upload,
        icon: const Icon(Icons.upload_rounded),
        label: const Text('Upload from this computer'),
      );
    }
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 380),
      child: Material(
        color: scheme.primary.withValues(alpha: 0.10),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(color: scheme.primary.withValues(alpha: 0.45)),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: upload,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 16, 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                CircleAvatar(
                  radius: 20,
                  backgroundColor: scheme.primary,
                  foregroundColor: scheme.onPrimary,
                  child: const Icon(Icons.upload_rounded),
                ),
                const SizedBox(width: 12),
                Flexible(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Upload from this computer',
                        style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                      ),
                      Text(
                        'MP3, M4A, FLAC, OGG, WAV and more',
                        style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _row(Track track) {
    final added = _adding.contains(track.id) || _inPlaylist(track);
    return TrackTile(
      key: ValueKey('add-${track.id}'),
      track: track,
      onTap: () => ref.read(playerProvider.notifier).playTracks([track]),
      // Fixed width, so the row doesn't shift when "Add" turns into "Added".
      trailingExtra: Container(
        width: 112,
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: added
            ? const Chip(avatar: Icon(Icons.check, size: 16), label: Text('Added'))
            : OutlinedButton(onPressed: () => _add(track), child: const Text('Add')),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final empty = widget.tracks.isEmpty;
    final showSearch = empty || _searchOpen;
    final suggestions = empty ? null : ref.watch(playlistSuggestionsProvider((widget.name, _round)));

    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 24, 8, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Divider(indent: 12, endIndent: 12),
          if (showSearch) ...[
            Padding(
              key: _searchTitle,
              padding: const EdgeInsets.fromLTRB(12, 16, 4, 0),
              child: Row(
                children: [
                  Expanded(child: Text("Let's find something for your playlist", style: theme.textTheme.titleLarge)),
                  if (!empty)
                    IconButton(
                      tooltip: 'Close search',
                      icon: const Icon(Icons.close),
                      onPressed: () => setState(() {
                        _searchOpen = false;
                        _query.clear();
                        _results = const [];
                      }),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
              child: Wrap(
                spacing: 12,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 420),
                    child: TextField(
                      controller: _query,
                      focusNode: _focus,
                      onChanged: _onQuery,
                      onSubmitted: (q) => q.trim().length >= 2 ? _search(q.trim()) : null,
                      decoration: InputDecoration(
                        hintText: 'Search for songs',
                        prefixIcon: const Icon(Icons.search),
                        filled: true,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide.none),
                        suffixIcon: _searching
                            ? const Padding(
                                padding: EdgeInsets.all(14),
                                child: SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                              )
                            : null,
                      ),
                    ),
                  ),
                  _uploadButton(),
                ],
              ),
            ),
            if (_searchError != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                child: Text(_searchError!, style: TextStyle(color: theme.colorScheme.error)),
              ),
            // Keeps room for results below the box, so the page can scroll it near the top.
            ConstrainedBox(
              constraints: BoxConstraints(minHeight: empty ? 0 : MediaQuery.sizeOf(context).height * 0.5),
              child: Column(children: [for (final t in _results) _row(t)]),
            ),
          ] else
            Align(
              alignment: Alignment.centerRight,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                child: Wrap(
                  spacing: 8,
                  children: [
                    _uploadButton(compact: true),
                    TextButton(onPressed: openSearch, child: const Text('Find more')),
                  ],
                ),
              ),
            ),
          if (suggestions != null) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 24, 12, 0),
              child: Text('Recommended', style: theme.textTheme.titleLarge),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 2, 12, 8),
              child: Text(
                'Based on the songs in this playlist',
                style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ),
            switch (suggestions) {
              AsyncData(:final value) => _suggestionList(value),
              AsyncError(:final error) => Padding(
                padding: const EdgeInsets.all(12),
                child: Text(error is ApiException ? error.message : "Couldn't load recommendations."),
              ),
              _ => const Padding(
                padding: EdgeInsets.all(24),
                child: Center(child: CircularProgressIndicator()),
              ),
            },
            Align(
              alignment: Alignment.centerRight,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
                child: TextButton(onPressed: () => setState(() => _round++), child: const Text('Refresh')),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _suggestionList(List<Track> all) {
    // Songs added from here stay (as "Added") until Refresh, so the list doesn't jump around.
    final shown = all.where((t) => _adding.contains(t.id) || !_inPlaylist(t)).take(10).toList();
    if (shown.isEmpty) {
      return const Padding(padding: EdgeInsets.all(12), child: Text('No more suggestions right now. Try Refresh.'));
    }
    return Column(children: [for (final t in shown) _row(t)]);
  }
}
