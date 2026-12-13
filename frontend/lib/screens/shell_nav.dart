import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../providers/app_providers.dart';

/// One navigator per tab, so pages open inside the current tab and the player bar,
/// sidebar and tab bar stay put.
final tabNavigatorKeys = List.generate(4, (_) => GlobalKey<NavigatorState>());

/// Opens [page] in the current tab (from the sidebar, player bar or full-screen player).
void openInShell(WidgetRef ref, Widget page) {
  final navigator = tabNavigatorKeys[ref.read(tabProvider)].currentState;
  navigator?.push(MaterialPageRoute<void>(builder: (_) => page));
}

/// What the right-hand panel shows on wide screens.
enum SidePanel { none, queue, lyrics }

class SidePanelNotifier extends Notifier<SidePanel> {
  @override
  SidePanel build() => SidePanel.none;

  void toggle(SidePanel panel) => state = state == panel ? SidePanel.none : panel;
}

final sidePanelProvider = NotifierProvider<SidePanelNotifier, SidePanel>(SidePanelNotifier.new);
