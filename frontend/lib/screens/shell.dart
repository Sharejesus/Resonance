import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../providers/app_providers.dart';
import '../providers/library_providers.dart';
import '../widgets/mini_player.dart';
import 'browse/browse_screen.dart';
import 'for_you/for_you_screen.dart';
import 'home/home_screen.dart';
import 'library/library_screen.dart';
import 'settings/settings_screen.dart';

/// Root layout: one Navigator per tab so the bottom bar and mini player persist.
class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key});

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  final _navigatorKeys = List.generate(4, (_) => GlobalKey<NavigatorState>());
  static const _roots = <Widget>[HomeScreen(), BrowseScreen(), LibraryScreen(), ForYouScreen()];

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _showDisclaimerIfNeeded();
      unawaited(_checkNewEpisodes());
    });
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
        content: const Text(disclaimerText),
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
      // Re-tapping the active tab returns to its root screen.
      _navigatorKeys[index].currentState?.popUntil((route) => route.isFirst);
    }
    ref.read(tabProvider.notifier).select(index);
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

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        final navigator = _navigatorKeys[tab].currentState;
        if (navigator != null && navigator.canPop()) {
          navigator.pop();
        } else if (tab != 0) {
          ref.read(tabProvider.notifier).select(0);
        }
      },
      child: Scaffold(
        body: IndexedStack(
          index: tab,
          children: [
            for (var i = 0; i < 4; i++)
              Navigator(
                key: _navigatorKeys[i],
                onGenerateRoute: (_) => MaterialPageRoute<void>(builder: (_) => _roots[i]),
              ),
          ],
        ),
        bottomNavigationBar: Column(mainAxisSize: MainAxisSize.min, children: [
          const MiniPlayer(),
          NavigationBar(
            selectedIndex: tab,
            onDestinationSelected: _selectTab,
            destinations: const [
              NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: 'Home'),
              NavigationDestination(icon: Icon(Icons.search), label: 'Browse'),
              NavigationDestination(
                  icon: Icon(Icons.library_music_outlined), selectedIcon: Icon(Icons.library_music), label: 'Library'),
              NavigationDestination(
                  icon: Icon(Icons.auto_awesome_outlined), selectedIcon: Icon(Icons.auto_awesome), label: 'For You'),
            ],
          ),
        ]),
      ),
    );
  }
}
