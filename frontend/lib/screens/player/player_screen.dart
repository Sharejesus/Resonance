import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/queue_state.dart';
import '../../models/track.dart';
import '../../providers/app_providers.dart';
import '../../providers/library_providers.dart';
import '../../providers/playback_settings.dart';
import '../../providers/player_provider.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/lyrics_view.dart';
import '../../widgets/player_sheets.dart';
import '../../widgets/track_actions.dart';
import '../browse/artist_screen.dart';
import '../browse/podcast_screen.dart';
import '../shell_nav.dart';
import 'queue_sheet.dart';

/// Colour for the now-playing background and the lyrics card.
Color trackColor(Track track) => AppColors.forName(
  track.isEpisode ? track.podcastName : (track.album.isNotEmpty ? track.album : track.title),
  saturation: 0.5,
  lightness: 0.38,
);

class PlayerScreen extends ConsumerWidget {
  const PlayerScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(playerProvider);
    final track = state.current;
    final theme = Theme.of(context);

    if (track == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const MessageView(icon: Icons.music_off, message: 'Nothing is playing.'),
      );
    }
    final color = trackColor(track);
    final wide = MediaQuery.sizeOf(context).width >= 1000;

    return Scaffold(
      backgroundColor: Colors.black,
      body: AnimatedContainer(
        duration: const Duration(milliseconds: 600),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [color, Color.lerp(color, Colors.black, 0.75)!, Colors.black],
            stops: const [0, 0.55, 1],
          ),
        ),
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Row(
                  children: [
                    IconButton(
                      icon: const Icon(Icons.keyboard_arrow_down, color: Colors.white),
                      iconSize: 30,
                      tooltip: 'Close',
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                    Expanded(
                      child: Column(
                        children: [
                          Text(
                            state.radioSeed != null
                                ? 'PLAYING FROM SONG RADIO'
                                : track.isEpisode
                                ? 'PLAYING PODCAST'
                                : 'NOW PLAYING',
                            style: theme.textTheme.labelSmall?.copyWith(color: Colors.white70, letterSpacing: 1.2),
                          ),
                          Text(
                            state.radioSeed?.title ?? (track.isEpisode ? track.podcastName : track.album),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall,
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.more_horiz, color: Colors.white),
                      tooltip: 'More',
                      onPressed: () => showTrackActions(context, ref, track),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: wide
                    ? Row(
                        children: [
                          SizedBox(
                            width: 520,
                            child: _NowPlaying(track: track, state: state),
                          ),
                          if (!track.isEpisode)
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(8, 8, 32, 32),
                                child: _LyricsCard(track: track, color: color, expanded: true),
                              ),
                            ),
                        ],
                      )
                    : _NowPlaying(track: track, state: state, lyricsColor: color),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NowPlaying extends ConsumerWidget {
  const _NowPlaying({required this.track, required this.state, this.lyricsColor});

  final Track track;
  final PlayerViewState state;

  /// Shows the lyrics card under the controls (narrow layout).
  final Color? lyricsColor;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final artSize = (constraints.maxWidth - 48).clamp(160.0, constraints.maxHeight * 0.5).toDouble();
        return SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            children: [
              const SizedBox(height: 16),
              Hero(
                tag: 'artwork',
                child: DecoratedBox(
                  decoration: const BoxDecoration(
                    boxShadow: [BoxShadow(color: Color(0x99000000), blurRadius: 40, offset: Offset(0, 12))],
                  ),
                  child: Artwork(
                    url: track.artworkUrl,
                    size: artSize,
                    radius: 8,
                    icon: track.isEpisode ? Icons.podcasts : Icons.music_note,
                  ),
                ),
              ),
              const SizedBox(height: 28),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          track.title,
                          style: theme.textTheme.headlineSmall,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 4),
                        InkWell(
                          onTap: () {
                            Navigator.of(context).pop();
                            openInShell(
                              ref,
                              track.isEpisode
                                  ? PodcastScreen(podcastId: track.podcastId)
                                  : ArtistScreen(name: track.artist.split(RegExp(r',\s*')).first),
                            );
                          },
                          child: Text(
                            track.subtitle,
                            style: theme.textTheme.titleMedium?.copyWith(
                              color: Colors.white70,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  AddToPlaylistButton(track: track, size: 30),
                  LikeButton(track: track, size: 30),
                ],
              ),
              const SizedBox(height: 12),
              const PlayerProgress(),
              PlayerControls(queue: state.queue, playing: state.playing, loading: state.loading, big: true),
              const SizedBox(height: 8),
              const _ExtraControls(),
              if (lyricsColor != null && !track.isEpisode) ...[
                const SizedBox(height: 24),
                _LyricsCard(track: track, color: lyricsColor!),
              ],
              const SizedBox(height: 16),
              _SourceLine(track: track, platform: state.sourcePlatform),
              const SizedBox(height: 24),
            ],
          ),
        );
      },
    );
  }
}

