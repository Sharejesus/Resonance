import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../providers/playback_settings.dart';
import '../providers/player_provider.dart';

String sleepLabel(SleepTimer timer) {
  if (timer.endOfTrack) return 'End of track';
  final left = timer.at!.difference(DateTime.now());
  final minutes = (left.inSeconds / 60).ceil();
  return minutes <= 1 ? '1 min left' : '$minutes min left';
}

Future<void> showSleepTimerSheet(BuildContext context, WidgetRef ref) {
  final controller = ref.read(playerProvider.notifier);
  final active = ref.read(playerProvider).sleep;
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    useRootNavigator: true,
    isScrollControlled: true,
    builder: (sheet) {
      void pick(int? minutes) {
        Navigator.of(sheet).pop();
        controller.setSleepTimer(minutes);
      }

      return SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: Text('Sleep timer', style: Theme.of(sheet).textTheme.titleLarge),
                subtitle: active == null ? null : Text('On: ${sleepLabel(active)}'),
              ),
              for (final m in const [5, 10, 15, 30, 45, 60, 90])
                ListTile(
                  title: Text(m < 60 ? '$m minutes' : '${m ~/ 60} hour${m == 60 ? '' : ' 30 minutes'}'),
                  onTap: () => pick(m),
                ),
              ListTile(title: const Text('End of track'), onTap: () => pick(0)),
              if (active != null)
                ListTile(
                  leading: const Icon(Icons.timer_off_outlined),
                  title: const Text('Turn off timer'),
                  onTap: () => pick(null),
                ),
            ],
          ),
        ),
      );
    },
  );
}

Future<void> showSpeedSheet(BuildContext context, WidgetRef ref) {
  final controller = ref.read(playerProvider.notifier);
  final podcast = ref.read(playerProvider).current?.isEpisode ?? false;
  final current = podcast ? ref.read(playbackSettingsProvider).podcastSpeed : ref.read(playbackSettingsProvider).speed;
  final speeds = podcast ? const [0.5, 0.8, 1.0, 1.2, 1.5, 1.8, 2.0, 2.5, 3.0] : const [0.5, 0.75, 1.0, 1.25, 1.5, 2.0];
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    useRootNavigator: true,
    isScrollControlled: true,
    builder: (sheet) => SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text('Playback speed', style: Theme.of(sheet).textTheme.titleLarge),
              subtitle: Text(podcast ? 'For podcasts' : 'For music'),
            ),
            for (final s in speeds)
              ListTile(
                title: Text(speedLabel(s)),
                trailing: (s - current).abs() < 0.01
                    ? Icon(Icons.check, color: Theme.of(sheet).colorScheme.primary)
                    : null,
                onTap: () {
                  Navigator.of(sheet).pop();
                  controller.setSpeed(s);
                },
              ),
          ],
        ),
      ),
    ),
  );
}

String speedLabel(double s) => '${s == s.roundToDouble() ? s.toStringAsFixed(1) : s.toString()}×';
