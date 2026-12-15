import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../services/api_client.dart';

String formatDuration(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes.remainder(60);
  final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$s' : '$m:$s';
}

String formatBytes(int bytes) {
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var value = bytes.toDouble();
  var unit = 0;
  while (value >= 1024 && unit < units.length - 1) {
    value /= 1024;
    unit++;
  }
  return '${value.toStringAsFixed(unit == 0 ? 0 : 1)} ${units[unit]}';
}

String formatDate(DateTime date) {
  const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  final now = DateTime.now();
  final base = '${months[date.month - 1]} ${date.day}';
  return date.year == now.year ? base : '$base, ${date.year}';
}

/// The name of the service a track comes from (plain text, no logos).
String sourceLabel(String platform) => switch (platform) {
  // The search filter for song catalogs: Deezer, else iTunes (Spotify only with API keys).
  'catalog' => 'Deezer / iTunes',
  'spotify' => 'Spotify',
  'deezer' => 'Deezer',
  'itunes' => 'iTunes',
  'youtube' => 'YouTube',
  'soundcloud' => 'SoundCloud',
  'rss' => 'RSS',
  'local' => 'On device',
  _ => 'Web',
};

class SourceBadge extends StatelessWidget {
  const SourceBadge({super.key, required this.platform});

  final String platform;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        border: Border.all(color: scheme.outlineVariant),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(sourceLabel(platform), style: Theme.of(context).textTheme.labelSmall),
    );
  }
}

class Artwork extends StatelessWidget {
  const Artwork({super.key, required this.url, this.size = 48, this.radius = 6, this.icon = Icons.music_note});

  final String url;
  final double size;
  final double radius;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final placeholder = Container(
      width: size,
      height: size,
      color: scheme.surfaceContainerHighest,
      child: Icon(icon, size: size * 0.45, color: scheme.onSurfaceVariant),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: url.isEmpty
          ? placeholder
          // Cover art of songs uploaded from this computer is a local file.
          : url.startsWith('file://')
          ? Image.file(
              File(Uri.parse(url).toFilePath()),
              width: size,
              height: size,
              fit: BoxFit.cover,
              cacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).round(),
              errorBuilder: (_, _, _) => placeholder,
            )
          : Image.network(
              url,
              width: size,
              height: size,
              fit: BoxFit.cover,
              cacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).round(),
              errorBuilder: (_, _, _) => placeholder,
            ),
    );
  }
}

class SectionHeader extends StatelessWidget {
  const SectionHeader({super.key, required this.title, this.action});

  final String title;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 24, 8, 4),
    child: Row(
      children: [
        Expanded(child: Text(title, style: Theme.of(context).textTheme.titleLarge)),
        ?action,
      ],
    ),
  );
}

/// Loading / error / data switch with a friendly, non-technical error and a retry button.
class AsyncView<T> extends StatelessWidget {
  const AsyncView({super.key, required this.value, required this.builder, this.onRetry, this.loadingLabel});

  final AsyncValue<T> value;
  final Widget Function(T data) builder;
  final VoidCallback? onRetry;
  final String? loadingLabel;

  @override
  Widget build(BuildContext context) => switch (value) {
    AsyncData(:final value) => builder(value),
    AsyncError(:final error) => MessageView(
      icon: Icons.cloud_off,
      message: error is ApiException ? error.message : 'Something went wrong. Try again later.',
      action: onRetry == null ? null : FilledButton.tonal(onPressed: onRetry, child: const Text('Try again')),
    ),
    _ => Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const CircularProgressIndicator(),
          if (loadingLabel != null) ...[const SizedBox(height: 12), Text(loadingLabel!)],
        ],
      ),
    ),
  };
}

class MessageView extends StatelessWidget {
  const MessageView({super.key, required this.icon, required this.message, this.action});

  final IconData icon;
  final String message;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 48, color: Theme.of(context).colorScheme.onSurfaceVariant),
          const SizedBox(height: 12),
          Text(message, textAlign: TextAlign.center),
          if (action != null) ...[const SizedBox(height: 16), action!],
        ],
      ),
    ),
  );
}

/// Square card used in carousels and grids: highlights on hover and shows a play button.
class MediaCard extends StatefulWidget {
  const MediaCard({
    super.key,
    required this.title,
    required this.subtitle,
    required this.artworkUrl,
    required this.onTap,
    this.onPlay,
    this.icon = Icons.music_note,
    this.size = 150,
    this.circle = false,
    this.cover,
  });

  final String title;
  final String subtitle;
  final String artworkUrl;
  final VoidCallback onTap;

  /// Replaces the artwork, e.g. a generated mix cover.
  final Widget? cover;

  /// Shown as the round play button on hover; defaults to [onTap].
  final VoidCallback? onPlay;
  final IconData icon;
  final double size;
  final bool circle;

  @override
  State<MediaCard> createState() => _MediaCardState();
}

