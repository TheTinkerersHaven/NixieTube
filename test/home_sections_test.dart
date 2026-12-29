// Tests for the fixed home sections: which feed shelves the pinned
// section selectors consume, which leftovers remain, the multi-column
// row layout the song-only sections use, and the cover-rail treatment
// opted into by sections like Forgotten favorites.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/innertube/inner_tube.dart';
import 'package:nixietube/core/innertube/stream_resolver.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/screens/home_screen.dart';
import 'package:nixietube/ui/state/app_state_provider.dart';
import 'package:nixietube/ui/state/player_providers.dart'
    show playerControllerProvider;
import 'package:nixietube/ui/theme.dart';
import 'package:nixietube/ui/widgets/cards.dart';
import 'package:nixietube/ui/widgets/rails.dart';

import 'fakes.dart';

/// Items fed to [TrackColumns]: three columns of five, the last one short.
const _trackColumnItems = 12;

/// Sub-pixel slack when asserting that two items share a row.
const _rowAlignTolerancePx = 0.5;

/// Chart tracks the scripted Charts read carries.
const _scriptedGlobalTracks = 4;

Shelf _shelf(String title) => Shelf(title, const []);

/// Player engine that never really plays, mirroring the other UI tests.

/// InnerTube double feeding one scripted personalized feed, scripted
/// Explore shelves and a scripted Charts read — no network.
class _FeedTube extends InnerTube {
  List<Shelf> shelves = const [];
  List<Shelf> exploreShelves = const [];
  String? country;
  List<Track> globalTracks = const [];

  /// Scripted response to a load-more continuation, plus the token last
  /// requested (so tests can assert the right shelf was reloaded).
  List<ShelfItem> loadMoreItems = const [];
  String? lastLoadMoreContinuation;

  @override
  Future<({List<String> moods, List<Shelf> shelves})> home() async =>
      (moods: const <String>[], shelves: shelves);

  @override
  Future<PlaylistDetail?> playlist(String id, {String? params}) async => null;

  @override
  Future<List<Shelf>> explore() async => exploreShelves;

  @override
  Future<({String? country, List<Track> tracks})> charts() async =>
      (country: country, tracks: globalTracks);

  @override
  Future<({List<ShelfItem> items, String? continuation})> loadMoreShelf(
    String continuation,
  ) async {
    lastLoadMoreContinuation = continuation;

    return (items: loadMoreItems, continuation: null);
  }

  @override
  Future<Track> enrichTrack(Track track) async => track;
  @override
  Future<RatingStatus> rating(String videoId) async => RatingStatus.unknown;
}

/// Boots a real [AppState] over a [_FeedTube] with temp dirs.
Future<({AppState state, _FeedTube tube})> _bootHome(
  WidgetTester tester,
) async {
  final tube = _FeedTube();
  addTearDown(tube.close);
  final state = await bootAppState(
    tube: tube,
    resolveStream: (id) async =>
        ResolvedStream(url: 'https://x/$id', bitrate: 1),
  );

  return (state: state, tube: tube);
}

Future<void> _pumpHome(WidgetTester tester, AppState state) {
  return tester.pumpWidget(
    ProviderScope(
      overrides: [
        appStateProvider.overrideWith(() => state),
        playerControllerProvider.overrideWithValue(state.player),
      ],
      child: MaterialApp(
        theme: buildTheme(),
        home: const Scaffold(
          body: HomeScreen(),
        ),
      ),
    ),
  );
}

