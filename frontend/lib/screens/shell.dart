import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../providers/app_providers.dart';
import '../providers/library_providers.dart';
import '../providers/player_provider.dart';
import '../theme.dart';
import '../widgets/library_items.dart';
import '../widgets/lyrics_view.dart';
import '../widgets/mini_player.dart';
import '../widgets/now_playing_bar.dart';
import 'browse/browse_screen.dart';
import 'for_you/for_you_screen.dart';
import 'home/home_screen.dart';
import 'library/library_screen.dart';
import 'player/player_screen.dart';
import 'player/queue_sheet.dart';
import 'settings/settings_screen.dart';
import 'shell_nav.dart';

/// Width from which the desktop layout (sidebar + player bar) is used.
const wideLayoutWidth = 900.0;

/// Root layout: one Navigator per tab so the player and navigation persist.
class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key});

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  static const _roots = <Widget>[HomeScreen(), BrowseScreen(), LibraryScreen(), ForYouScreen()];
  final _focus = FocusNode(debugLabel: 'shortcuts');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _showDisclaimerIfNeeded();
      unawaited(_checkNewEpisodes());
    });
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  Future<void> _checkNewEpisodes() async {
    final api = ref.read(apiProvider);
    try {
      final settings = await api.settings();
      if (!settings.checkNewEpisodesOnOpen) return;
      await api.checkNewEpisodes();
      ref.invalidate(followedProvider);
    } on Exception {
      // Background refresh only; the Library still shows what it already knows.
    }
  }

  Future<void> _showDisclaimerIfNeeded() async {
    if (ref.read(disclaimerAcceptedProvider)) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(Icons.headphones),
        title: const Text('Welcome to Resonance'),
        content: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 420), child: const Text(disclaimerText)),
        actions: [
          FilledButton(
            onPressed: () {
              ref.read(disclaimerAcceptedProvider.notifier).accept();
              Navigator.of(dialogContext).pop();
            },
            child: const Text('Got it'),
          ),
        ],
      ),
    );
  }

  void _selectTab(int index) {
    final current = ref.read(tabProvider);
    if (index == current) {
      // Re-selecting the active tab returns to its root screen.
      tabNavigatorKeys[index].currentState?.popUntil((route) => route.isFirst);
    }
    ref.read(tabProvider.notifier).select(index);
  }

  /// Desktop-style keyboard shortcuts. Ignored while typing in a text field.
  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    final focused = FocusManager.instance.primaryFocus?.context;
    if (focused != null && focused.findAncestorStateOfType<EditableTextState>() != null) {
      return KeyEventResult.ignored;
    }
    final keys = HardwareKeyboard.instance;
    final mod = keys.isControlPressed || keys.isMetaPressed;
    final player = ref.read(playerProvider.notifier);
    final key = event.logicalKey;
    void volume(double delta) => player.setVolume(ref.read(volumeProvider) + delta);

    if (event is KeyDownEvent && key == LogicalKeyboardKey.space) {
      unawaited(player.togglePlay());
    } else if (mod && key == LogicalKeyboardKey.arrowRight) {
      unawaited(player.next());
    } else if (mod && key == LogicalKeyboardKey.arrowLeft) {
      unawaited(player.previous());
    } else if (keys.isShiftPressed && key == LogicalKeyboardKey.arrowRight) {
      unawaited(player.seekBy(const Duration(seconds: 10)));
    } else if (keys.isShiftPressed && key == LogicalKeyboardKey.arrowLeft) {
      unawaited(player.seekBy(const Duration(seconds: -10)));
    } else if (mod && key == LogicalKeyboardKey.arrowUp) {
      volume(10);
    } else if (mod && key == LogicalKeyboardKey.arrowDown) {
      volume(-10);
    } else if (event is KeyDownEvent && mod && key == LogicalKeyboardKey.keyS) {
      player.toggleShuffle();
    } else if (event is KeyDownEvent && mod && key == LogicalKeyboardKey.keyR) {
      player.cycleRepeat();
    } else if (event is KeyDownEvent && mod && key == LogicalKeyboardKey.keyL) {
      _selectTab(1);
    } else if (event is KeyDownEvent && keys.isAltPressed && keys.isShiftPressed && key == LogicalKeyboardKey.keyB) {
      final track = ref.read(playerProvider).current;
      if (track != null) unawaited(toggleLike(context, ref, track));
    } else if (event is KeyDownEvent && key == LogicalKeyboardKey.slash && keys.isShiftPressed) {
      unawaited(showShortcuts(context));
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final tab = ref.watch(tabProvider);
    ref.listen(messageProvider, (_, message) {
      if (message == null) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(message.text)));
    });
    final wide = MediaQuery.sizeOf(context).width >= wideLayoutWidth;

    final pages = IndexedStack(
      index: tab,
      children: [
        for (var i = 0; i < 4; i++)
          Navigator(
            key: tabNavigatorKeys[i],
            onGenerateRoute: (_) => MaterialPageRoute<void>(builder: (_) => _roots[i]),
          ),
      ],
    );

    return Focus(
      focusNode: _focus,
      autofocus: true,
      onKeyEvent: _onKey,
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          final navigator = tabNavigatorKeys[tab].currentState;
          if (navigator != null && navigator.canPop()) {
            navigator.pop();
          } else if (tab != 0) {
            ref.read(tabProvider.notifier).select(0);
          }
        },
        child: wide ? _wide(pages, tab) : _narrow(pages, tab),
      ),
    );
  }

  Widget _narrow(Widget pages, int tab) => Scaffold(
    body: pages,
    bottomNavigationBar: DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0x00000000), Color(0xE6000000), Colors.black],
          stops: [0, 0.35, 1],
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const MiniPlayer(),
          NavigationBar(
            selectedIndex: tab,
            backgroundColor: Colors.transparent,
            onDestinationSelected: _selectTab,
            destinations: const [
              NavigationDestination(
                icon: Icon(Icons.home_outlined),
                selectedIcon: Icon(Icons.home_filled),
                label: 'Home',
              ),
              NavigationDestination(icon: Icon(Icons.search), selectedIcon: Icon(Icons.manage_search), label: 'Search'),
              NavigationDestination(
                icon: Icon(Icons.library_music_outlined),
                selectedIcon: Icon(Icons.library_music),
                label: 'Your Library',
              ),
              NavigationDestination(
                icon: Icon(Icons.auto_awesome_outlined),
                selectedIcon: Icon(Icons.auto_awesome),
                label: 'For You',
              ),
            ],
          ),
        ],
      ),
    ),
  );

  Widget _wide(Widget pages, int tab) {
    final panel = ref.watch(sidePanelProvider);
    final track = ref.watch(playerProvider.select((s) => s.current));
    final showPanel = panel != SidePanel.none && track != null && !(panel == SidePanel.lyrics && track.isEpisode);
    return Scaffold(
      backgroundColor: Colors.black,
      body: Column(
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    width: 300,
                    child: _Sidebar(tab: tab, onSelect: _selectTab),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ClipRRect(borderRadius: BorderRadius.circular(8), child: pages),
                  ),
                  if (showPanel) ...[
                    const SizedBox(width: 8),
                    SizedBox(
                      width: 360,
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: panel == SidePanel.queue
                            ? const Material(color: AppColors.surface, child: QueueSheet())
                            : Material(
                                color: trackColor(track),
                                child: Column(
                                  children: [
                                    ListTile(
                                      title: Text('Lyrics', style: Theme.of(context).textTheme.titleMedium),
                                      trailing: IconButton(
                                        icon: const Icon(Icons.close, color: Colors.white),
                                        onPressed: () => ref.read(sidePanelProvider.notifier).toggle(SidePanel.lyrics),
                                      ),
                                    ),
                                    Expanded(
                                      child: LyricsView(key: ValueKey(track.id), track: track),
                                    ),
                                  ],
                                ),
                              ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const NowPlayingBar(),
        ],
      ),
    );
  }
}

