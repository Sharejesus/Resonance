import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../providers/playback_settings.dart';
import '../providers/player_provider.dart';
import '../screens/browse/artist_screen.dart';
import '../screens/browse/podcast_screen.dart';
import '../screens/player/player_screen.dart';
import '../screens/shell_nav.dart';
import 'common.dart';
import 'mini_player.dart';
import 'player_sheets.dart';

/// The desktop player bar along the bottom of the window.
class NowPlayingBar extends ConsumerWidget {
  const NowPlayingBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(playerProvider);
    final track = state.current;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final panel = ref.watch(sidePanelProvider);

    return Container(
      height: 84,
      color: Colors.black,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: Row(
        children: [
          // Now playing.
          Expanded(
            flex: 3,
            child: track == null
                ? const SizedBox.shrink()
                : Row(
                    children: [
                      GestureDetector(
                        onTap: () => openPlayer(context),
                        child: Artwork(
                          url: track.artworkUrl,
                          size: 56,
                          radius: 4,
                          icon: track.isEpisode ? Icons.podcasts : Icons.music_note,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Flexible(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              track.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleSmall,
                            ),
                            InkWell(
                              onTap: () => openInShell(
                                ref,
                                track.isEpisode
                                    ? PodcastScreen(podcastId: track.podcastId)
                                    : ArtistScreen(name: track.artist.split(RegExp(r',\s*')).first),
                              ),
                              child: Text(
                                track.subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall,
                              ),
                            ),
                          ],
                        ),
                      ),
                      DownloadButton(track: track, size: 20),
                      AddToPlaylistButton(track: track, size: 20),
                      LikeButton(track: track, size: 20),
                    ],
                  ),
          ),
          // Transport and progress.
          Expanded(
            flex: 4,
            child: track == null
                ? const SizedBox.shrink()
                : ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 720),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        PlayerControls(queue: state.queue, playing: state.playing, loading: state.loading),
                        const SizedBox(height: 22, child: PlayerProgress(compact: true)),
                      ],
                    ),
                  ),
          ),
          // Extras and volume.
          Expanded(
            flex: 3,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (track != null) ...[
                  if (state.sleep != null)
                    Tooltip(
                      message: 'Sleep timer: ${sleepLabel(state.sleep!)}',
                      child: IconButton(
                        icon: Icon(Icons.bedtime, color: scheme.primary, size: 20),
                        onPressed: () => showSleepTimerSheet(context, ref),
                      ),
                    ),
                  if (!track.isEpisode)
                    IconButton(
                      tooltip: 'Lyrics',
                      icon: Icon(
                        Icons.lyrics_outlined,
                        size: 20,
                        color: panel == SidePanel.lyrics ? scheme.primary : null,
                      ),
                      onPressed: () => ref.read(sidePanelProvider.notifier).toggle(SidePanel.lyrics),
                    ),
                  IconButton(
                    tooltip: 'Queue',
                    icon: Icon(Icons.queue_music, size: 20, color: panel == SidePanel.queue ? scheme.primary : null),
                    onPressed: () => ref.read(sidePanelProvider.notifier).toggle(SidePanel.queue),
                  ),
                ],
                const VolumeControl(),
                if (track != null)
                  IconButton(
                    tooltip: 'Full screen',
                    icon: const Icon(Icons.open_in_full, size: 18),
                    onPressed: () => openPlayer(context),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class VolumeControl extends ConsumerStatefulWidget {
  const VolumeControl({super.key});

  @override
  ConsumerState<VolumeControl> createState() => _VolumeControlState();
}

class _VolumeControlState extends ConsumerState<VolumeControl> {
  double _beforeMute = 70;

  @override
  Widget build(BuildContext context) {
    final volume = ref.watch(playbackSettingsProvider.select((s) => s.volume));
    final controller = ref.read(playerProvider.notifier);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: volume == 0 ? 'Unmute' : 'Mute',
          icon: Icon(
            volume == 0
                ? Icons.volume_off
                : volume < 50
                ? Icons.volume_down
                : Icons.volume_up,
            size: 20,
          ),
          onPressed: () {
            if (volume == 0) {
              controller.setVolume(_beforeMute == 0 ? 70 : _beforeMute);
            } else {
              _beforeMute = volume;
              controller.setVolume(0);
            }
          },
        ),
        SizedBox(
          width: 110,
          child: Slider(value: volume, max: 100, onChanged: controller.setVolume),
        ),
      ],
    );
  }
}
