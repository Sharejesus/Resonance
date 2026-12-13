import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../providers/playback_settings.dart';
import '../../widgets/common.dart';
import '../../widgets/player_sheets.dart';

/// Playback options stored on this device: fades, loudness, equalizer, autoplay...
class PlaybackSettingsSection extends ConsumerWidget {
  const PlaybackSettingsSection({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(playbackSettingsProvider);
    void update(PlaybackSettings Function(PlaybackSettings) change) =>
        ref.read(playbackSettingsProvider.notifier).update(change);
    const browserNote = 'Not available in the browser: works in the desktop app';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionHeader(title: 'Playback'),
        ListTile(
          leading: const Icon(Icons.blur_linear),
          title: const Text('Fade between songs'),
          subtitle: Text(
            s.fadeSeconds == 0 ? 'Off' : 'Fade out the end of each song and fade in the next over ${s.fadeSeconds} s',
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              const Text('0 s'),
              Expanded(
                child: Slider(
                  value: s.fadeSeconds.toDouble(),
                  max: 12,
                  divisions: 12,
                  label: '${s.fadeSeconds} s',
                  onChanged: (v) => update((p) => p.copyWith(fadeSeconds: v.round())),
                ),
              ),
              const Text('12 s'),
            ],
          ),
        ),
        SwitchListTile(
          secondary: const Icon(Icons.all_inclusive),
          title: const Text('Autoplay'),
          subtitle: const Text('Keep playing similar songs when your music ends'),
          value: s.autoplay,
          onChanged: (v) => update((p) => p.copyWith(autoplay: v)),
        ),
        SwitchListTile(
          secondary: const Icon(Icons.graphic_eq),
          title: const Text('Normalize volume'),
          subtitle: Text(kIsWeb ? browserNote : 'Set the same loudness level for all songs and podcasts'),
          value: s.normalize,
          onChanged: kIsWeb ? null : (v) => update((p) => p.copyWith(normalize: v)),
        ),
        ListTile(
          leading: const Icon(Icons.equalizer),
          title: const Text('Equalizer'),
          subtitle: Text(kIsWeb ? browserNote : (s.eqEnabled ? 'On: ${s.eqPresetName}' : 'Off')),
          trailing: const Icon(Icons.chevron_right),
          enabled: !kIsWeb,
          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const EqualizerScreen())),
        ),
        ListTile(
          leading: const Icon(Icons.speed),
          title: const Text('Playback speed'),
          subtitle: Text(
            'Music ${speedLabel(s.speed)} • Podcasts ${speedLabel(s.podcastSpeed)}. '
            'Change it from the player while something is playing.',
          ),
        ),
        SwitchListTile(
          secondary: const Icon(Icons.visibility_off_outlined),
          title: const Text('Private session'),
          subtitle: const Text(
            "Don't add what you play to history, stats or recommendations. Ends when you close the app.",
          ),
          value: s.privateSession,
          onChanged: (v) => update((p) => p.copyWith(privateSession: v)),
        ),
      ],
    );
  }
}

class EqualizerScreen extends ConsumerWidget {
  const EqualizerScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(playbackSettingsProvider);
    final notifier = ref.read(playbackSettingsProvider.notifier);
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Equalizer')),
      body: ListView(
        children: [
          SwitchListTile(
            title: const Text('Equalizer'),
            subtitle: const Text('Shape the sound with six bands'),
            value: s.eqEnabled,
            onChanged: (v) => notifier.update((p) => p.copyWith(eqEnabled: v)),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final e in eqPresets.entries)
                  ChoiceChip(
                    label: Text(e.key),
                    selected: s.eqPresetName == e.key,
                    onSelected: (_) => notifier.update((p) => p.copyWith(eqEnabled: true, eqGains: e.value)),
                  ),
              ],
            ),
          ),
          Opacity(
            opacity: s.eqEnabled ? 1 : 0.4,
            child: SizedBox(
              height: 300,
              child: Row(
                children: [
                  for (var i = 0; i < eqBands.length; i++)
                    Expanded(
                      child: Column(
                        children: [
                          Text(
                            '${s.eqGains[i] > 0 ? '+' : ''}${s.eqGains[i].toStringAsFixed(0)} dB',
                            style: theme.textTheme.labelSmall,
                          ),
                          Expanded(
                            child: RotatedBox(
                              quarterTurns: 3,
                              child: SliderTheme(
                                data: SliderTheme.of(context).copyWith(activeTrackColor: theme.colorScheme.primary),
                                child: Slider(
                                  value: s.eqGains[i],
                                  min: -12,
                                  max: 12,
                                  divisions: 24,
                                  onChanged: s.eqEnabled
                                      ? (v) => notifier.update((p) => p.copyWith(eqGains: [...p.eqGains]..[i] = v))
                                      : null,
                                ),
                              ),
                            ),
                          ),
                          Text(eqBandLabel(eqBands[i]), style: theme.textTheme.labelMedium),
                          const Text('Hz', style: TextStyle(fontSize: 10)),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text('Changes apply straight away to whatever is playing.'),
          ),
        ],
      ),
    );
  }
}
