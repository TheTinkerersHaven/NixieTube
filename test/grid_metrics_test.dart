// Tests for the quick-picks grid metrics shared with the liked-list
// height cut: both sides must agree on the rendered grid height. The grid
// never repeats an item, so rows shrink below three when distinct sources
// are few.
//
// Also covers the ordering algorithm: user pins first, then pool songs
// most-recent-first with same-cover tracks held back for the fill pass,
// so the same artwork never shows twice unless sources run dry.

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/ui/screens/home_screen.dart'
    show
        orderQuickPicks,
        pickArtKey,
        quickPickMetrics,
        quickPickPageHeight,
        quickPickPageRows,
        quickPickPages,
        quickPicksHeight;
import 'package:nixietube/ui/state/quick_picks.dart' show rankPickSongs;
import 'package:nixietube/ui/theme.dart'
    show sectionHeaderGap, sectionHeadingHeight;

// Fixture numbers for the grid metrics: the window widths the layout is
// checked at, the pools tried there, and the page sizes the phone pager
// rounds up from.
const double _phoneGridWidthPx = 400;
const double _tabletGridWidthPx = 700;
const double _desktopGridWidthPx = 1200;

/// A full desktop grid: three rows of six tiles.
const int _fullGridTiles = 18;
const int _desktopColumns = 6;
const int _tabletColumns = 4;

/// A pool one tile short of a desktop row, and one exactly two tablet
/// rows long.
const int _sparsePoolTiles = 5;
const int _twoTabletRows = 8;

/// One 200px tile row, and the three a full grid renders.
const int _tileRowHeightPx = 200;
const int _fullGridHeightPx = 600;

/// The phone grid's horizontal gutters (two 4dp gaps), the row gap under
/// a page, and the two gaps a three-row page leaves.
const int _columnGuttersPx = 8;
const int _rowGapPx = 4;
const int _twoRowGapsPx = 8;

/// One phone page holds three rows of three; these pools page past one,
/// two and three full pages.
const int _phonePageTiles = 9;
const int _onePagePlusOneTile = 10;
const int _twoPagesPlusTwoTiles = 20;
const int _threePagesPlusThreeTiles = 30;
const int _fourPages = 4;

/// A page too short for its three rows: four tiles fill two.
const int _shortPageTiles = 4;

/// Ranking fixtures: ten activity tracks offered against a cap of four,
/// six tracks per tier test, and the tier of five that is the only one
/// carrying play counts.
const int _capProbeTracks = 10;
const int _requestedPoolCap = 4;
const int _rankPoolTracks = 6;
const int _countedTierSize = 5;
const int _defaultNonceTracks = 4;

/// Nonces the hash ordering is pinned against: one used twice so a
/// repeated run must match, one that may only reorder inside a tier, and
/// one for the growth test.
const int _pinnedNonce = 1373158606;
const int _reorderingNonce = 239081663;
const int _growthNonce = 7;

/// Ordering fixtures: eight songs and six browse rows, the fourteen pins
/// both make, and the slots each test asks for.
const int _songPoolSize = 8;
const int _browsePoolSize = 6;
const int _pinnedPoolSize = 14;
const int _pageSlots = 6;
const int _rankedPoolSongs = 6;
const int _coverFixtureSongs = 4;
const int _coverFixtureSlots = 4;

List<ShelfItem> _songs(int n) => [
  for (var i = 0; i < n; i++)
    ShelfItem.song(Track(videoId: 'v$i', title: 's$i')),
];

/// Songs with covers: [coverOf] maps the song index to a cover id.
/// Same id means the same artwork (different size suffixes still match).
List<ShelfItem> _coveredSongs(int n, String Function(int i) coverOf) => [
  for (var i = 0; i < n; i++)
    ShelfItem.song(
      Track(
        videoId: 'v$i',
        title: 's$i',
        thumbnails: [
          Thumbnail(
            'https://x/${coverOf(i)}.jpg=w60-h60-l90-rj',
            width: 60,
            height: 60,
          ),
        ],
      ),
    ),
];

List<ShelfItem> _browse(int n, String prefix) => [
  for (var i = 0; i < n; i++)
    ShelfItem.browse(
      title: '$prefix$i',
      subtitle: '',
      browseId: '$prefix$i',
      thumbnails: const [],
    ),
];

String _key(ShelfItem item) => item is SongItem
    ? 's:${item.track.videoId}'
    : 'b:${(item as BrowseItem).browseId}';

