import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../models/collections.dart';
import '../providers/app_providers.dart';
import '../providers/playback_settings.dart';
import '../providers/player_provider.dart';

/// Search bar shown at the top of every tab. Suggestions come from the local library
/// immediately plus a debounced (400 ms) source search; submitting opens Browse results.
class GlobalSearchBar extends ConsumerStatefulWidget {
  const GlobalSearchBar({super.key, this.trailing = const []});

  final List<Widget> trailing;

  @override
  ConsumerState<GlobalSearchBar> createState() => _GlobalSearchBarState();
}

class _GlobalSearchBarState extends ConsumerState<GlobalSearchBar> {
  static const _debounce = Duration(milliseconds: 400);
  final _controller = SearchController();
  Timer? _timer;
  String _lastQuery = '';
  List<Suggestion> _lastResults = const [];

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _submit(String query) {
    if (query.trim().isEmpty) return;
    if (_controller.isOpen) _controller.closeView(query);
    FocusManager.instance.primaryFocus?.unfocus();
    ref.read(recentSearchesProvider.notifier).add(query);
    ref.read(searchQueryProvider.notifier).submit(query);
    ref.read(tabProvider.notifier).select(1);
  }

  Future<List<Suggestion>> _suggestions(String query) async {
    if (query.trim().length < 2) return const [];
    if (query == _lastQuery) return _lastResults;
    final completer = Completer<bool>();
    _timer?.cancel();
    _timer = Timer(_debounce, () => completer.complete(true));
    // Superseded keystrokes never complete their timer; time out so their futures settle.
    final fired = await completer.future.timeout(_debounce * 2, onTimeout: () => false);
    if (!fired || _controller.text != query) return _lastResults;
    try {
      _lastResults = await ref.read(apiProvider).suggest(query);
      _lastQuery = query;
    } on Exception {
      // Suggestions are best-effort; the search itself still works.
    }
    return _lastResults;
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(searchQueryProvider, (_, next) {
      if (_controller.text != next) _controller.text = next;
    });
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
      child: SearchAnchor(
        searchController: _controller,
        viewOnSubmitted: _submit,
        builder: (context, controller) => SearchBar(
          controller: controller,
          hintText: 'What do you want to listen to?',
          leading: const Icon(Icons.search),
          trailing: [
            if (controller.text.isNotEmpty)
              IconButton(
                tooltip: 'Clear',
                icon: const Icon(Icons.close),
                onPressed: () {
                  controller.clear();
                  ref.read(searchQueryProvider.notifier).submit('');
                },
              ),
            ...widget.trailing,
          ],
          onTap: controller.openView,
          onChanged: (_) => controller.openView(),
          onSubmitted: _submit,
          elevation: const WidgetStatePropertyAll(0),
        ),
        suggestionsBuilder: (context, controller) async {
          final query = controller.text;
          if (query.trim().isEmpty) {
            return [
              for (final q in ref.read(recentSearchesProvider))
                ListTile(leading: const Icon(Icons.history), title: Text(q), onTap: () => _submit(q)),
            ];
          }
          final items = await _suggestions(query);
          return [
            if (query.trim().isNotEmpty)
              ListTile(
                leading: const Icon(Icons.search),
                title: Text('Search for "$query"'),
                onTap: () => _submit(query),
              ),
            for (final s in items)
              ListTile(
                leading: Icon(switch (s.kind) {
                  'artist' => Icons.person_outline,
                  'podcast' => Icons.podcasts,
                  'track' => Icons.music_note,
                  _ => Icons.north_west,
                }),
                title: Text(s.text, maxLines: 1, overflow: TextOverflow.ellipsis),
                onTap: () async {
                  if (s.trackId == null) {
                    _submit(s.text);
                    return;
                  }
                  controller.closeView(s.text);
                  try {
                    final track = await ref.read(apiProvider).trackById(s.trackId!);
                    await ref.read(playerProvider.notifier).playTrack(track);
                  } on Exception {
                    _submit(s.text);
                  }
                },
              ),
          ];
        },
      ),
    );
  }
}
