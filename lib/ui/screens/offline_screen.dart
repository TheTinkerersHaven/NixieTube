// The offline interface: what the app is when there is no network. Home,
// search and library all read the downloaded songs alone (see
// [OfflineLibrary]), and playing one opens its file through the proxy, so
// nothing here ever reaches for the internet.
//
// The pages are built from the same pieces as the online ones — [screenList]
// for the scroll, [SectionHeader] over each block, [TrackRow] for a song and
// [BrowseRail] for a run of covers — so the offline face reads as the app
// with its shelves emptied of anything that needs a connection.

import 'dart:math' show Random;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:m3e_core/m3e_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/sys/haptics.dart';
import 'package:nixietube/ui/state/app_state_provider.dart';
import 'package:nixietube/ui/state/offline_library.dart';
import 'package:nixietube/ui/state/player_providers.dart'
    show playerStateProvider;
import 'package:nixietube/ui/theme.dart';
import 'package:nixietube/ui/widgets/cards.dart';
import 'package:nixietube/ui/widgets/rails.dart';
import 'package:nixietube/ui/widgets/screen_list.dart';
import 'package:nixietube/ui/widgets/track_row.dart';
import 'package:silky_scroll/silky_scroll.dart';

/// Which of the three offline views a page shows.
enum OfflineTab {
  /// Downloaded songs with their albums, playlists and artists.
  home,

  /// The same library, filtered by a query.
  search,

  /// The same library, browsed by category.
  library,
}

/// How many songs the home view previews before the collections.
const int _recentCount = 5;

/// The narrowest a collection card may get in the library grid.
const double _cardSlot = 150;

/// The cloud beside the header's title: a touch under the headline's cap
/// height, so it sits on the word rather than over it.
const double _headerIconSize = 26;

/// The offline stand-in for Home, Search and Library.
///
/// One widget for all three: the shell still switches between the pages,
/// and each shows the downloaded library in its own shape.
class OfflineBrowser extends ConsumerStatefulWidget {
  /// Shows [tab]'s view of the downloaded library.
  const OfflineBrowser({super.key, required this.tab});

  /// Which view this page is.
  final OfflineTab tab;

  @override
  ConsumerState<OfflineBrowser> createState() => _OfflineBrowserState();
}

class _OfflineBrowserState extends ConsumerState<OfflineBrowser> {
  final TextEditingController _search = TextEditingController();

  /// The query the search page is filtered by.
  String _query = '';

  /// The collection opened in place, if any (an album, playlist or artist).
  OfflineCollection? _open;

  /// Plays [tracks] from [index], straight through the player: a single
  /// downloaded song must not turn into a radio station (the online app's
  /// playSongs does that), because a radio needs the network.
  void _play(List<Track> tracks, int index, {String? source}) {
    if (tracks.isEmpty) return;
    ref
        .read(appStateProvider.notifier)
        .player
        .playTracks(tracks, index, source);
  }

  void _shuffle(List<Track> tracks, {String? source}) {
    if (tracks.isEmpty) return;
    final shuffled = [...tracks]..shuffle(Random());
    _play(shuffled, 0, source: source);
  }

  /// The card a collection shows in a rail: its cover, name and song count.
  BrowseItem _card(OfflineCollection collection) {
    final artwork = collection.artwork;

    return BrowseItem(
      title: collection.title,
      subtitle: _tracks(collection.tracks.length),
      browseId: collection.id,
      thumbnails: [if (artwork != null) Thumbnail(artwork)],
    );
  }

  /// The same rows the online lists use, so a downloaded song keeps its
  /// menus (copy, share, download) and its playing highlight.
  Widget _rows(
    WidgetRef ref,
    List<Track> tracks, {
    String? source,
    required List<Track> queue,
  }) {
    final playing = ref.watch(
      playerStateProvider.select((s) => s.current?.videoId),
    );

    return Column(
      children: [
        for (var i = 0; i < tracks.length; i++)
          TrackRow(
            track: tracks[i],
            playing: playing == tracks[i].videoId,
            onPlay: () {
              final at = queue.indexOf(tracks[i]);
              _play(queue, at < 0 ? 0 : at, source: source);
            },
          ),
      ],
    );
  }

