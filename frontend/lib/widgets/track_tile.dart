import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../models/track.dart';
import '../providers/player_provider.dart';
import 'common.dart';
import 'track_actions.dart';

class TrackTile extends ConsumerWidget {
  const TrackTile({
    super.key,
    required this.track,
    required this.onTap,
    this.leadingNumber,
    this.playlistName,
    this.onChanged,
    this.showArtwork = true,
  });

  final Track track;
  final VoidCallback onTap;
  final int? leadingNumber;

  /// Set when shown inside a playlist, enabling "Remove from playlist".
  final String? playlistName;

  /// Called after an action changed the track (like, download, removal...).
  final VoidCallback? onChanged;
  final bool showArtwork;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isCurrent = ref.watch(playerProvider.select((s) => s.current?.id == track.id));
    final scheme = Theme.of(context).colorScheme;
    final meta = <String>[
      if (track.subtitle.isNotEmpty) track.subtitle,
      if (track.isEpisode && track.publishedAt != null) formatDate(track.publishedAt!),
      if (track.duration > Duration.zero) formatDuration(track.duration),
    ].join(' · ');
    return ListTile(
      onTap: onTap,
      onLongPress: () => showTrackActions(context, ref, track, playlistName: playlistName, onChanged: onChanged),
      leading: leadingNumber != null
          ? SizedBox(width: 32, child: Center(child: Text('$leadingNumber')))
          : showArtwork
              ? Artwork(url: track.artworkUrl, icon: track.isEpisode ? Icons.podcasts : Icons.music_note)
              : null,
      title: Text(
        track.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: isCurrent ? TextStyle(color: scheme.primary, fontWeight: FontWeight.w600) : null,
      ),
      subtitle: Row(children: [
        if (track.downloaded) ...[
          Icon(Icons.download_done, size: 14, color: scheme.primary, semanticLabel: 'Downloaded'),
          const SizedBox(width: 4),
        ],
        if (track.liked) ...[
          Icon(Icons.favorite, size: 14, color: scheme.primary, semanticLabel: 'Liked'),
          const SizedBox(width: 4),
        ],
        Expanded(child: Text(meta, maxLines: 1, overflow: TextOverflow.ellipsis)),
        const SizedBox(width: 6),
        SourceBadge(platform: track.platform),
      ]),
      trailing: IconButton(
        icon: const Icon(Icons.more_vert),
        tooltip: 'More',
        onPressed: () => showTrackActions(context, ref, track, playlistName: playlistName, onChanged: onChanged),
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
  Widget build(BuildContext context, WidgetRef ref) => Column(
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
      );
}