void main() {
  group('quickPickMetrics', () {
    test('columns clamp to 3..6', () {
      expect(quickPickMetrics(_phoneGridWidthPx, _fullGridTiles).cols, 3);
      expect(
        quickPickMetrics(_desktopGridWidthPx, _fullGridTiles).cols,
        _desktopColumns,
      );
      expect(
        quickPickMetrics(_tabletGridWidthPx, _fullGridTiles).cols,
        _tabletColumns,
      );
    });

    test('rows shrink when distinct sources are few', () {
      // Plenty of sources: three full rows.
      expect(quickPickMetrics(_desktopGridWidthPx, _fullGridTiles).rows, 3);
      expect(
        quickPickMetrics(_desktopGridWidthPx, _fullGridTiles).shown,
        _fullGridTiles,
      );
      // Few sources: fewer rows, never more than available.
      expect(quickPickMetrics(_desktopGridWidthPx, _sparsePoolTiles).rows, 1);
      expect(
        quickPickMetrics(_desktopGridWidthPx, _sparsePoolTiles).shown,
        _sparsePoolTiles,
      );
      expect(quickPickMetrics(_tabletGridWidthPx, _twoTabletRows).rows, 2);
      // No content at all: nothing renders.
      expect(quickPickMetrics(_desktopGridWidthPx, 0).rows, 0);
      expect(quickPickMetrics(_desktopGridWidthPx, 0).shown, 0);
    });

    test('height matches header plus the tile grid', () {
      final theme = ThemeData(useMaterial3: true);
      // The heading row, its gap under it, and the grid's own gap above
      // the section that follows.
      final header = sectionHeadingHeight(theme) + sectionHeaderGap * 2;
      // 1200px grid: 6 cols, 200px tiles, 3 rows.
      expect(
        quickPicksHeight(theme, _desktopGridWidthPx, _fullGridTiles),
        header + _fullGridHeightPx,
      );
      // 1 row at 1200px.
      expect(
        quickPicksHeight(theme, _desktopGridWidthPx, _sparsePoolTiles),
        header + _tileRowHeightPx,
      );
      expect(quickPicksHeight(theme, _desktopGridWidthPx, 0), header);
    });
  });

  group('quick picks paging', () {
    test('nine tiles fill a page', () {
      expect(quickPickPages(0), 0);
      expect(quickPickPages(1), 1);
      expect(quickPickPages(_phonePageTiles), 1);
      expect(quickPickPages(_onePagePlusOneTile), 2);
      expect(quickPickPages(_twoPagesPlusTwoTiles), 3);
      expect(quickPickPages(_threePagesPlusThreeTiles), _fourPages);
    });

    test('a page is three rows unless the pool runs out', () {
      expect(quickPickPageRows(0), 0);
      expect(quickPickPageRows(2), 1);
      expect(quickPickPageRows(_shortPageTiles), 2);
      expect(quickPickPageRows(_phonePageTiles), 3);
      expect(quickPickPageRows(_threePagesPlusThreeTiles), 3);
    });

    test('a page is its tile rows plus the gap above the dots', () {
      // 400px wide: (400 - 2 * 4) / 3 tiles, 4dp between the rows. The
      // space above them belongs to the heading, not the page.
      const tile = (_phoneGridWidthPx - _columnGuttersPx) / 3;
      expect(
        quickPickPageHeight(_phoneGridWidthPx, _phonePageTiles),
        sectionHeaderGap + 3 * tile + _twoRowGapsPx,
      );
      expect(
        quickPickPageHeight(_phoneGridWidthPx, _shortPageTiles),
        sectionHeaderGap + 2 * tile + _rowGapPx,
      );
      expect(
        quickPickPageHeight(_phoneGridWidthPx, 1),
        sectionHeaderGap + tile,
      );
      expect(quickPickPageHeight(_phoneGridWidthPx, 0), 0);
    });
  });

  group('pickArtKey', () {
    Track cover(String id, String size) => Track(
      videoId: 'v-$id-$size',
      title: 't',
      thumbnails: [
        Thumbnail('https://x/$id.jpg=$size-l90-rj', width: 60, height: 60),
      ],
    );

    test('same cover at different sizes shares a key', () {
      expect(
        pickArtKey(cover('a', 'w60-h60')),
        pickArtKey(cover('a', 'w540-h540')),
      );
    });

    test('different covers differ', () {
      expect(
        pickArtKey(cover('a', 'w60-h60')),
        isNot(pickArtKey(cover('b', 'w60-h60'))),
      );
    });

    test('art-less tracks key on their own id', () {
      const t1 = Track(videoId: 'v1', title: 't');
      const t2 = Track(videoId: 'v2', title: 't');
      expect(pickArtKey(t1), isNot(pickArtKey(t2)));
    });
  });

  group('rankPickSongs', () {
    Track activityTrack(String id) => Track(videoId: id, title: 'Title $id');

    test('tiers replayed recent, then recent, then old', () {
      // v0 x10 plays, v1 x1, v2 unplayed-but-recent, like o1 old.
      final out = rankPickSongs(
        activity: [
          activityTrack('v0'),
          activityTrack('v1'),
          activityTrack('v2'),
        ],
        liked: [activityTrack('o1'), activityTrack('v1')],
        history: const [],
        counts: {'v0': 10, 'v1': 1},
      );
      expect(out.map(_key), ['s:v0', 's:v1', 's:v2', 's:o1']);
    });

    test('liked songs already recent are not duplicated as old', () {
      final out = rankPickSongs(
        activity: [activityTrack('v0')],
        liked: [activityTrack('v0'), activityTrack('o1')],
        history: const [],
        counts: const {},
      );
      expect(out.map(_key), ['s:v0', 's:o1']);
    });

    test('history tracks join by count, activity metadata wins', () {
      // h1 replayed on another device (x7) tops tier 1 even though it
      // is absent from activity; h2 played once long ago lands old.
      // v1 exists in both: the activity copy (fresher title) is kept.
      final out = rankPickSongs(
        activity: [activityTrack('v0'), activityTrack('v1')],
        liked: [activityTrack('o1')],
        history: [
          const Track(videoId: 'h1', title: 'Hist One'),
          const Track(videoId: 'h2', title: 'Hist Two'),
          const Track(videoId: 'v1', title: 'Stale Title'),
        ],
        counts: {'h1': 7, 'v0': 3},
      );
      expect(out.map(_key), ['s:h1', 's:v0', 's:v1', 's:o1', 's:h2']);
      final v1 = out.whereType<SongItem>().firstWhere(
        (e) => e.track.videoId == 'v1',
      );
      expect(v1.track.title, 'Title v1');
    });

    test('pool caps at the requested size', () {
      final out = rankPickSongs(
        activity: [
          for (var i = 0; i < _capProbeTracks; i++) activityTrack('v$i'),
        ],
        liked: const [],
        history: const [],
        counts: const {},
        cap: _requestedPoolCap,
      );
      // First 4 in FNV hash order (deterministic everywhere).
      expect(out.map(_key), ['s:v9', 's:v8', 's:v1', 's:v0']);
    });

    test('each tier orders by hash nonce, boundaries hold', () {
      List<ShelfItem> run(int nonce) => rankPickSongs(
        activity: [
          for (var i = 0; i < _rankPoolTracks; i++) activityTrack('v$i'),
        ],
        liked: const [],
        history: const [],
        counts: {'v0': 5, 'v1': 5, 'v2': 5, 'v3': 5, 'v4': 5},
        nonce: nonce,
      );
      final a = run(_pinnedNonce).map(_key).toList();
      final b = run(_reorderingNonce).map(_key).toList();
      // Same tier sets on both nonces…
      expect(a.take(_countedTierSize).toSet(), {
        's:v0',
        's:v1',
        's:v2',
        's:v3',
        's:v4',
      });
      expect(b.take(_countedTierSize).toSet(), {
        's:v0',
        's:v1',
        's:v2',
        's:v3',
        's:v4',
      });
      expect(a.skip(_countedTierSize).toSet(), {'s:v5'});
      // …but ordered differently within the tier (FNV is deterministic
      // everywhere, so these exact orders are safe to pin).
      expect(a.take(_countedTierSize).toList(), [
        's:v0',
        's:v1',
        's:v2',
        's:v3',
        's:v4',
      ]);
      expect(b.take(_countedTierSize).toList(), [
        's:v4',
        's:v3',
        's:v2',
        's:v1',
        's:v0',
      ]);
      // Same nonce is stable across calls.
      expect(run(_pinnedNonce).map(_key).toList(), a);
    });

    test('pool growth keeps existing relative order', () {
      List<String> keys(List<Track> activity) => rankPickSongs(
        activity: activity,
        liked: const [],
        history: const [],
        counts: const {},
        nonce: _growthNonce,
      ).map(_key).toList();
      final base = keys([
        for (var i = 0; i < _rankPoolTracks; i++) activityTrack('v$i'),
      ]);
      final grown = keys([
        for (var i = 0; i < _rankPoolTracks; i++) activityTrack('v$i'),
        activityTrack('vNew'),
      ]);
      // Newcomers slot in by hash rank; existing tiles never move
      // relative to each other (this is what stops background
      // refreshes from scrambling the grid).
      expect(grown.where(base.contains).toList(), base);
    });

    test('default nonce is deterministic', () {
      List<String> keys() => rankPickSongs(
        activity: [
          for (var i = 0; i < _defaultNonceTracks; i++) activityTrack('v$i'),
        ],
        liked: const [],
        history: const [],
        counts: {'v3': 9},
      ).map(_key).toList();
      final a = keys();
      final b = keys();
      expect(a, b);
      // v3 replayed still leads its tier.
      expect(a.first, 's:v3');
    });
  });

  group('orderQuickPicks', () {
    test('pins come first in pin order', () {
      final out = orderQuickPicks(
        pins: [_songs(_songPoolSize)[5], _browse(_browsePoolSize, 'b')[2]],
        songs: _songs(_songPoolSize),
        slots: _pageSlots,
      );
      expect(out.length, _pageSlots);
      expect(_key(out[0]), 's:v5');
      expect(_key(out[1]), 'b:b2');
    });

    test('pinned ids are excluded from the pool (no repeats)', () {
      final out = orderQuickPicks(
        pins: [..._songs(_songPoolSize), ..._browse(_browsePoolSize, 'b')],
        songs: _songs(_songPoolSize),
        slots: _fullGridTiles,
      );
      final keys = out.map(_key).toList();
      expect(keys.toSet().length, keys.length);
      // All 14 pins; the pool is fully excluded, nothing left to add.
      expect(out.length, _pinnedPoolSize);
    });

    test('pins beyond slots are cut', () {
      final out = orderQuickPicks(
        pins: _songs(_songPoolSize),
        songs: _songs(_songPoolSize),
        slots: 3,
      );
      expect(out.map(_key), ['s:v0', 's:v1', 's:v2']);
    });

    test('same-cover songs wait for the fill pass', () {
      // s0..s2 share cover A, s3 has cover B. Four slots: the diverse
      // pass takes s0 (A) and s3 (B); s1/s2 backfill the rest.
      final songs = _coveredSongs(_coverFixtureSongs, (i) => i < 3 ? 'A' : 'B');
      final out = orderQuickPicks(
        pins: const [],
        songs: songs,
        slots: _coverFixtureSlots,
      );
      expect(out.map(_key), ['s:v0', 's:v3', 's:v1', 's:v2']);
    });

    test('tight slots still fill when sources run dry', () {
      // Three tracks, one cover, two slots: the diverse pass takes
      // one, the fill pass takes the next — a duplicate cover beats
      // an empty cell.
      final songs = _coveredSongs(3, (_) => 'A');
      final out = orderQuickPicks(pins: const [], songs: songs, slots: 2);
      expect(out.map(_key), ['s:v0', 's:v1']);
    });

    test('pool covers matching a pin wait too', () {
      final pin = _coveredSongs(1, (_) => 'A');
      final songs = _coveredSongs(3, (_) => 'A');
      final out = orderQuickPicks(pins: pin, songs: songs, slots: 3);
      // Pool s:v0 is the pin itself (excluded by id); s:v1/s:v2 share
      // its cover, so the fill pass places them after.
      expect(out.map(_key), ['s:v0', 's:v1', 's:v2']);
    });

    test('pool order is kept as ranked', () {
      final out = orderQuickPicks(
        pins: const [],
        songs: _songs(_rankedPoolSongs),
        slots: _pageSlots,
      );
      expect(out.map(_key), ['s:v0', 's:v1', 's:v2', 's:v3', 's:v4', 's:v5']);
    });

    test('empty pool renders pins only', () {
      final out = orderQuickPicks(
        pins: [..._browse(2, 'b')],
        songs: const [],
        slots: _pageSlots,
      );
      expect(out.map(_key), ['b:b0', 'b:b1']);
    });
  });
}
