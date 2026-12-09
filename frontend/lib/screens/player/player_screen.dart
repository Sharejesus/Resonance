import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/queue_state.dart';
import '../../providers/app_providers.dart';
import '../../providers/library_providers.dart';
import '../../providers/player_provider.dart';
import '../../widgets/common.dart';
import '../../widgets/track_actions.dart';
import 'queue_sheet.dart';

class PlayerScreen extends ConsumerWidget {
  const PlayerScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(playerProvider);
    final track = state.current;
    final controller = ref.read(playerProvider.notifier);
    final theme = Theme.of(context);

    if (track == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const MessageView(icon: Icons.music_off, message: 'Nothing is playing.'),
      );
    }

    final queue = state.queue;
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.keyboard_arrow_down),
          tooltip: 'Close',
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(track.isEpisode ? track.podcastName : 'Now playing', style: theme.textTheme.titleSmall),
        centerTitle: true,
        actions: [
          IconButton(
            icon: const Icon(Icons.more_vert),
            tooltip: 'More',
            onPressed: () => showTrackActions(context, ref, track),
          ),
        ],
      ),
      body: SafeArea(
        child: LayoutBuilder(builder: (context, constraints) {
          final artSize = (constraints.maxWidth - 64).clamp(160.0, constraints.maxHeight * 0.45).toDouble();
          return SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Column(children: [
              const SizedBox(height: 16),
              Hero(
                tag: 'artwork',
                child: Artwork(
                  url: track.artworkUrl,
                  size: artSize,
                  radius: 12,
                  icon: track.isEpisode ? Icons.podcasts : Icons.music_note,
                ),
              ),
              const SizedBox(height: 24),
              Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(track.title, style: theme.textTheme.headlineSmall, maxLines: 2, overflow: TextOverflow.ellipsis),
                    const SizedBox(height: 4),
                    Text(track.subtitle, style: theme.textTheme.titleMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
                  ]),
                ),
                IconButton(
                  tooltip: track.liked ? 'Remove from Liked' : 'Like',
                  icon: Icon(track.liked ? Icons.favorite : Icons.favorite_border),
                  onPressed: () => runAction(context, () async {
                    final updated = await ref.read(apiProvider).setLiked(track.id, liked: !track.liked);
                    controller.replaceTrack(updated);
                    refreshTrackLists(ref);
                  }),
                ),
              ]),
              const SizedBox(height: 8),
              Row(children: [
                if (state.sourcePlatform.isNotEmpty) SourceBadge(platform: state.sourcePlatform),
                if (track.qualityKbps > 0) ...[
                  const SizedBox(width: 6),
                  Text('${track.qualityKbps.round()} kbps', style: theme.textTheme.labelSmall),
                ],
                if (track.downloaded) ...[
                  const SizedBox(width: 6),
                  Icon(Icons.download_done, size: 16, color: theme.colorScheme.primary),
                  Text(' Downloaded', style: theme.textTheme.labelSmall),
                ],
              ]),
              const _ProgressBar(),
              _Controls(queue: queue, playing: state.playing, loading: state.loading),
              const SizedBox(height: 8),
              Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                TextButton.icon(
                  icon: const Icon(Icons.playlist_add),
                  label: const Text('Add to playlist'),
                  onPressed: () => showAddToPlaylist(context, ref, track),
                ),
                TextButton.icon(
                  icon: Icon(track.downloaded ? Icons.download_done : Icons.download),
                  label: Text(track.downloaded ? 'Downloaded' : 'Download'),
                  onPressed: track.downloaded
                      ? null
                      : () => runAction(context, () async {
                            await ref.read(apiProvider).download(track.id);
                            refreshTrackLists(ref);
                          }, success: 'Downloading… see Library › Downloads'),
                ),
                TextButton.icon(
                  icon: const Icon(Icons.queue_music),
                  label: const Text('Queue'),
                  onPressed: () => showQueueSheet(context),
                ),
              ]),
              const SizedBox(height: 24),
            ]),
          );
        }),
      ),
    );
  }
}