class _MediaCardState extends State<MediaCard> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final art = widget.size;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          width: art + 20,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: _hover ? theme.colorScheme.surfaceContainerHigh : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Stack(
                children: [
                  DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(widget.circle ? art / 2 : 6),
                      boxShadow: const [BoxShadow(color: Color(0x80000000), blurRadius: 16, offset: Offset(0, 6))],
                    ),
                    child:
                        widget.cover ??
                        Artwork(
                          url: widget.artworkUrl,
                          size: art,
                          radius: widget.circle ? art / 2 : 6,
                          icon: widget.icon,
                        ),
                  ),
                  Positioned(
                    right: 8,
                    bottom: 8,
                    child: AnimatedSlide(
                      duration: const Duration(milliseconds: 150),
                      offset: _hover ? Offset.zero : const Offset(0, 0.3),
                      child: AnimatedOpacity(
                        duration: const Duration(milliseconds: 150),
                        opacity: _hover ? 1 : 0,
                        child: RoundPlayButton(size: 44, onPressed: _hover ? (widget.onPlay ?? widget.onTap) : null),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall),
              const SizedBox(height: 2),
              Text(widget.subtitle, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall),
            ],
          ),
        ),
      ),
    );
  }
}

/// The round accent play/pause button.
class RoundPlayButton extends StatelessWidget {
  const RoundPlayButton({super.key, required this.onPressed, this.playing = false, this.size = 56, this.tooltip});

  final VoidCallback? onPressed;
  final bool playing;
  final double size;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: tooltip ?? (playing ? 'Pause' : 'Play'),
      child: Material(
        color: scheme.primary,
        shape: const CircleBorder(),
        elevation: 4,
        shadowColor: Colors.black,
        child: InkWell(
          customBorder: const CircleBorder(),
          onTap: onPressed,
          child: SizedBox(
            width: size,
            height: size,
            child: Icon(playing ? Icons.pause : Icons.play_arrow, color: scheme.onPrimary, size: size * 0.55),
          ),
        ),
      ),
    );
  }
}

/// Compact tile for the Home quick-access grid.
class QuickTile extends StatefulWidget {
  const QuickTile({
    super.key,
    required this.title,
    required this.onTap,
    this.artworkUrl = '',
    this.icon,
    this.onPlay,
    this.color,
  });

  final String title;
  final String artworkUrl;
  final IconData? icon;
  final Color? color;
  final VoidCallback onTap;
  final VoidCallback? onPlay;

  @override
  State<QuickTile> createState() => _QuickTileState();
}

class _QuickTileState extends State<QuickTile> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() => _hover = false),
      child: Material(
        color: _hover ? scheme.surfaceContainerHighest : scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(6),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: widget.onTap,
          child: SizedBox(
            height: 56,
            child: Row(
              children: [
                if (widget.icon != null)
                  GradientIcon(icon: widget.icon!, size: 56, color: widget.color ?? scheme.primaryContainer, radius: 0)
                else
                  Artwork(url: widget.artworkUrl, size: 56, radius: 0),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    widget.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleSmall,
                  ),
                ),
                if (_hover && widget.onPlay != null)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: RoundPlayButton(size: 36, onPressed: widget.onPlay),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Square with a gradient and an icon, for collections without artwork (Liked Songs...).
class GradientIcon extends StatelessWidget {
  const GradientIcon({super.key, required this.icon, required this.color, this.size = 48, this.radius = 4});

  final IconData icon;
  final Color color;
  final double size;
  final double radius;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(radius),
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [color, Color.lerp(color, Colors.white, 0.45)!],
      ),
    ),
    child: Icon(icon, color: Colors.white, size: size * 0.42),
  );
}

class Carousel extends StatelessWidget {
  const Carousel({super.key, required this.children, this.height = 236});

  final List<Widget> children;
  final double height;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: height,
    child: ListView.separated(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      scrollDirection: Axis.horizontal,
      itemCount: children.length,
      separatorBuilder: (_, _) => const SizedBox(width: 2),
      itemBuilder: (_, i) => children[i],
    ),
  );
}

/// Generated cover for a mix: a gradient with the mix name, plus artwork from its songs.
class MixCover extends StatelessWidget {
  const MixCover({super.key, required this.title, required this.color, this.artworkUrl = '', this.size = 150});

  final String title;
  final Color color;
  final String artworkUrl;
  final double size;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(6),
    child: SizedBox(
      width: size,
      height: size,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (artworkUrl.isNotEmpty) Artwork(url: artworkUrl, size: size, radius: 0),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  color.withValues(alpha: artworkUrl.isEmpty ? 1 : 0.35),
                  color,
                ],
              ),
            ),
          ),
          Positioned(
            left: 10,
            right: 10,
            bottom: 10,
            child: Text(
              title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w900,
                fontSize: size * 0.13,
                height: 1.05,
                letterSpacing: -0.5,
              ),
            ),
          ),
          Positioned(
            left: 10,
            top: 8,
            child: Container(
              width: size * 0.12,
              height: size * 0.12,
              decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
              child: Icon(Icons.graphic_eq, size: size * 0.08, color: color),
            ),
          ),
        ],
      ),
    ),
  );
}
