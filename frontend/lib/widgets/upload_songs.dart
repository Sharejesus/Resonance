import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../models/track.dart';
import '../providers/app_providers.dart';
import '../providers/library_providers.dart';
import '../services/api_client.dart';
import '../providers/player_provider.dart';
import 'common.dart';
import 'track_actions.dart';

/// Audio formats the player can play, offered in the file picker.
const audioExtensions = [
  'mp3', 'm4a', 'aac', 'flac', 'ogg', 'oga', 'opus', 'wav', 'wma', 'aiff', 'aif', 'alac', 'webm', //
];

/// Picks audio files on this computer and adds them, like YouTube Music's uploads: each file is
/// copied into Resonance (so it keeps working if the original moves) and plays offline.
/// With [playlist], the songs are also added to that playlist. Progress and results show in
/// one dialog, file by file.
Future<void> uploadSongs(BuildContext context, WidgetRef ref, {String? playlist}) async {
  final files = await openFiles(
    acceptedTypeGroups: const [XTypeGroup(label: 'Audio files', extensions: audioExtensions)],
    confirmButtonText: playlist == null ? 'Upload' : 'Add to playlist',
  );
  if (files.isEmpty || !context.mounted) return;
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _UploadDialog(paths: [for (final f in files) f.path], playlist: playlist),
  );
}

enum _Status { waiting, adding, added, inPlaylist, failed }

class _Item {
  _Item(this.path);

  final String path;
  _Status status = _Status.waiting;
  Track? track;
  String error = '';

  String get fileName => path.split(RegExp(r'[/\\]')).last;
}

class _UploadDialog extends ConsumerStatefulWidget {
  const _UploadDialog({required this.paths, this.playlist});

  final List<String> paths;
  final String? playlist;

  @override
  ConsumerState<_UploadDialog> createState() => _UploadDialogState();
}

class _UploadDialogState extends ConsumerState<_UploadDialog> {
  late final List<_Item> _items = [for (final p in widget.paths) _Item(p)];
  bool _done = false;

  @override
  void initState() {
    super.initState();
    unawaited(_run());
  }

  /// One file at a time, so each row shows its own progress and result.
  Future<void> _run() async {
    final api = ref.read(apiProvider);
    for (final item in _items) {
      if (!mounted) return;
      setState(() => item.status = _Status.adding);
      try {
        final result = await api.uploadFiles([item.path], playlist: widget.playlist ?? '');
        item.track = result.tracks.firstOrNull;
        if (result.failed.isNotEmpty) {
          item
            ..status = _Status.failed
            ..error = result.failed.first.$2;
        } else {
          item.status = widget.playlist != null && result.duplicates > 0 ? _Status.inPlaylist : _Status.added;
        }
      } on ApiException catch (error) {
        item
          ..status = _Status.failed
          // The backend says "<file>: <reason>"; the row already shows the file.
          ..error = error.message.startsWith('${item.fileName}: ')
              ? error.message.substring(item.fileName.length + 2)
              : error.message;
      }
      if (mounted) setState(() {});
    }
    refreshTrackLists(ref);
    if (widget.playlist != null) ref.invalidate(playlistProvider(widget.playlist!));
    if (mounted) setState(() => _done = true);
  }

  int get _finished => _items.where((i) => i.status.index >= _Status.added.index).length;

  List<Track> get _playable => [
    for (final i in _items)
      if (i.track != null && i.status != _Status.failed) i.track!,
  ];

  String get _title {
    final where = widget.playlist ?? 'Your Library';
    if (!_done) return 'Uploading to $where';
    final nothingNew = _items.every((i) => i.status == _Status.inPlaylist);
    return nothingNew ? 'Already in $where' : 'Uploaded to $where';
  }

