import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/collections.dart';
import '../../providers/library_providers.dart';
import '../../providers/player_provider.dart';
import '../../theme.dart';
import '../../widgets/common.dart';
import '../../widgets/track_tile.dart';
import '../browse/artist_screen.dart';

/// "Your listening": top songs, artists and styles, minutes listened and when you listen.
class StatsScreen extends ConsumerStatefulWidget {
  const StatsScreen({super.key});

  @override
  ConsumerState<StatsScreen> createState() => _StatsScreenState();
}

class _StatsScreenState extends ConsumerState<StatsScreen> {
  static const _ranges = {28: 'Last 4 weeks', 182: 'Last 6 months', 365: 'Last year', 0: 'All time'};
  int _days = 28;

  @override
  Widget build(BuildContext context) {
    final stats = ref.watch(statsProvider(_days));
    return Scaffold(
      appBar: AppBar(title: const Text('Your listening')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 32),
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              spacing: 8,
              children: [
                for (final e in _ranges.entries)
                  ChoiceChip(
                    label: Text(e.value),
                    selected: _days == e.key,
                    onSelected: (_) => setState(() => _days = e.key),
                  ),
              ],
            ),
          ),
          AsyncView(
            value: stats,
            onRetry: () => ref.invalidate(statsProvider(_days)),
            builder: (s) => s.plays == 0
                ? const MessageView(icon: Icons.insights, message: 'No listening in this period yet.')
                : _StatsBody(stats: s),
          ),
        ],
      ),
    );
  }
}

class _StatsBody extends ConsumerWidget {
  const _StatsBody({required this.stats});

  final ListeningStats stats;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final tracks = [for (final t in stats.topTracks) t.track];
    Widget tile(String value, String label, Color color) => Expanded(
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(10),
          gradient: LinearGradient(colors: [color, Color.lerp(color, Colors.black, 0.5)!]),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(value, style: theme.textTheme.headlineMedium),
            Text(label, style: theme.textTheme.bodyMedium?.copyWith(color: Colors.white70)),
          ],
        ),
      ),
    );
    final peak = stats.byHour.isEmpty ? 0 : stats.byHour.reduce((a, b) => a > b ? a : b);
    final peakHour = stats.byHour.indexOf(peak);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
          child: Column(
            spacing: 10,
            children: [
              Row(
                spacing: 10,
                children: [
                  tile(_minutes(stats.minutes), 'minutes listened', const Color(0xFF7C4DFF)),
                  tile('${stats.plays}', 'plays', const Color(0xFF1E7F6E)),
                ],
              ),
              Row(
                spacing: 10,
                children: [
                  tile('${stats.distinctArtists}', 'artists', const Color(0xFF9C2F6B)),
                  tile(
                    '${stats.streakDays} ${stats.streakDays == 1 ? 'day' : 'days'}',
                    'listening streak',
                    const Color(0xFF8A5A1E),
                  ),
                ],
              ),
            ],
          ),
        ),
        if (stats.topArtists.isNotEmpty) ...[
          const SectionHeader(title: 'Top artists'),
          Carousel(
            height: 220,
            children: [
              for (final (i, a) in stats.topArtists.indexed)
                MediaCard(
                  title: '${i + 1}. ${a.name}',
                  subtitle: '${a.plays} plays',
                  artworkUrl: a.artworkUrl,
                  icon: Icons.person,
                  circle: true,
                  size: 140,
                  onTap: () =>
                      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ArtistScreen(name: a.name))),
                ),
            ],
          ),
        ],
        if (tracks.isNotEmpty) ...[
          SectionHeader(
            title: 'Top songs',
            action: TextButton(
              onPressed: () => ref.read(playerProvider.notifier).playTracks(tracks),
              child: const Text('Play all'),
            ),
          ),
          for (final (i, t) in stats.topTracks.indexed)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8),
              child: TrackTile(
                track: t.track,
                leadingNumber: i + 1,
                onTap: () => ref.read(playerProvider.notifier).playTracks(tracks, start: i),
              ),
            ),
        ],
        if (stats.topGenres.isNotEmpty) ...[
          const SectionHeader(title: 'Top styles'),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              children: [
                for (final g in stats.topGenres)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      children: [
                        SizedBox(width: 110, child: Text(g.name, style: theme.textTheme.titleSmall)),
                        Expanded(
                          child: LinearProgressIndicator(
                            value: g.plays / stats.topGenres.first.plays,
                            minHeight: 10,
                            borderRadius: BorderRadius.circular(5),
                            color: AppColors.forName(g.name, lightness: 0.6),
                          ),
                        ),
                        SizedBox(width: 64, child: Text('${g.plays}', textAlign: TextAlign.right)),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
        if (peak > 0) ...[
          SectionHeader(title: 'When you listen', action: Text('Peak: ${_hour(peakHour)}  ')),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: SizedBox(
              height: 120,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  for (final (h, n) in stats.byHour.indexed)
                    Expanded(
                      child: Tooltip(
                        message: '${_hour(h)}: $n plays',
                        child: Container(
                          margin: const EdgeInsets.symmetric(horizontal: 1.5),
                          height: 4 + 116 * n / peak,
                          decoration: BoxDecoration(
                            color: h == peakHour
                                ? theme.colorScheme.primary
                                : theme.colorScheme.surfaceContainerHighest,
                            borderRadius: const BorderRadius.vertical(top: Radius.circular(3)),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                for (final h in const [0, 6, 12, 18, 23]) Text(_hour(h), style: theme.textTheme.bodySmall),
              ],
            ),
          ),
        ],
      ],
    );
  }

  static String _minutes(double m) => m >= 10000 ? '${(m / 1000).toStringAsFixed(1)}k' : m.round().toString();

  static String _hour(int h) => h == 0
      ? '12 am'
      : h < 12
      ? '$h am'
      : h == 12
      ? '12 pm'
      : '${h - 12} pm';
}
