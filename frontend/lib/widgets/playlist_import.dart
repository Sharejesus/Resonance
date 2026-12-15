import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../models/collections.dart';
import '../providers/app_providers.dart';
import '../providers/library_providers.dart';
import '../screens/library/playlist_screen.dart';
import '../screens/shell_nav.dart';
import '../services/api_client.dart';
import 'library_items.dart' show createPlaylist;
import 'track_actions.dart';
import 'upload_songs.dart';

final _spotify = RegExp(r'open\.spotify\.com/(?:intl-[\w-]+/)?(?:embed/)?(?:playlist|album)/[A-Za-z0-9]+');
final _youtube = RegExp(r'(?:youtube\.com|youtu\.be)/.*[?&]list=[\w-]+');
final _soundcloud = RegExp(r'soundcloud\.com/[^/\s]+/sets/');

/// Whether [text] is a playlist (or album) link Resonance can import.
bool isPlaylistLink(String text) {
  final t = text.trim();
  return _spotify.hasMatch(t) || _youtube.hasMatch(t) || _soundcloud.hasMatch(t);
}

/// The Library's "+" button: a new empty playlist, or one copied from another service.
Future<void> showCreateMenu(BuildContext context, WidgetRef ref) async {
  final choice = await showModalBottomSheet<String>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.playlist_add),
            title: const Text('Create playlist'),
            subtitle: const Text('Start an empty playlist'),
            onTap: () => Navigator.of(sheetContext).pop('create'),
          ),
          ListTile(
            leading: const Icon(Icons.download_for_offline_outlined),
            title: const Text('Import playlist'),
            subtitle: const Text('From a Spotify, YouTube Music, YouTube or SoundCloud link'),
            onTap: () => Navigator.of(sheetContext).pop('import'),
          ),
          ListTile(
            leading: const Icon(Icons.upload_file),
            title: const Text('Upload songs'),
            subtitle: const Text('Audio files from this computer, kept in Downloads'),
            onTap: () => Navigator.of(sheetContext).pop('upload'),
          ),
        ],
      ),
    ),
  );
  if (!context.mounted) return;
  if (choice == 'create') return createPlaylist(context, ref);
  if (choice == 'import') return importPlaylist(context, ref);
  if (choice == 'upload') return uploadSongs(context, ref);
}

/// Asks for a playlist link (pre-filled from [url] or the clipboard), imports it and opens it.
Future<void> importPlaylist(BuildContext context, WidgetRef ref, {String? url}) async {
  var initial = url ?? '';
  if (initial.isEmpty) {
    final clip = (await Clipboard.getData(Clipboard.kTextPlain))?.text ?? '';
    if (isPlaylistLink(clip)) initial = clip.trim();
  }
  if (!context.mounted) return;
  final result = await showDialog<PlaylistImport>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _ImportDialog(initialUrl: initial),
  );
  if (result == null || !context.mounted) return;
  ref.invalidate(playlistsProvider);
  final parts = [
    'Imported ${result.added} song${result.added == 1 ? '' : 's'} into "${result.playlist.name}"',
    if (result.duplicates > 0) '${result.duplicates} duplicate${result.duplicates == 1 ? '' : 's'} skipped',
  ];
  showMessage(context, parts.join(' · '));
  if (result.truncated && context.mounted) {
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(Icons.info_outline),
        title: const Text('Only part of the playlist'),
        content: Text(
          result.source == 'spotify'
              ? 'Spotify only shares the first 100 songs of a playlist without an API key. '
                    'To import whole playlists, start Resonance with SPOTIFY_CLIENT_ID and '
                    'SPOTIFY_CLIENT_SECRET set (a free app at developer.spotify.com).'
              : 'Very long playlists are imported up to their first 1000 songs.',
        ),
        actions: [FilledButton(onPressed: () => Navigator.of(dialogContext).pop(), child: const Text('OK'))],
      ),
    );
  }
  openInShell(ref, PlaylistScreen(name: result.playlist.name));
}

class _ImportDialog extends ConsumerStatefulWidget {
  const _ImportDialog({required this.initialUrl});

  final String initialUrl;

  @override
  ConsumerState<_ImportDialog> createState() => _ImportDialogState();
}

class _ImportDialogState extends ConsumerState<_ImportDialog> {
  late final _url = TextEditingController(text: widget.initialUrl);
  final _name = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _url.addListener(() => setState(() => _error = null));
  }

  @override
  void dispose() {
    _url.dispose();
    _name.dispose();
    super.dispose();
  }

  bool get _valid => isPlaylistLink(_url.text);

  Future<void> _import() async {
    if (!_valid || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await ref.read(apiProvider).importPlaylist(_url.text.trim(), name: _name.text.trim());
      if (mounted) Navigator.of(context).pop(result);
    } on ApiException catch (error) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = error.message;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      icon: const Icon(Icons.download_for_offline_outlined),
      title: const Text('Import playlist'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460, minWidth: 320),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Paste a link to a playlist or album from Spotify, YouTube Music, YouTube or SoundCloud. '
              'It must be public.',
              style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
            const SizedBox(height: 16),
            TextField(
              controller: _url,
              autofocus: widget.initialUrl.isEmpty,
              enabled: !_busy,
              decoration: InputDecoration(
                labelText: 'Playlist link',
                hintText: 'https://open.spotify.com/playlist/…',
                prefixIcon: const Icon(Icons.link),
                errorText: _url.text.isNotEmpty && !_valid ? "That isn't a playlist or album link" : null,
              ),
              onSubmitted: (_) => _import(),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _name,
              enabled: !_busy,
              decoration: const InputDecoration(
                labelText: 'Name (optional)',
                helperText: 'Leave empty to keep the original name',
              ),
              onSubmitted: (_) => _import(),
            ),
            if (_busy) ...[
              const SizedBox(height: 20),
              const LinearProgressIndicator(),
              const SizedBox(height: 8),
              Text('Importing… long playlists can take a minute.', style: theme.textTheme.bodySmall),
            ],
            if (_error != null) ...[
              const SizedBox(height: 16),
              Text(_error!, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.error)),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.of(context).pop(), child: const Text('Cancel')),
        FilledButton(onPressed: _valid && !_busy ? _import : null, child: const Text('Import')),
      ],
    );
  }
}