class _SourceLine extends StatelessWidget {
  const _SourceLine({required this.track, required this.platform});

  final Track track;
  final String platform;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      spacing: 8,
      children: [
        if (platform.isNotEmpty) SourceBadge(platform: platform),
        if (track.qualityKbps > 0) Text('${track.qualityKbps.round()} kbps', style: theme.textTheme.labelSmall),
        if (track.downloaded) ...[
          Icon(Icons.arrow_circle_down, size: 16, color: theme.colorScheme.primary),
          Text('Downloaded', style: theme.textTheme.labelSmall),
        ],
      ],
    );
  }
}

/// Sleep timer, speed, song radio, download and queue.
class _ExtraControls extends ConsumerWidget {
  const _ExtraControls();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(playerProvider);
    final track = state.current!;
    final settings = ref.watch(playbackSettingsProvider);
    final speed = track.isEpisode ? settings.podcastSpeed : settings.speed;
    final scheme = Theme.of(context).colorScheme;
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        IconButton(
          tooltip: state.sleep == null ? 'Sleep timer' : 'Sleep timer: ${sleepLabel(state.sleep!)}',
          icon: Icon(
            state.sleep == null ? Icons.bedtime_outlined : Icons.bedtime,
            color: state.sleep == null ? Colors.white70 : scheme.primary,
          ),
          onPressed: () => showSleepTimerSheet(context, ref),
        ),
        TextButton(
          onPressed: () => showSpeedSheet(context, ref),
          child: Text(speedLabel(speed), style: TextStyle(color: speed == 1 ? Colors.white70 : scheme.primary)),
        ),
        if (!track.isEpisode)
          IconButton(
            tooltip: 'Go to song radio',
            icon: const Icon(Icons.sensors, color: Colors.white70),
            onPressed: () => ref.read(playerProvider.notifier).startRadio(track),
          ),
        DownloadButton(track: track),
        IconButton(
          tooltip: 'Queue',
          icon: const Icon(Icons.queue_music, color: Colors.white70),
          onPressed: () => showQueueSheet(context),
        ),
      ],
    );
  }
}

class _LyricsCard extends StatelessWidget {
  const _LyricsCard({required this.track, required this.color, this.expanded = false});

  final Track track;
  final Color color;
  final bool expanded;

  @override
  Widget build(BuildContext context) {
    final bg = Color.lerp(color, Colors.white, 0.08)!;
    final card = Container(
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12)),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 8, 0),
            child: Row(
              children: [
                Text('Lyrics', style: Theme.of(context).textTheme.titleMedium),
                const Spacer(),
                if (!expanded)
                  IconButton(
                    tooltip: 'Full screen lyrics',
                    icon: const Icon(Icons.open_in_full, color: Colors.white),
                    onPressed: () => Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => LyricsScreen(track: track, color: color),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: LyricsView(track: track, compact: !expanded),
          ),
        ],
      ),
    );
    return expanded ? card : SizedBox(height: 360, child: card);
  }
}

class LyricsScreen extends ConsumerWidget {
  const LyricsScreen({super.key, required this.track, required this.color});