class _ProgressBar extends ConsumerStatefulWidget {
  const _ProgressBar();

  @override
  ConsumerState<_ProgressBar> createState() => _ProgressBarState();
}

class _ProgressBarState extends ConsumerState<_ProgressBar> {
  double? _dragging;

  @override
  Widget build(BuildContext context) {
    final position = ref.watch(positionProvider).value ?? Duration.zero;
    final fallback = ref.watch(playerProvider.select((s) => s.current?.duration ?? Duration.zero));
    final reported = ref.watch(durationProvider).value ?? Duration.zero;
    final duration = reported > Duration.zero ? reported : fallback;
    final maxMs = duration.inMilliseconds.toDouble();
    final value = (_dragging ?? position.inMilliseconds.toDouble()).clamp(0.0, maxMs > 0 ? maxMs : 1.0);
    return Column(children: [
      Slider(
        value: value,
        max: maxMs > 0 ? maxMs : 1.0,
        onChanged: maxMs > 0 ? (v) => setState(() => _dragging = v) : null,
        onChangeEnd: (v) {
          setState(() => _dragging = null);
          ref.read(playerProvider.notifier).seek(Duration(milliseconds: v.round()));
        },
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Text(formatDuration(Duration(milliseconds: value.round()))),
          Text(formatDuration(duration)),
        ]),
      ),
    ]);
  }
}

class _Controls extends ConsumerWidget {
  const _Controls({required this.queue, required this.playing, required this.loading});

  final QueueState queue;
  final bool playing;
  final bool loading;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controller = ref.read(playerProvider.notifier);
    final scheme = Theme.of(context).colorScheme;
    final podcast = queue.podcastMode;
    return Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
      IconButton(
        tooltip: podcast ? 'Shuffle is off for podcasts' : 'Shuffle',
        icon: Icon(Icons.shuffle, color: queue.shuffle && !podcast ? scheme.primary : null),
        onPressed: podcast ? null : controller.toggleShuffle,
      ),
      if (podcast)
        IconButton(
          tooltip: 'Back 10 seconds',
          icon: const Icon(Icons.replay_10),
          onPressed: () {
            final pos = ref.read(positionProvider).value ?? Duration.zero;
            final target = pos - const Duration(seconds: 10);
            controller.seek(target < Duration.zero ? Duration.zero : target);
          },
        ),
      IconButton(iconSize: 36, tooltip: 'Previous', icon: const Icon(Icons.skip_previous), onPressed: controller.previous),
      SizedBox(
        width: 72,
        height: 72,
        child: loading
            ? const Padding(padding: EdgeInsets.all(18), child: CircularProgressIndicator())
            : IconButton.filled(
                iconSize: 40,
                tooltip: playing ? 'Pause' : 'Play',
                icon: Icon(playing ? Icons.pause : Icons.play_arrow),
                onPressed: controller.togglePlay,
              ),
      ),
      IconButton(iconSize: 36, tooltip: 'Next', icon: const Icon(Icons.skip_next), onPressed: controller.next),
      if (podcast)
        IconButton(
          tooltip: 'Forward 30 seconds',
          icon: const Icon(Icons.forward_30),
          onPressed: () {
            final pos = ref.read(positionProvider).value ?? Duration.zero;
            controller.seek(pos + const Duration(seconds: 30));
          },
        ),
      IconButton(
        tooltip: podcast ? 'Repeat is off for podcasts' : switch (queue.repeat) {
          LoopMode.off => 'Repeat',
          LoopMode.all => 'Repeat all',
          LoopMode.one => 'Repeat one',
        },
        icon: Icon(
          queue.repeat == LoopMode.one && !podcast ? Icons.repeat_one : Icons.repeat,
          color: queue.repeat != LoopMode.off && !podcast ? scheme.primary : null,
        ),
        onPressed: podcast ? null : controller.cycleRepeat,
      ),
    ]);
  }
}
