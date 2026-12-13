import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../models/track.dart';
import '../providers/playback_settings.dart';
import '../providers/player_provider.dart';
import 'common.dart';
import 'track_actions.dart';

class TrackTile extends ConsumerStatefulWidget {
  const TrackTile({
    super.key,
    required this.track,
    required this.onTap,
    this.leadingNumber,
    this.playlistName,
    this.onChanged,
    this.showArtwork = true,
    this.trailingExtra,
  });

  final Track track;
  final VoidCallback onTap;
  final int? leadingNumber;

  /// Set when shown inside a playlist, enabling "Remove from playlist".
  final String? playlistName;

  /// Called after an action changed the track (like, download, removal...).
  final VoidCallback? onChanged;
  final bool showArtwork;

  /// Extra widget before the menu button, e.g. a drag handle.
  final Widget? trailingExtra;

  @override
  ConsumerState<TrackTile> createState() => _TrackTileState();
}

class _TrackTileState extends ConsumerState<TrackTile> {
  bool _hover = false;

  void _menu() =>
      showTrackActions(context, ref, widget.track, playlistName: widget.playlistName, onChanged: widget.onChanged);

  @override
  Widget build(BuildContext context) {
    final track = widget.track;
    final isCurrent = ref.watch(playerProvider.select((s) => s.current?.id == track.id));
    final playing = isCurrent && ref.watch(playerProvider.select((s) => s.playing));
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final wide = MediaQuery.sizeOf(context).width >= 700;
    final saved = track.isEpisode ? ref.watch(episodePositionsProvider.select((m) => m[track.id])) : null;

    final meta = <String>[
      if (track.subtitle.isNotEmpty) track.subtitle,
      if (track.isEpisode && track.publishedAt != null) formatDate(track.publishedAt!),
      if (!wide && track.duration > Duration.zero) formatDuration(track.duration),
    ].join(' · ');

    Widget? leading;
    if (widget.leadingNumber != null) {
      leading = SizedBox(
        width: 28,
        child: Center(
          child: _hover
              ? Icon(playing ? Icons.pause : Icons.play_arrow, size: 20, color: scheme.onSurface)
              : isCurrent
              ? Icon(Icons.graphic_eq, size: 18, color: scheme.primary)
              : Text(
                  '${widget.leadingNumber}',
                  style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                ),
        ),
      );
    } else if (widget.showArtwork) {
      leading = Stack(
        alignment: Alignment.center,
        children: [
          Artwork(
            url: track.artworkUrl,
            size: 48,
            radius: 4,
            icon: track.isEpisode ? Icons.podcasts : Icons.music_note,
          ),
          if (_hover || isCurrent)
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(4)),
              child: Icon(
                _hover ? (playing ? Icons.pause : Icons.play_arrow) : Icons.graphic_eq,
                color: _hover ? Colors.white : scheme.primary,
              ),
            ),
        ],
      );
    }

    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Material(
        color: _hover ? scheme.surfaceContainerHigh : Colors.transparent,
        borderRadius: BorderRadius.circular(6),
        child: InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: isCurrent ? () => ref.read(playerProvider.notifier).togglePlay() : widget.onTap,
          onLongPress: _menu,
          onSecondaryTap: _menu,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(
              children: [
                if (leading != null) ...[leading, const SizedBox(width: 12)],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        track.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyLarge?.copyWith(
                          color: isCurrent ? scheme.primary : scheme.onSurface,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          if (track.downloaded) ...[
                            Icon(Icons.arrow_circle_down, size: 15, color: scheme.primary, semanticLabel: 'Downloaded'),
                            const SizedBox(width: 4),
                          ],
                          Flexible(
                            child: Text(
                              meta,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                            ),
                          ),
                        ],
                      ),
                      if (saved != null && track.duration > Duration.zero) ...[
                        const SizedBox(height: 6),
                        SizedBox(
                          width: 120,
                          child: LinearProgressIndicator(
                            value: (saved / track.duration.inSeconds).clamp(0.0, 1.0),
                            minHeight: 3,
                            borderRadius: BorderRadius.circular(2),
                            color: scheme.primary,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (wide && !track.isEpisode && track.album.isNotEmpty)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Text(
                        track.album,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ),
                  ),
                if (track.liked)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Icon(Icons.favorite, size: 18, color: scheme.primary, semanticLabel: 'Liked'),
                  ),
                if (wide && track.duration > Duration.zero)
                  SizedBox(
                    width: 56,
                    child: Text(
                      formatDuration(track.duration),
                      textAlign: TextAlign.right,
                      style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                  ),
                Opacity(
                  opacity: _hover || !wide ? 1 : 0,
                  child: IconButton(icon: const Icon(Icons.more_horiz), tooltip: 'More', onPressed: _menu),
                ),
                ?widget.trailingExtra,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// A list of tracks where tapping one plays the whole list from that point.
class TrackList extends ConsumerWidget {
  const TrackList({super.key, required this.tracks, this.numbered = false, this.playlistName, this.onChanged});

  final List<Track> tracks;
  final bool numbered;
  final String? playlistName;
  final VoidCallback? onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 8),
    child: Column(
      children: [
        for (var i = 0; i < tracks.length; i++)
          TrackTile(
            track: tracks[i],
            leadingNumber: numbered ? i + 1 : null,
            playlistName: playlistName,
            onChanged: onChanged,
            onTap: () => ref.read(playerProvider.notifier).playTracks(tracks, start: i),
          ),
      ],
    ),
  );
}
