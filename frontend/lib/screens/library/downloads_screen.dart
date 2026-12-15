import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/collections.dart';
import '../../providers/app_providers.dart';
import '../../providers/library_providers.dart';
import '../../providers/player_provider.dart';
import '../../widgets/common.dart';
import '../../widgets/track_actions.dart';
import '../../widgets/upload_songs.dart';

/// Downloads list plus the "Manage Storage" controls.
class DownloadsScreen extends ConsumerWidget {
  const DownloadsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final downloads = ref.watch(downloadsProvider);
    final storage = ref.watch(storageProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Downloads & storage')),
      body: RefreshIndicator(
        onRefresh: () async {
          ref
            ..invalidate(downloadsProvider)
            ..invalidate(storageProvider);
          await ref.read(downloadsProvider.future);
        },
        child: ListView(
          children: [
            if (storage case AsyncData(:final value)) _StorageCard(usage: value),
            const SectionHeader(title: 'Downloaded'),
            ...switch (downloads) {
              AsyncData(:final value) when value.isEmpty => [
                const MessageView(
                  icon: Icons.download,
                  message: 'Use "Download" on any track or episode to keep it here.',
                ),
              ],
              AsyncData(:final value) => [for (final item in value) _DownloadTile(item: item, all: value)],
              AsyncError() => [
                MessageView(
                  icon: Icons.cloud_off,
                  message: "Couldn't load downloads.",
                  action: TextButton(onPressed: () => ref.invalidate(downloadsProvider), child: const Text('Retry')),
                ),
              ],
              _ => [
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Center(child: CircularProgressIndicator()),
                ),
              ],
            },
          ],
        ),
      ),
    );
  }
}

class _StorageCard extends ConsumerWidget {
  const _StorageCard({required this.usage});

  final StorageUsage usage;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cacheFraction = usage.cacheLimitBytes == 0 ? 0.0 : usage.cacheBytes / usage.cacheLimitBytes;
    return Card(
      margin: const EdgeInsets.all(16),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Storage', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            Text('Downloads: ${formatBytes(usage.downloadsBytes)} in ${usage.downloadsCount} files'),
            const SizedBox(height: 8),
            Text('Play cache: ${formatBytes(usage.cacheBytes)} of ${formatBytes(usage.cacheLimitBytes)}'),
            const SizedBox(height: 4),
            LinearProgressIndicator(value: cacheFraction.clamp(0, 1)),
            const SizedBox(height: 4),
            Text(
              'The cache keeps recently played audio private on this device so replays start instantly.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                icon: const Icon(Icons.cleaning_services_outlined),
                label: const Text('Clear cache'),
                onPressed: () => runAction(context, () async {
                  await ref.read(apiProvider).clearCache();
                  ref.invalidate(storageProvider);
                }, success: 'Cache cleared'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DownloadTile extends ConsumerWidget {
  const _DownloadTile({required this.item, required this.all});

  final DownloadItem item;
  final List<DownloadItem> all;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final track = item.track;
    final subtitle = switch (item.status) {
      'done' => '${track.subtitle} · ${formatBytes(item.sizeBytes)}',
      'failed' => item.error.isEmpty ? 'Download failed' : item.error,
      'downloading' => 'Downloading ${(item.progress * 100).round()}%',
      _ => 'Waiting…',
    };
    return ListTile(
      leading: Artwork(url: track.artworkUrl, icon: track.isEpisode ? Icons.podcasts : Icons.music_note),
      title: Text(track.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
          if (item.active) LinearProgressIndicator(value: item.status == 'downloading' ? item.progress : null),
        ],
      ),
      onTap: item.status == 'done'
          ? () {
              final done = [
                for (final d in all)
                  if (d.status == 'done') d.track,
              ];
              ref.read(playerProvider.notifier).playTracks(done, start: done.indexOf(track));
            }
          : null,
      trailing: switch (item.status) {
        'failed' => IconButton(
          tooltip: 'Retry',
          icon: const Icon(Icons.refresh),
          onPressed: () => runAction(context, () async {
            await ref.read(apiProvider).download(track.id);
            ref.invalidate(downloadsProvider);
          }),
        ),
        'done' when track.isUpload => IconButton(
          tooltip: 'Delete upload',
          icon: const Icon(Icons.delete_outline),
          onPressed: () async {
            if (await deleteUpload(context, ref, track)) ref.invalidate(storageProvider);
          },
        ),
        'done' => IconButton(
          tooltip: 'Delete download',
          icon: const Icon(Icons.delete_outline),
          onPressed: () => runAction(context, () async {
            await ref.read(apiProvider).deleteDownload(track.id);
            ref
              ..invalidate(downloadsProvider)
              ..invalidate(storageProvider);
          }, success: 'Removed from this device'),
        ),
        _ => null,
      },
    );
  }
}