  Widget _section(String title, Widget child) => Padding(
    padding: const EdgeInsets.only(bottom: spaceLg),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SectionHeader(title: title),
        const SizedBox(height: spaceSm),
        child,
      ],
    ),
  );

  /// A rail of collections, opened in place. Artists wear circular art, as
  /// they do online.
  Widget _rail(
    List<OfflineCollection> collections, {
    required String title,
    bool circular = false,
  }) => BrowseRail(
    title: title,
    items: [for (final collection in collections) _card(collection)],
    circular: circular,
    onOpen: (item) {
      final found = collections.where((c) => c.id == item.browseId).firstOrNull;
      if (found != null) setState(() => _open = found);
    },
  );

  Widget _home(BuildContext context, OfflineLibrary library) {
    if (library.isEmpty) {
      return _EmptyOffline(
        onOnline: ref.read(appStateProvider.notifier).goOnline,
      );
    }
    final recent = library.songs.take(_recentCount).toList();

    return screenList(
      children: [
        Row(
          children: [
            M3EFilledButton.icon(
              onPressed: Haptics.tapThen(
                () => _play(library.songs, 0, source: 'Downloads'),
              ),
              icon: const Icon(Icons.play_arrow_rounded),
              label: const Text('Play all'),
            ),
            const SizedBox(width: spaceSm),
            M3EFilledButton.tonal(
              onPressed: Haptics.tapThen(
                () => _shuffle(library.songs, source: 'Downloads'),
              ),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.shuffle_rounded, size: 18),
                  SizedBox(width: spaceXs),
                  Text('Shuffle'),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: spaceLg),
        _section(
          'Recently saved',
          _rows(
            ref,
            recent,
            source: 'Downloads',
            queue: library.songs,
          ),
        ),
        if (library.albums.isNotEmpty) _rail(library.albums, title: 'Albums'),
        if (library.playlists.isNotEmpty)
          _rail(library.playlists, title: 'Playlists'),
        if (library.artists.isNotEmpty)
          _rail(library.artists, title: 'Artists', circular: true),
        const SizedBox(height: spaceXs),
        Text(
          '${library.songs.length} songs saved. Playing one needs no '
          'network.',
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ],
    );
  }

  Widget _searchPage(BuildContext context, OfflineLibrary library) {
    final results = library.where(_query);
    final query = _query.trim();

    return screenList(
      children: [
        TextField(
          controller: _search,
          onChanged: (value) => setState(() => _query = value),
          decoration: InputDecoration(
            labelText: 'Search your downloads',
            prefixIcon: const Icon(Icons.search_rounded),
            suffixIcon: query.isEmpty
                ? null
                : IconButton(
                    icon: const Icon(Icons.close_rounded),
                    tooltip: 'Clear search',
                    onPressed: Haptics.tapThen(() {
                      _search.clear();
                      setState(() => _query = '');
                    }),
                  ),
          ),
        ),
        const SizedBox(height: spaceLg),
        if (query.isEmpty)
          _Hint(
            text: library.isEmpty
                ? 'Nothing downloaded yet.'
                : 'Search across ${library.songs.length} downloaded songs, '
                      'their albums, playlists and artists.',
          )
        else if (results.isEmpty)
          _Hint(text: 'Nothing downloaded matches "$_query".')
        else ...[
          if (results.songs.isNotEmpty)
            _section(
              'Songs',
              _rows(
                ref,
                results.songs,
                source: 'Search',
                queue: results.songs,
              ),
            ),
          if (results.albums.isNotEmpty) _rail(results.albums, title: 'Albums'),
          if (results.playlists.isNotEmpty)
            _rail(results.playlists, title: 'Playlists'),
          if (results.artists.isNotEmpty)
            _rail(results.artists, title: 'Artists', circular: true),
        ],
      ],
    );
  }

  Widget _libraryPage(BuildContext context, OfflineLibrary library) {
    if (library.isEmpty) {
      return const Center(child: _Hint(text: 'Nothing downloaded yet.'));
    }
    // The online library is a strip of tabs over grids of covers; the offline
    // one reads the same way, listing only the shelves that hold something.
    final tabs = <({String label, Widget view})>[
      if (library.songs.isNotEmpty)
        (
          label: 'Songs',
          view: screenList(
            children: [
              _rows(
                ref,
                library.songs,
                source: 'Downloads',
                queue: library.songs,
              ),
            ],
          ),
        ),
      if (library.albums.isNotEmpty)
        (label: 'Albums', view: _collectionGrid(library.albums)),
      if (library.playlists.isNotEmpty)
        (label: 'Playlists', view: _collectionGrid(library.playlists)),
      if (library.artists.isNotEmpty)
        (label: 'Artists', view: _collectionGrid(library.artists)),
    ];

    return DefaultTabController(
      length: tabs.length,
      child: Column(
        children: [
          TabBar(tabs: [for (final tab in tabs) Tab(text: tab.label)]),
          Expanded(
            child: TabBarView(
              children: [for (final tab in tabs) tab.view],
            ),
          ),
        ],
      ),
    );
  }

  /// A tab of covers, shaped like the online library's playlist grid.
  Widget _collectionGrid(List<OfflineCollection> collections) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final cols = (constraints.maxWidth / _cardSlot).floor().clamp(2, 8);

        return SilkyGridView.builder(
          scrollSpeed: 1.5,
          silkyScrollDuration: const Duration(milliseconds: 700),
          animationCurve: Curves.easeOutQuart,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: cols,
          ),
          padding: const EdgeInsets.fromLTRB(
            screenPadding,
            spaceSm,
            screenPadding,
            screenPadding + playerBarClearance,
          ),
          itemCount: collections.length,
          itemBuilder: (context, index) {
            final collection = collections[index];

            return QuickPickCard(
              title: collection.title,
              subtitle: _tracks(collection.tracks.length),
              art: collection.artwork,
              onTap: () => setState(() => _open = collection),
            );
          },
        );
      },
    );
  }

  /// One collection opened in place: its songs, above a way back to the
  /// shelves.
  Widget _collectionView(BuildContext context, OfflineCollection collection) {
    final theme = Theme.of(context);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(
            screenPadding,
            0,
            screenPadding,
            spaceSm,
          ),
          child: Row(
            children: [
              IconButton(
                icon: const Icon(Icons.arrow_back_rounded),
                tooltip: 'Back',
                onPressed: Haptics.tapThen(() => setState(() => _open = null)),
              ),
              const SizedBox(width: spaceXs),
              Expanded(
                child: Text(
                  collection.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.titleLarge,
                ),
              ),
              M3EFilledButton.icon(
                onPressed: Haptics.tapThen(
                  () => _play(
                    collection.tracks,
                    0,
                    source: collection.title,
                  ),
                ),
                icon: const Icon(Icons.play_arrow_rounded),
                label: const Text('Play'),
              ),
            ],
          ),
        ),
        Expanded(
          child: screenList(
            children: [
              _rows(
                ref,
                collection.tracks,
                source: collection.title,
                queue: collection.tracks,
              ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final downloads = ref.watch(
      appShellStateProvider.select((s) => s.downloads),
    );
    final playlists = ref.watch(
      libraryStateProvider.select((s) => s.playlists),
    );
    final state = ref.read(appStateProvider.notifier);
    if (downloads == null) {
      return _Frame(
        child: _EmptyOffline(onOnline: state.goOnline, playable: false),
      );
    }

    return ListenableBuilder(
      listenable: downloads,
      builder: (context, _) {
        final library = OfflineLibrary.from(
          downloads.downloaded(),
          playlistTitles: {for (final p in playlists) p.id: p.title},
        );
        final open = _open;
        if (open != null) return _collectionView(context, open);

        return switch (widget.tab) {
          OfflineTab.home => _Frame(child: _home(context, library)),
          OfflineTab.search => _Frame(child: _searchPage(context, library)),
          OfflineTab.library => _Frame(child: _libraryPage(context, library)),
        };
      },
    );
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }
}

/// One page's frame: the offline header over the content.
class _Frame extends ConsumerWidget {
  const _Frame({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.read(appStateProvider.notifier);
    final theme = Theme.of(context);
    // The header clears the status bar on a phone and shares the page's own
    // gutter on a desktop, so it lines up with the rows and rails below it.
    final top = isCompactLayout(context)
        ? MediaQuery.viewPaddingOf(context).top + spaceSm
        : spaceLg;

    return Column(
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(screenPadding, top, screenPadding, 0),
          child: Row(
            children: [
              Icon(
                Icons.cloud_off_rounded,
                size: _headerIconSize,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(width: spaceSm),
              // The title sits on the icon's own centre line: a top-aligned
              // row left the cloud floating above the word it belongs to.
              Expanded(
                child: Text(
                  'Offline',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.headlineMedium,
                ),
              ),
              const SizedBox(width: spaceSm),
              M3ETextButton(
                onPressed: Haptics.tapThen(state.goOnline),
                child: const Text('Go online'),
              ),
            ],
          ),
        ),
        const SizedBox(height: spaceXs),
        Expanded(child: child),
      ],
    );
  }
}

/// Nothing downloaded: says what the interface is for and offers the way out.
class _EmptyOffline extends StatelessWidget {
  const _EmptyOffline({required this.onOnline, this.playable = true});

  final VoidCallback onOnline;
  final bool playable;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(screenPadding),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.download_for_offline_outlined,
              size: 48,
              color: scheme.onSurfaceVariant,
            ),
            const SizedBox(height: spaceMd),
            Text('Nothing downloaded yet', style: text.titleMedium),
            const SizedBox(height: spaceXs),
            Text(
              playable
                  ? 'Songs you download from their menu appear here, ready '
                        'to play without the internet.'
                  : 'Downloads are not available in this build.',
              textAlign: TextAlign.center,
              style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: spaceMd),
            M3EFilledButton.tonal(
              onPressed: Haptics.tapThen(onOnline),
              child: const Text('Go online'),
            ),
          ],
        ),
      ),
    );
  }
}

/// A line of plain guidance.
class _Hint extends StatelessWidget {
  const _Hint({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Padding(
      padding: const EdgeInsets.only(top: spaceSm),
      child: Text(
        text,
        style: theme.textTheme.bodyMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

/// "1 song" / "N songs".
String _tracks(int count) => count == 1 ? '1 song' : '$count songs';
