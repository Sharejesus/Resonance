import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../providers/library_providers.dart';
import '../../widgets/library_items.dart';
import '../settings/settings_screen.dart';
import '../../widgets/playlist_import.dart';

class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  bool _searching = false;

  void _open(Widget page) => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  @override
  Widget build(BuildContext context) {
    final view = ref.watch(libraryViewProvider);
    final entries = libraryEntries(ref, view);
    final loading = ref.watch(playlistsProvider).isLoading;
    final theme = Theme.of(context);

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          onRefresh: () async {
            ref
              ..invalidate(playlistsProvider)
              ..invalidate(followedProvider)
              ..invalidate(likedProvider);
            await ref.read(playlistsProvider.future);
          },
          child: CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 4, 4),
                  child: Row(
                    children: [
                      Expanded(
                        child: _searching
                            ? TextField(
                                autofocus: true,
                                decoration: const InputDecoration(
                                  hintText: 'Search in Your Library',
                                  border: InputBorder.none,
                                ),
                                onChanged: (q) => ref.read(libraryViewProvider.notifier).set(view.copyWith(query: q)),
                              )
                            : Text('Your Library', style: theme.textTheme.headlineMedium),
                      ),
                      IconButton(
                        tooltip: _searching ? 'Close search' : 'Search in Your Library',
                        icon: Icon(_searching ? Icons.close : Icons.search),
                        onPressed: () {
                          if (_searching) ref.read(libraryViewProvider.notifier).set(view.copyWith(query: ''));
                          setState(() => _searching = !_searching);
                        },
                      ),
                      IconButton(
                        tooltip: 'Create or import playlist',
                        icon: const Icon(Icons.add),
                        onPressed: () => showCreateMenu(context, ref),
                      ),
                      IconButton(
                        tooltip: 'Settings',
                        icon: const Icon(Icons.settings_outlined),
                        onPressed: () => _open(const SettingsScreen()),
                      ),
                    ],
                  ),
                ),
              ),
              const SliverToBoxAdapter(child: LibraryControls()),
              if (loading && entries.length <= 4)
                const SliverToBoxAdapter(child: LinearProgressIndicator(minHeight: 2)),
              if (view.grid)
                SliverPadding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  sliver: SliverGrid(
                    gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                      maxCrossAxisExtent: 200,
                      childAspectRatio: 0.74,
                    ),
                    delegate: SliverChildBuilderDelegate(
                      childCount: entries.length,
                      (context, i) => LayoutBuilder(
                        builder: (context, c) =>
                            LibraryGridCard(entry: entries[i], onOpen: _open, size: c.maxWidth - 20),
                      ),
                    ),
                  ),
                )
              else
                SliverList.builder(
                  itemCount: entries.length,
                  itemBuilder: (_, i) => LibraryEntryTile(entry: entries[i], onOpen: _open),
                ),
              if (entries.isEmpty)
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.all(32),
                    child: Center(child: Text('Nothing here yet.')),
                  ),
                ),
              const SliverToBoxAdapter(child: SizedBox(height: 140)),
            ],
          ),
        ),
      ),
    );
  }
}
