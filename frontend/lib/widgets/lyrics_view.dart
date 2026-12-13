import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../models/collections.dart';
import '../models/track.dart';
import '../providers/library_providers.dart';
import '../providers/player_provider.dart';

/// Time-synced lyrics that follow the song: the current line is highlighted and kept in
/// view, and tapping a line jumps there. Falls back to plain lyrics when not synced.
class LyricsView extends ConsumerStatefulWidget {
  const LyricsView({super.key, required this.track, this.compact = false, this.textColor = Colors.white});

  final Track track;

  /// A short preview (the Now Playing lyrics card) instead of the full scrolling view.
  final bool compact;
  final Color textColor;

  @override
  ConsumerState<LyricsView> createState() => _LyricsViewState();
}

class _LyricsViewState extends ConsumerState<LyricsView> {
  final _keys = <GlobalKey>[];
  int _shown = -2;
  bool _userScrolled = false;

  void _follow(int line) {
    if (line == _shown || line < 0 || line >= _keys.length || _userScrolled) return;
    _shown = line;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _keys[line].currentContext;
      if (ctx != null && ctx.mounted) {
        Scrollable.ensureVisible(
          ctx,
          alignment: 0.35,
          duration: const Duration(milliseconds: 350),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (widget.track.isEpisode) return _message(context, 'Lyrics are for songs.');
    final lyrics = ref.watch(lyricsProvider(widget.track.id));
    return switch (lyrics) {
      AsyncData(:final value) when value.instrumental => _message(context, '♪ Instrumental ♪'),
      AsyncData(:final value) when !value.found => _message(context, "We couldn't find lyrics for this song."),
      AsyncData(:final value) when value.isSynced => _synced(context, value),
      AsyncData(:final value) => _plain(context, value),
      AsyncError() => _message(context, "Lyrics aren't available right now."),
      _ => Center(child: CircularProgressIndicator(color: theme.colorScheme.onSurface)),
    };
  }

  Widget _message(BuildContext context, String text) => Center(
    child: Padding(
      padding: const EdgeInsets.all(24),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: Theme.of(context).textTheme.titleMedium?.copyWith(color: widget.textColor.withValues(alpha: 0.8)),
      ),
    ),
  );

  Widget _plain(BuildContext context, Lyrics lyrics) {
    final style = (widget.compact ? Theme.of(context).textTheme.titleMedium : Theme.of(context).textTheme.headlineSmall)
        ?.copyWith(color: widget.textColor, height: 1.5);
    return SingleChildScrollView(
      physics: widget.compact ? const NeverScrollableScrollPhysics() : null,
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(lyrics.plain, style: style),
          const SizedBox(height: 24),
          Text(
            'Lyrics from ${lyrics.source} (not time-synced)',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(color: widget.textColor.withValues(alpha: 0.7)),
          ),
        ],
      ),
    );
  }

  Widget _synced(BuildContext context, Lyrics lyrics) {
    final position = ref.watch(positionProvider).value ?? Duration.zero;
    final isCurrentTrack = ref.watch(playerProvider.select((s) => s.current?.id == widget.track.id));
    final current = isCurrentTrack ? lyrics.lineAt(position + const Duration(milliseconds: 250)) : -1;
    while (_keys.length < lyrics.synced.length) {
      _keys.add(GlobalKey());
    }
    _follow(current);
    final theme = Theme.of(context);
    final base = (widget.compact ? theme.textTheme.titleLarge : theme.textTheme.headlineSmall)?.copyWith(
      fontWeight: FontWeight.w800,
      height: 1.35,
    );

    final lines = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (i, line) in lyrics.synced.indexed)
          InkWell(
            key: _keys[i],
            borderRadius: BorderRadius.circular(6),
            onTap: isCurrentTrack
                ? () {
                    _userScrolled = false;
                    ref.read(playerProvider.notifier).seek(line.time);
                  }
                : null,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
              child: AnimatedDefaultTextStyle(
                duration: const Duration(milliseconds: 200),
                style: base!.copyWith(
                  color: i == current
                      ? widget.textColor
                      : i < current
                      ? widget.textColor.withValues(alpha: 0.75)
                      : Colors.black.withValues(alpha: 0.55),
                ),
                child: Text(line.text.isEmpty ? '♪' : line.text),
              ),
            ),
          ),
        const SizedBox(height: 16),
        Text(
          'Lyrics from ${lyrics.source}',
          style: theme.textTheme.bodySmall?.copyWith(color: widget.textColor.withValues(alpha: 0.7)),
        ),
      ],
    );

    return NotificationListener<UserScrollNotification>(
      onNotification: (n) {
        // Let people read ahead; follow again once they tap a line or after a pause.
        if (!widget.compact && n.direction != ScrollDirection.idle) {
          _userScrolled = true;
          Future<void>.delayed(const Duration(seconds: 4), () {
            if (mounted) setState(() => _userScrolled = false);
          });
        }
        return false;
      },
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(20, widget.compact ? 8 : 40, 20, widget.compact ? 8 : 200),
        child: lines,
      ),
    );
  }
}