class _Sidebar extends ConsumerWidget {
  const _Sidebar({required this.tab, required this.onSelect});

  final int tab;
  final void Function(int) onSelect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    Widget nav(int index, IconData icon, IconData selected, String label) => ListTile(
      leading: Icon(tab == index ? selected : icon, color: tab == index ? Colors.white : AppColors.subtle, size: 26),
      title: Text(
        label,
        style: theme.textTheme.titleMedium?.copyWith(color: tab == index ? Colors.white : AppColors.subtle),
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      onTap: () => onSelect(index),
    );
    final entries = libraryEntries(ref, ref.watch(libraryViewProvider));
    void open(Widget page) => openInShell(ref, page);

    return Column(
      children: [
        Material(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
            child: Column(
              children: [
                nav(0, Icons.home_outlined, Icons.home_filled, 'Home'),
                nav(1, Icons.search, Icons.manage_search, 'Search'),
                nav(3, Icons.auto_awesome_outlined, Icons.auto_awesome, 'For You'),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: Material(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(8),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 4, 4, 0),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextButton.icon(
                          style: TextButton.styleFrom(
                            alignment: Alignment.centerLeft,
                            foregroundColor: AppColors.subtle,
                          ),
                          icon: const Icon(Icons.library_music, size: 26),
                          label: Text(
                            'Your Library',
                            style: theme.textTheme.titleMedium?.copyWith(color: AppColors.subtle),
                          ),
                          onPressed: () => onSelect(2),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Create playlist',
                        icon: const Icon(Icons.add),
                        onPressed: () => createPlaylist(context, ref),
                      ),
                      IconButton(
                        tooltip: 'Settings',
                        icon: const Icon(Icons.settings_outlined),
                        onPressed: () => openInShell(ref, const SettingsScreen()),
                      ),
                    ],
                  ),
                ),
                const LibraryControls(showGridToggle: false),
                Expanded(
                  child: ListView.builder(
                    padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                    itemCount: entries.length,
                    itemBuilder: (_, i) => LibraryEntryTile(entry: entries[i], onOpen: open, dense: true),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

Future<void> showShortcuts(BuildContext context) => showDialog<void>(
  context: context,
  builder: (dialogContext) {
    const shortcuts = <(String, String)>[
      ('Space', 'Play / pause'),
      ('Ctrl + →  /  Ctrl + ←', 'Next / previous'),
      ('Shift + →  /  Shift + ←', 'Forward / back 10 seconds'),
      ('Ctrl + ↑  /  Ctrl + ↓', 'Volume up / down'),
      ('Ctrl + S', 'Shuffle'),
      ('Ctrl + R', 'Repeat'),
      ('Ctrl + L', 'Search'),
      ('Alt + Shift + B', 'Like the current song'),
      ('?', 'This list'),
    ];
    return AlertDialog(
      title: const Text('Keyboard shortcuts'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final (keys, action) in shortcuts)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Row(
                  children: [
                    Expanded(child: Text(action)),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: AppColors.surfaceHighest,
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(keys, style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
      actions: [TextButton(onPressed: () => Navigator.of(dialogContext).pop(), child: const Text('Close'))],
    );
  },
);