void main() {
  group('firstShelfWithTitle', () {
    test('matches case-insensitively for the first needle found', () {
      final shelves = [
        _shelf('Listen again'),
        _shelf('New albums & singles'),
        _shelf('New music videos'),
      ];
      expect(
        firstShelfWithTitle(shelves, const ['new album'])?.title,
        'New albums & singles',
      );
      // "New music videos" must not be mistaken for new releases.
      expect(
        firstShelfWithTitle(shelves, const ['new album', 'new release'])?.title,
        'New albums & singles',
      );
      expect(firstShelfWithTitle(shelves, const ['trend']), isNull);
      expect(firstShelfWithTitle(const [], const ['trend']), isNull);
    });
  });

  group('isLeftoverShelf', () {
    test('consumes every pinned fixed-section title', () {
      for (final title in const [
        'Listen again',
        'Forgotten favorites',
        'Recaps',
        'New albums & singles',
        'New releases',
        'Trending',
        'Mixed for you',
      ]) {
        expect(
          isLeftoverShelf(title, showingPersonalPicks: false),
          isFalse,
          reason: title,
        );
      }
    });

    test('keeps unrelated editorial shelves', () {
      expect(
        isLeftoverShelf('Peaceful piano', showingPersonalPicks: false),
        isTrue,
      );
      expect(
        isLeftoverShelf('The sound of autumn', showingPersonalPicks: false),
        isTrue,
      );
    });

    test('keeps the feed Quick picks shelf unless the grid replaces it', () {
      expect(
        isLeftoverShelf('Quick picks', showingPersonalPicks: true),
        isFalse,
      );
      expect(
        isLeftoverShelf('Quick picks', showingPersonalPicks: false),
        isTrue,
      );
    });
  });

  group('TrackColumns', () {
    Future<void> pump(WidgetTester tester, {required int count}) {
      tester.view.physicalSize = const Size(1000, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      return tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 1000,
              child: TrackColumns(
                title: 'Trending',
                count: count,
                itemBuilder: (context, i) =>
                    SizedBox(height: 40, child: Text('item $i')),
              ),
            ),
          ),
        ),
      );
    }

    testWidgets('stacks rows in columns of five, scrolling sideways', (
      tester,
    ) async {
      await pump(tester, count: _trackColumnItems);
      expect(find.text('Trending'), findsOneWidget);
      final p0 = tester.getTopLeft(find.text('item 0'));
      final p4 = tester.getTopLeft(find.text('item 4'));
      final p5 = tester.getTopLeft(find.text('item 5'));
      final p10 = tester.getTopLeft(find.text('item 10'));
      // 1000px / 460px min column width → two columns per screen.
      // The next column starts at the same row as column 0, to its right.
      expect(p5.dx, greaterThan(p0.dx));
      expect(p5.dy, closeTo(p0.dy, _rowAlignTolerancePx));
      expect(p4.dy, greaterThan(p0.dy));
      // The 11th item opens a third column further right instead of a
      // second band below: the section never grows past one screenful.
      expect(p10.dx, greaterThan(p5.dx));
      expect(p10.dy, closeTo(p0.dy, _rowAlignTolerancePx));
    });

    testWidgets('renders nothing for an empty section', (tester) async {
      await pump(tester, count: 0);
      expect(find.text('Trending'), findsNothing);
      expect(find.text('item 0'), findsNothing);
    });
  });

  group('home shelves', () {
    Shelf songShelf(String title, int count) => Shelf(title, [
      for (var i = 0; i < count; i++)
        ShelfItem.song(
          Track(
            videoId: '$title-$i',
            title: 'Song $i',
            artists: const [ArtistRef('An Artist')],
          ),
        ),
    ]);

    testWidgets('Forgotten favorites is a horizontal cover rail', (
      tester,
    ) async {
      // Wide, tall viewport: the vertical list must mount the section
      // and the rail must lay out all three cards at once.
      tester.view.physicalSize = const Size(1600, 2000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      final env = await _bootHome(tester);
      env.tube.shelves = [songShelf('Forgotten favorites', 3)];
      await env.state.loadHome();
      await _pumpHome(tester, env.state);
      await tester.pump();

      expect(find.text('Forgotten favorites'), findsOneWidget);
      // Covers, not the multi-column row list the other song-only
      // shelves keep.
      expect(find.byType(TrackRailCard), findsNWidgets(3));
      expect(find.byType(TrackColumns), findsNothing);
      expect(find.text('Song 0'), findsOneWidget);
    });

    testWidgets('other song-only leftovers keep the row columns', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1600, 2000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      final env = await _bootHome(tester);
      env.tube.shelves = [songShelf('The sound of autumn', 3)];
      await env.state.loadHome();
      await _pumpHome(tester, env.state);
      await tester.pump();

      expect(find.text('The sound of autumn'), findsOneWidget);
      expect(find.byType(TrackColumns), findsOneWidget);
      expect(find.byType(TrackRailCard), findsNothing);
    });

    testWidgets('the feed drops the liked-music playlist card', (tester) async {
      // The feed offers the "Liked Music" auto-playlist as a
      // suggested playlist. The home lists the liked songs in its own
      // column, so the card is redundant and never shows.
      tester.view.physicalSize = const Size(1600, 2000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      final env = await _bootHome(tester);
      env.tube.shelves = [
        Shelf('Listen again', [
          ShelfItem.browse(
            title: 'Liked Music',
            subtitle: 'Playlist',
            browseId: 'VLLM',
            thumbnails: const [],
          ),
          ShelfItem.browse(
            title: 'Hyperlist',
            subtitle: 'Playlist',
            browseId: 'VLPLabc',
            thumbnails: const [],
          ),
        ]),
      ];
      await env.state.loadHome();

      final items = env.state.home.shelves.first.items;
      expect(items.length, 1);
      expect((items.first as BrowseItem).title, 'Hyperlist');

      await _pumpHome(tester, env.state);
      await tester.pump();
      expect(find.text('Liked Music'), findsNothing);
      expect(find.text('Hyperlist'), findsOneWidget);
    });

    testWidgets(
      'leftover shelves drop mixes already shown under Albums made for you',
      (tester) async {
        // A leftover shelf that carries a mix must not render that mix
        // again: it already appears under "Albums made for you".
        tester.view.physicalSize = const Size(1600, 2000);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        final env = await _bootHome(tester);
        env.tube.shelves = [
          Shelf('Recaps', [
            ShelfItem.browse(
              title: 'A Recap',
              subtitle: 'An Artist',
              browseId: 'MPRErecap',
              thumbnails: const [],
            ),
          ]),
          Shelf('The sound of autumn', [
            ShelfItem.browse(
              title: 'Mix 0',
              subtitle: 'Mix',
              browseId: 'VLRDmix0',
              thumbnails: const [],
            ),
            const ShelfItem.song(
              Track(
                videoId: 'autumn-song-0',
                title: 'Song 0',
                artists: [ArtistRef('An Artist')],
              ),
            ),
          ]),
        ];
        await env.state.loadHome();
        await _pumpHome(tester, env.state);
        await tester.pump();

        // The mix surfaces once, under "Albums made for you".
        expect(find.text('Albums made for you'), findsOneWidget);
        expect(find.text('Mix 0'), findsOneWidget);
        // The leftover shelf keeps its non-mix song only.
        expect(find.text('The sound of autumn'), findsOneWidget);
        expect(find.text('Song 0'), findsOneWidget);
        expect(find.byType(TrackColumns), findsOneWidget);
      },
    );

    testWidgets('load more appends to a shelf and swaps it in place', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1600, 2000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      final env = await _bootHome(tester);
      env.tube.shelves = [
        const Shelf(
          'The sound of autumn',
          [
            ShelfItem.song(
              Track(
                videoId: 'autumn-0',
                title: 'Song 0',
                artists: [ArtistRef('An Artist')],
              ),
            ),
          ],
          continuation: 'tok',
        ),
      ];
      env.tube.loadMoreItems = [
        const ShelfItem.song(
          Track(
            videoId: 'autumn-1',
            title: 'Song 1',
            artists: [ArtistRef('An Artist')],
          ),
        ),
      ];
      await env.state.loadHome();
      await _pumpHome(tester, env.state);
      await tester.pump();

      expect(find.text('The sound of autumn'), findsOneWidget);
      expect(find.text('Song 0'), findsOneWidget);
      expect(find.text('Load more'), findsOneWidget);

      await tester.tapAt(tester.getCenter(find.text('Load more')));
      await tester.pump();
      await tester.pump();
      await tester.pump();

      // The continuation token of that shelf was sent.
      expect(env.tube.lastLoadMoreContinuation, 'tok');
      // The new item is appended to the same shelf.
      expect(find.text('Song 1'), findsOneWidget);
      // The fake returned no continuation, so the button goes away.
      expect(find.text('Load more'), findsNothing);
    });

    testWidgets('Listen Again is a pinned row list, not a leftover', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1600, 2000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      final env = await _bootHome(tester);
      env.tube.shelves = [songShelf('Listen again', 3)];
      await env.state.loadHome();
      await _pumpHome(tester, env.state);
      await tester.pump();

      // Renamed to the pinned section's own title and rendered once, as
      // rows: the feed shelf no longer lands in the leftovers.
      expect(find.text('Listen Again'), findsOneWidget);
      expect(find.text('Listen again'), findsNothing);
      expect(find.byType(TrackColumns), findsOneWidget);
    });

    testWidgets('pinned sections render in the requested order', (
      tester,
    ) async {
      // Very tall viewport: the lazy home list must mount every section
      // for their vertical positions to be comparable.
      tester.view.physicalSize = const Size(1600, 6000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      final env = await _bootHome(tester);
      env.tube.shelves = [
        songShelf('Listen again', 3),
        songShelf('Forgotten favorites', 3),
        Shelf('Recaps', [
          ShelfItem.browse(
            title: 'A Recap',
            subtitle: 'An Artist',
            browseId: 'MPRErecap',
            thumbnails: const [],
          ),
        ]),
        songShelf('The sound of autumn', 2),
      ];
      env.tube.exploreShelves = [
        songShelf('New albums & singles', 3),
        songShelf('Trending', 3),
      ];
      env.tube.country = 'Italy';
      env.tube.globalTracks = [
        for (var i = 0; i < _scriptedGlobalTracks; i++)
          Track(
            videoId: 'global-$i',
            title: 'Global $i',
            artists: const [ArtistRef('An Artist')],
          ),
      ];
      await env.state.loadHome();
      await _pumpHome(tester, env.state);
      await tester.pump();

      const order = [
        'Listen Again',
        'Forgotten favorites',
        'New releases',
        'Albums made for you',
        'The sound of autumn',
        'Trending in Italy',
        'Trending globally',
      ];
      var previous = double.negativeInfinity;
      for (final title in order) {
        expect(find.text(title), findsOneWidget, reason: title);
        final dy = tester.getTopLeft(find.text(title)).dy;
        expect(dy, greaterThan(previous), reason: title);
        previous = dy;
      }
      // The worldwide chart renders its own tracks as rows.
      expect(find.text('Global 0'), findsOneWidget);
    });

    testWidgets('the country trending row names the country once known', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1600, 2000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      final env = await _bootHome(tester);
      env.tube.exploreShelves = [songShelf('Trending', 2)];
      // No country reported yet: the shelf keeps its own name.
      await env.state.loadHome();
      await _pumpHome(tester, env.state);
      await tester.pump();
      expect(find.text('Trending'), findsOneWidget);

      env.tube.country = 'Italy';
      await env.state.loadHome();
      await tester.pump();
      expect(find.text('Trending'), findsNothing);
      expect(find.text('Trending in Italy'), findsOneWidget);
    });
  });

  testWidgets('a mix card opens its page instead of playing', (tester) async {
    tester.view.physicalSize = const Size(1600, 2000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    final env = await _bootHome(tester);
    env.tube.shelves = [
      Shelf('Mixed for you', [
        ShelfItem.browse(
          title: 'Night drive',
          subtitle: 'Mix',
          browseId: 'VLRDmix1',
          thumbnails: const [],
        ),
      ]),
    ];
    await env.state.loadHome();
    // On the home tab, as the rail is drawn: that is what tells the
    // playlist view it was opened from here rather than from the library.
    env.state.go(Screen.home);
    await _pumpHome(tester, env.state);
    await tester.pump();

    expect(find.text('Night drive'), findsOneWidget);
    await tester.tap(find.text('Night drive'));
    await tester.pump();
    await tester.pump();

    // The card opens the mix's page — the same route the recap cards take —
    // and nothing starts until that page's own Play is pressed.
    expect(env.state.screen, Screen.detail);
    expect(env.state.detailItem?.browseId, 'VLRDmix1');
    expect(env.state.playerState.current, isNull);
    // The failed load leaves a transient notice: let its timer run out
    // before the test ends, or the framework reports it as pending.
    await tester.pump(const Duration(seconds: 5));
  });
}