  final Track track;
  final Color color;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final current = ref.watch(playerProvider.select((s) => s.current)) ?? track;
    return Scaffold(
      backgroundColor: trackColor(current),
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(current.title, style: Theme.of(context).textTheme.titleMedium),
            Text(current.subtitle, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Colors.white70)),
          ],
        ),
      ),
      body: Column(
        children: [
          Expanded(
            child: LyricsView(key: ValueKey(current.id), track: current),
          ),
          const Padding(padding: EdgeInsets.symmetric(horizontal: 24), child: PlayerProgress()),
          Padding(
            padding: const EdgeInsets.only(bottom: 16),
            child: Consumer(
              builder: (context, ref, _) {
                final s = ref.watch(playerProvider);
                return PlayerControls(queue: s.queue, playing: s.playing, loading: s.loading);
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Opens the playlist picker for [track] (with "New playlist"); a song already in the
/// chosen playlist isn't added twice.
class AddToPlaylistButton extends ConsumerWidget {
  const AddToPlaylistButton({super.key, required this.track, this.size = 24});

  final Track track;
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) => IconButton(
    tooltip: 'Add to playlist',
    iconSize: size,
    icon: const Icon(Icons.playlist_add),
    onPressed: () => showAddToPlaylist(context, ref, track),
  );
}

/// Downloads [track] (MP3 into ~/.resonance/downloads); filled in once it's downloaded.
class DownloadButton extends ConsumerWidget {
  const DownloadButton({super.key, required this.track, this.size = 24});

  final Track track;
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // The player keeps its own copy of the track; ask the queue for the latest state.
    final current = ref.watch(playerProvider.select((s) => s.current));
    final downloaded = track.downloaded || (current?.id == track.id && current!.downloaded);
    return IconButton(
      tooltip: downloaded ? 'Downloaded' : 'Download',
      iconSize: size,
      icon: Icon(
        downloaded ? Icons.download_done_rounded : Icons.download_for_offline_outlined,
        color: downloaded ? Theme.of(context).colorScheme.primary : null,
      ),
      onPressed: downloaded
          ? null
          : () => runAction(context, () async {
              await ref.read(apiProvider).download(track.id);
              refreshTrackLists(ref);
            }, success: 'Downloading… see Your Library › Downloads'),
    );
  }
}

class LikeButton extends ConsumerWidget {
  const LikeButton({super.key, required this.track, this.size = 24});

  final Track track;
  final double size;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    return IconButton(
      iconSize: size,
      tooltip: track.liked ? 'Remove from Liked Songs' : 'Save to Liked Songs',
      icon: Icon(
        track.liked ? Icons.favorite : Icons.favorite_border,
        color: track.liked ? scheme.primary : scheme.onSurfaceVariant,
      ),
      onPressed: () => toggleLike(context, ref, track),
    );
  }
}

Future<void> toggleLike(BuildContext context, WidgetRef ref, Track track) => runAction(context, () async {
  final updated = await ref.read(apiProvider).setLiked(track.id, liked: !track.liked);
  ref.read(playerProvider.notifier).replaceTrack(updated);
  refreshTrackLists(ref);
}, success: track.liked ? 'Removed from Liked Songs' : 'Added to Liked Songs');

class PlayerProgress extends ConsumerStatefulWidget {
  const PlayerProgress({super.key, this.compact = false});

  /// Times on either side of the bar (the desktop player bar) instead of underneath.
  final bool compact;

  @override
  ConsumerState<PlayerProgress> createState() => _PlayerProgressState();
}

class _PlayerProgressState extends ConsumerState<PlayerProgress> {
  double? _dragging;

  @override
  Widget build(BuildContext context) {
    final position = ref.watch(positionProvider).value ?? Duration.zero;
    final fallback = ref.watch(playerProvider.select((s) => s.current?.duration ?? Duration.zero));
    final reported = ref.watch(durationProvider).value ?? Duration.zero;
    final duration = reported > Duration.zero ? reported : fallback;
    final maxMs = duration.inMilliseconds.toDouble();
    final value = (_dragging ?? position.inMilliseconds.toDouble()).clamp(0.0, maxMs > 0 ? maxMs : 1.0);
    final style = Theme.of(context).textTheme.labelSmall?.copyWith(color: Colors.white70);
    final slider = SliderTheme(
      data: SliderTheme.of(context).copyWith(
        trackHeight: widget.compact ? 4 : 4,
        thumbShape: RoundSliderThumbShape(enabledThumbRadius: widget.compact ? 5 : 6),
      ),
      child: Slider(
        value: value,
        max: maxMs > 0 ? maxMs : 1.0,
        onChanged: maxMs > 0 ? (v) => setState(() => _dragging = v) : null,
        onChangeEnd: (v) {
          setState(() => _dragging = null);
          ref.read(playerProvider.notifier).seek(Duration(milliseconds: v.round()));
        },
      ),
    );
    final left = Text(formatDuration(Duration(milliseconds: value.round())), style: style);
    final right = Text(formatDuration(duration), style: style);
    if (widget.compact) {
      return Row(
        children: [
          SizedBox(
            width: 44,
            child: Align(alignment: Alignment.centerRight, child: left),
          ),
          Expanded(child: slider),
          SizedBox(width: 44, child: right),
        ],
      );
    }
    return Column(
      children: [
        slider,
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [left, right]),
        ),
      ],
    );
  }
}