  String get _subtitle {
    String songs(int n) => '$n ${n == 1 ? 'song' : 'songs'}';
    if (!_done) return '$_finished of ${songs(_items.length)}';
    final added = _items.where((i) => i.status == _Status.added).length;
    final already = _items.where((i) => i.status == _Status.inPlaylist).length;
    final failed = _items.where((i) => i.status == _Status.failed).length;
    return [
      '${songs(added)} added',
      if (already > 0) '$already already there',
      if (failed > 0) '$failed not added',
      if (widget.playlist == null && added > 0) 'find them in Downloads',
    ].join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final progress = _items.isEmpty ? 1.0 : _finished / _items.length;
    return PopScope(
      canPop: _done,
      child: Dialog(
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520, maxHeight: 620),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.fromLTRB(24, 24, 24, 20),
                color: Color.alphaBlend(scheme.primary.withValues(alpha: 0.18), scheme.surfaceContainerHigh),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        AnimatedSwitcher(
                          duration: const Duration(milliseconds: 300),
                          child: CircleAvatar(
                            key: ValueKey(_done),
                            radius: 24,
                            backgroundColor: scheme.primary,
                            foregroundColor: scheme.onPrimary,
                            child: Icon(_done ? Icons.check_rounded : Icons.upload_rounded, size: 28),
                          ),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _title,
                                style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 2),
                              Text(
                                _subtitle,
                                style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: TweenAnimationBuilder<double>(
                        tween: Tween(end: progress),
                        duration: const Duration(milliseconds: 300),
                        builder: (_, value, _) => LinearProgressIndicator(
                          value: value,
                          minHeight: 6,
                          backgroundColor: scheme.onSurface.withValues(alpha: 0.12),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  itemCount: _items.length,
                  itemBuilder: (_, i) => _row(context, _items[i]),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    if (_done && _playable.isNotEmpty)
                      TextButton.icon(
                        onPressed: () {
                          ref.read(playerProvider.notifier).playTracks(_playable);
                          Navigator.of(context).pop();
                        },
                        icon: const Icon(Icons.play_arrow_rounded),
                        label: const Text('Play'),
                      ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: _done ? () => Navigator.of(context).pop() : null,
                      child: Text(_done ? 'Done' : 'Uploading…'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _row(BuildContext context, _Item item) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final track = item.track;
    final (String subtitle, Color? color) = switch (item.status) {
      _Status.waiting => ('Waiting…', null),
      _Status.adding => ('Adding…', null),
      _Status.added => (track?.artist.isNotEmpty ?? false ? track!.artist : 'Unknown artist', null),
      _Status.inPlaylist => ('Already in this playlist', null),
      _Status.failed => (item.error, scheme.error),
    };
    final Widget trailing = switch (item.status) {
      _Status.waiting => Icon(Icons.schedule_rounded, color: scheme.onSurfaceVariant.withValues(alpha: 0.5)),
      _Status.adding => const SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2.5)),
      _Status.added => Icon(Icons.check_circle_rounded, color: scheme.primary),
      _Status.inPlaylist => Icon(Icons.check_circle_outline_rounded, color: scheme.onSurfaceVariant),
      _Status.failed => Icon(Icons.error_rounded, color: scheme.error),
    };
    return AnimatedOpacity(
      duration: const Duration(milliseconds: 250),
      opacity: item.status == _Status.waiting ? 0.55 : 1,
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 24),
        leading: track != null
            ? Artwork(url: track.artworkUrl, size: 44)
            : Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Icon(Icons.audio_file_rounded, color: scheme.onSurfaceVariant),
              ),
        title: Text(track?.title ?? item.fileName, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: Text(
          subtitle,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: color == null ? null : TextStyle(color: color),
        ),
        trailing: AnimatedSwitcher(duration: const Duration(milliseconds: 250), child: trailing),
      ),
    );
  }
}

/// Asks, then deletes Resonance's copy of an uploaded song. The original file is never touched.
Future<bool> deleteUpload(BuildContext context, WidgetRef ref, Track track) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text('Delete "${track.title}"?'),
      content: const Text(
        "Resonance's copy of this uploaded song is deleted. The original file on your computer isn't touched.",
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(dialogContext).pop(false), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.of(dialogContext).pop(true), child: const Text('Delete')),
      ],
    ),
  );
  if (confirmed != true || !context.mounted) return false;
  var done = false;
  await runAction(context, () async {
    await ref.read(apiProvider).deleteDownload(track.id);
    done = true;
    refreshTrackLists(ref);
  }, success: 'Upload deleted');
  return done;
}
