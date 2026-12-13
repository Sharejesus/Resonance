import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../models/track.dart';
import '../providers/app_providers.dart';
import '../providers/library_providers.dart';
import '../providers/player_provider.dart';
import '../theme.dart';
import 'common.dart';
import 'track_actions.dart';

/// Page layout for a playlist, album, artist, podcast or Liked Songs: a coloured header
/// with big artwork and title, an action row with the play button, then [slivers].
class CollectionPage extends ConsumerStatefulWidget {
  const CollectionPage({
    super.key,
    required this.kind,
    required this.title,
    required this.tracks,
    required this.slivers,
    this.subtitle = '',
    this.artworkUrl = '',
    this.icon = Icons.queue_music,
    this.color,
    this.circleArt = false,
    this.shuffle = true,
    this.downloadAll = true,
    this.actions = const [],
    this.menu,
    this.description,
  });

  /// Small label above the title: "Playlist", "Album", "Artist"...
  final String kind;
  final String title;
  final String subtitle;
  final String artworkUrl;
  final IconData icon;
  final Color? color;
  final bool circleArt;
  final List<Track> tracks;
  final List<Widget> slivers;
  final bool shuffle;
  final bool downloadAll;
  final List<Widget> actions;
  final Widget? menu;
  final Widget? description;

  @override
  ConsumerState<CollectionPage> createState() => _CollectionPageState();
}

class _CollectionPageState extends ConsumerState<CollectionPage> {
  final _scroll = ScrollController();
  double _titleOpacity = 0;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(() {
      final o = ((_scroll.offset - 220) / 60).clamp(0.0, 1.0);
      if (o != _titleOpacity) setState(() => _titleOpacity = o);
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _downloadAll() async {
    final missing = widget.tracks.where((t) => !t.downloaded).toList();
    if (missing.isEmpty) {
      showMessage(context, 'Everything here is already downloaded.');
      return;
    }
    await runAction(context, () async {
      final api = ref.read(apiProvider);
      for (final t in missing) {
        await api.download(t.id);
      }
      refreshTrackLists(ref);
    }, success: 'Downloading ${missing.length} ${missing.length == 1 ? 'item' : 'items'}… see Downloads');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = widget.color ?? AppColors.forName(widget.title);
    final wide = MediaQuery.sizeOf(context).width >= 700;
    final player = ref.read(playerProvider.notifier);
    final current = ref.watch(playerProvider.select((s) => s.current));
    final playing = ref.watch(playerProvider.select((s) => s.playing));
    final isThis = current != null && widget.tracks.contains(current);
    final allDownloaded = widget.tracks.isNotEmpty && widget.tracks.every((t) => t.downloaded);
    final artSize = wide ? 220.0 : 200.0;

    final art = DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(widget.circleArt ? artSize / 2 : 6),
        boxShadow: const [BoxShadow(color: Color(0x99000000), blurRadius: 40, offset: Offset(0, 8))],
      ),
      child: widget.artworkUrl.isEmpty && !widget.circleArt
          ? GradientIcon(icon: widget.icon, color: color, size: artSize, radius: 6)
          : Artwork(
              url: widget.artworkUrl,
              size: artSize,
              radius: widget.circleArt ? artSize / 2 : 6,
              icon: widget.icon,
            ),
    );
    final titleBlock = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(widget.kind, style: theme.textTheme.labelLarge?.copyWith(fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        Text(
          widget.title,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: (wide ? theme.textTheme.displaySmall : theme.textTheme.headlineMedium)?.copyWith(height: 1.05),
        ),
        if (widget.subtitle.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(widget.subtitle, style: theme.textTheme.bodyMedium?.copyWith(color: Colors.white70)),
        ],
      ],
    );

    return Scaffold(
      backgroundColor: theme.colorScheme.surface,
      body: CustomScrollView(
        controller: _scroll,
        slivers: [
          SliverAppBar(
            pinned: true,
            backgroundColor: Color.lerp(color, Colors.black, 0.55)!.withValues(alpha: _titleOpacity),
            title: Opacity(
              opacity: _titleOpacity,
              child: Text(widget.title, style: theme.textTheme.titleLarge),
            ),
          ),
          SliverToBoxAdapter(
            child: Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color.lerp(color, Colors.black, 0.15)!, Color.lerp(color, theme.colorScheme.surface, 0.85)!],
                ),
              ),
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
              child: wide
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        art,
                        const SizedBox(width: 24),
                        Expanded(child: titleBlock),
                      ],
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Center(child: art),
                        const SizedBox(height: 20),
                        titleBlock,
                      ],
                    ),
            ),
          ),
          SliverToBoxAdapter(
            child: Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color.lerp(color, theme.colorScheme.surface, 0.85)!, theme.colorScheme.surface],
                ),
              ),
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Row(
                children: [
                  RoundPlayButton(
                    size: 56,
                    playing: isThis && playing,
                    onPressed: widget.tracks.isEmpty
                        ? null
                        : () => isThis ? player.togglePlay() : player.playTracks(widget.tracks),
                  ),
                  const SizedBox(width: 12),
                  if (widget.shuffle)
                    IconButton(
                      iconSize: 30,
                      tooltip: 'Shuffle play',
                      icon: const Icon(Icons.shuffle),
                      onPressed: widget.tracks.isEmpty ? null : () => player.playTracks([...widget.tracks]..shuffle()),
                    ),
                  if (widget.downloadAll)
                    IconButton(
                      iconSize: 30,
                      tooltip: allDownloaded ? 'Downloaded' : 'Download all',
                      icon: Icon(
                        allDownloaded ? Icons.arrow_circle_down : Icons.download_for_offline_outlined,
                        color: allDownloaded ? theme.colorScheme.primary : null,
                      ),
                      onPressed: widget.tracks.isEmpty ? null : _downloadAll,
                    ),
                  ...widget.actions,
                  const Spacer(),
                  ?widget.menu,
                ],
              ),
            ),
          ),
          if (widget.description != null)
            SliverToBoxAdapter(
              child: Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 12), child: widget.description),
            ),
          ...widget.slivers,
          const SliverToBoxAdapter(child: SizedBox(height: 32)),
        ],
      ),
    );
  }
}