class PlayerControls extends ConsumerWidget {
  const PlayerControls({
    super.key,
    required this.queue,
    required this.playing,
    required this.loading,
    this.big = false,
  });

  final QueueState queue;
  final bool playing;
  final bool loading;
  final bool big;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(playerProvider.notifier);
    final scheme = Theme.of(context).colorScheme;
    final podcast = queue.podcastMode;
    final playSize = big ? 68.0 : 36.0;
    final skipSize = big ? 40.0 : 26.0;
    const idle = Colors.white70;
    return Row(
      mainAxisAlignment: big ? MainAxisAlignment.spaceBetween : MainAxisAlignment.center,
      children: [
        if (podcast)
          IconButton(
            tooltip: 'Back 15 seconds',
            icon: const Icon(Icons.replay, color: idle),
            iconSize: big ? 30 : 20,
            onPressed: () => controller.seekBy(const Duration(seconds: -15)),
          )
        else
          IconButton(
            tooltip: queue.shuffle ? 'Disable shuffle' : 'Enable shuffle',
            iconSize: big ? 28 : 20,
            icon: Icon(Icons.shuffle, color: queue.shuffle ? scheme.primary : idle),
            onPressed: controller.toggleShuffle,
          ),
        IconButton(
          iconSize: skipSize,
          tooltip: 'Previous',
          icon: const Icon(Icons.skip_previous_rounded, color: Colors.white),
          onPressed: controller.previous,
        ),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: big ? 0 : 8),
          child: SizedBox(
            width: playSize,
            height: playSize,
            child: loading
                ? Padding(padding: EdgeInsets.all(playSize / 4), child: const CircularProgressIndicator(strokeWidth: 3))
                : Material(
                    color: Colors.white,
                    shape: const CircleBorder(),
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: controller.togglePlay,
                      child: Tooltip(
                        message: playing ? 'Pause' : 'Play',
                        child: Icon(
                          playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                          color: Colors.black,
                          size: playSize * 0.6,
                        ),
                      ),
                    ),
                  ),
          ),
        ),
        IconButton(
          iconSize: skipSize,
          tooltip: 'Next',
          icon: const Icon(Icons.skip_next_rounded, color: Colors.white),
          onPressed: controller.next,
        ),
        if (podcast)
          IconButton(
            tooltip: 'Forward 30 seconds',
            icon: const Icon(Icons.forward_30, color: idle),
            iconSize: big ? 30 : 20,
            onPressed: () => controller.seekBy(const Duration(seconds: 30)),
          )
        else
          IconButton(
            tooltip: switch (queue.repeat) {
              LoopMode.off => 'Enable repeat',
              LoopMode.all => 'Enable repeat one',
              LoopMode.one => 'Disable repeat',
            },
            iconSize: big ? 28 : 20,
            icon: Icon(
              queue.repeat == LoopMode.one ? Icons.repeat_one : Icons.repeat,
              color: queue.repeat != LoopMode.off ? scheme.primary : idle,
            ),
            onPressed: controller.cycleRepeat,
          ),
      ],
    );
  }
}
