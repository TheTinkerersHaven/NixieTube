// Tests for the mobile artist page: the collapsing banner hero stays
// (a bit shorter than on wide windows) with pill actions, compact
// top-song rows, the bio after the songs and the rails last.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:m3e_core/m3e_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/artwork/artwork_store.dart';
import 'package:nixietube/core/innertube/inner_tube.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/core/player/player_controller.dart';
import 'package:nixietube/sys/sys_config.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/screens/detail_screen.dart';
import 'package:nixietube/ui/theme.dart';
import 'package:nixietube/ui/widgets/about_card.dart';
import 'package:nixietube/ui/widgets/artist_panel_mobile.dart';
import 'package:nixietube/ui/widgets/artwork_image.dart';
import 'package:nixietube/ui/widgets/detail_header.dart';
import 'package:nixietube/ui/widgets/rails.dart';
import 'package:nixietube/ui/widgets/track_row.dart';
import 'package:provider/provider.dart';

import 'fakes.dart';

class _ArtistTube extends InnerTube {
  @override
  Future<ArtistDetail?> artist(String browseId) async => _artist;
}

/// Half the 400px phone window: the banner centre the hero name and the
/// subscriber count are centred under.
const _phoneCenterX = 200;

/// Sub-pixel tolerance for every `closeTo` on a laid-out rect.
const _tolerance = 0.5;

/// The Top songs title hugs its text instead of stretching to hold the
/// action buttons beside it.
const _titleMaxWidth = 140;

/// Buttons the action group shows: three actions with two stacked buttons
/// each when signed in, the two that survive sign-out otherwise.
const _signedInGroupButtons = 6;
const _signedOutGroupButtons = 4;

/// Width of the wide test window, which the group's right keyline is
/// measured against.
const _wideWindowWidth = 1200;

const _railItem = BrowseItem(
  title: 'Rail item',
  subtitle: 'Artist',
  browseId: 'rail-1',
  thumbnails: [],
);

const _artist = ArtistDetail(
  name: 'Test Artist',
  description: 'A short biography.',
  thumbnails: [],
  topSongs: [
    Track(videoId: 'v1', title: 'Song', durationSec: 120, views: '1.2M views'),
  ],
  albums: [_railItem],
  singlesAndEps: [_railItem],
  relatedPlaylists: [_railItem],
  similarArtists: [_railItem],
  subscribers: '1.24M subscribers',
  songsPlaylistId: 'VLtopSongs',
);

Future<AppState> _bootArtist(
  WidgetTester tester, {
  required Size size,
  bool signedIn = true,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  final dir = Directory.systemTemp.createTempSync('nt-artist-mobile');
  addTearDown(() => dir.deleteSync(recursive: true));
  final tube = _ArtistTube();
  addTearDown(tube.close);
  final player = PlayerController(
    engine: FakeEngine(),
    tube: tube,
    configDirPath: dir.path,
  );
  addTearDown(player.dispose);
  final state = AppState(
    tube: tube,
    player: player,
    art: ArtworkStore(cacheDirPath: '${dir.path}/art'),
    config: SysConfig(configPath: '${dir.path}/config.properties'),
    openUrl: (_) async {},
  );
  addTearDown(state.dispose);
  if (signedIn) state.testAccount = 'Tester';
  state.go(
    Screen.detail,
    detail: const BrowseItem(
      title: 'Test Artist',
      subtitle: 'Artist',
      browseId: 'UCtest',
      thumbnails: [],
    ),
  );
  await tester.pumpWidget(
    MaterialApp(
      theme: buildTheme(),
      home: Scaffold(
        body: ChangeNotifierProvider.value(
          value: state,
          child: const DetailScreen(),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));

  return state;
}

double _heroHeight(WidgetTester tester) =>
    tester.widget<SliverAppBar>(find.byType(SliverAppBar)).expandedHeight ??
    fail('the hero has no expanded height');

void main() {
  testWidgets('phone: shorter hero, compact panel with pill actions', (
    tester,
  ) async {
    await _bootArtist(tester, size: const Size(400, 800));

    // The collapsing banner hero stays on phones (no shared 56dp top
    // bar), rendered by the compact panel below it.
    expect(find.byType(SliverAppBar), findsOneWidget);
    expect(find.byType(DetailHeader), findsNothing);
    expect(find.byType(ArtistPanelMobile), findsOneWidget);

    // The hero carries the name and the raw subscriber count.
    expect(find.text('1.24M subscribers'), findsOneWidget);

    // Subscribe, Shuffle and Radio live in a single connected M3E button
    // group below the hero (no duplicate Subscribe pill in the hero), and
    // Play all sits in the Top songs header.
    expect(
      find.descendant(
        of: find.byType(SliverAppBar),
        matching: find.text('Subscribe'),
      ),
      findsNothing,
    );
    expect(find.byType(M3EToggleButtonGroup), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(ArtistPanelMobile),
        matching: find.byIcon(Icons.play_arrow_rounded),
      ),
      findsWidgets,
    );
    expect(
      find.descendant(
        of: find.byType(ArtistPanelMobile),
        matching: find.byIcon(Icons.shuffle_rounded),
      ),
      findsWidgets,
    );
    expect(
      find.descendant(
        of: find.byType(ArtistPanelMobile),
        matching: find.byIcon(Icons.radio_rounded),
      ),
      findsWidgets,
    );
    expect(find.text('Play all'), findsWidgets);
    expect(find.text('Subscribe'), findsWidgets);

    // Top-song rows keep their cover thumbnail and the fixed index.
    expect(
      find.descendant(of: find.byType(TrackRow), matching: find.text('1')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(TrackRow),
        matching: find.byType(ArtworkImage),
      ),
      findsOneWidget,
    );
  });

  testWidgets('phone: the hero name is centred under the banner', (
    tester,
  ) async {
    await _bootArtist(tester, size: const Size(400, 800));

    Finder heroText(String text) => find.descendant(
      of: find.byType(SliverAppBar),
      matching: find.text(text),
    );
    // No subscribe pill on phones, so the name leads the hero: it sits in
    // the middle of the banner with the subscriber count under it.
    expect(
      tester.widget<Text>(heroText('Test Artist')).textAlign,
      TextAlign.center,
    );
    expect(
      tester.getRect(heroText('Test Artist')).center.dx,
      closeTo(_phoneCenterX, _tolerance),
    );
    expect(
      tester.widget<Text>(heroText('1.24M subscribers')).textAlign,
      TextAlign.center,
    );
    expect(
      tester.getRect(heroText('1.24M subscribers')).center.dx,
      closeTo(_phoneCenterX, _tolerance),
    );
  });

  testWidgets(
    'phone: the Top songs header keeps its title left and the '
    'actions right',
    (tester) async {
      await _bootArtist(tester, size: const Size(400, 800));

      final title = tester.getRect(find.text('Top songs'));
      // The buttons' own boxes (their icon variants subclass M3EButton).
      Rect button(String label) => tester.getRect(
        find
            .ancestor(
              of: find.text(label),
              matching: find.byWidgetPredicate((w) => w is M3EButton),
            )
            .first,
      );
      final seeAll = button('See all');
      final playAll = button('Play all');
      final row = tester.getRect(
        find
            .ancestor(of: find.text('Top songs'), matching: find.byType(Row))
            .first,
      );

      // The title keeps the left keyline...
      expect(title.left, closeTo(row.left, _tolerance));
      // ...and both actions line up on the right edge, Play all last.
      expect(playAll.right, closeTo(row.right, _tolerance));
      expect(seeAll.right, lessThan(playAll.left));
      // The title is not stretched to hold the buttons: it hugs its text.
      expect(title.width, lessThan(_titleMaxWidth));
      expect(
        find.ancestor(
          of: find.text('Top songs'),
          matching: find.byType(Expanded),
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets('phone: a top-song row spends its trailing slot on plays', (
    tester,
  ) async {
    await _bootArtist(tester, size: const Size(400, 800));

    // The play count is what the row shows; the thumbs gave up the space.
    expect(
      find.descendant(
        of: find.byType(TrackRow),
        matching: find.text('1.2M views'),
      ),
      findsOneWidget,
    );
    expect(find.byIcon(Icons.thumb_up_outlined), findsNothing);
    expect(find.byIcon(Icons.thumb_down_outlined), findsNothing);

    // Rating stays reachable: the long press opens the row's own menu.
    await tester.longPress(find.byType(TrackRow));
    await tester.pumpAndSettle();
    expect(find.text('Like'), findsOneWidget);
    expect(find.text('Dislike'), findsOneWidget);
  });

  testWidgets('phone: the hero is shorter than on a wide window', (
    tester,
  ) async {
    await _bootArtist(tester, size: const Size(400, 800));
    final phoneHero = _heroHeight(tester);

    await _bootArtist(tester, size: const Size(1200, 800));
    final wideHero = _heroHeight(tester);

    expect(phoneHero, lessThan(wideHero));
  });

  testWidgets('phone: without an account the Subscribe pill is hidden', (
    tester,
  ) async {
    await _bootArtist(tester, size: const Size(400, 800), signedIn: false);

    expect(find.text('Subscribe'), findsNothing);
    expect(find.byIcon(Icons.shuffle_rounded), findsWidgets);
    expect(find.byIcon(Icons.radio_rounded), findsWidgets);
    expect(find.byType(M3EToggleButtonGroup), findsOneWidget);
  });

  testWidgets('wide: the hero name keeps the left keyline', (tester) async {
    await _bootArtist(tester, size: const Size(1200, 800));

    final name = find.descendant(
      of: find.byType(SliverAppBar),
      matching: find.text('Test Artist'),
    );
    expect(tester.widget<Text>(name).textAlign, isNull);
    expect(tester.getRect(name).left, closeTo(gutter, _tolerance));
  });

  testWidgets('wide: the hero closes the name row with the action group', (
    tester,
  ) async {
    await _bootArtist(tester, size: const Size(1200, 800));

    expect(find.byType(SliverAppBar), findsOneWidget);
    expect(find.byType(ArtistPanelMobile), findsNothing);

    // One group, in the hero name row: Subscribe leads, Shuffle and Radio
    // follow. The pill row under the hero is gone, so nothing is offered
    // twice.
    final group = find.descendant(
      of: find.byType(SliverAppBar),
      matching: find.byType(M3EToggleButtonGroup),
    );
    expect(group, findsOneWidget);
    // Each segment renders two stacked buttons (the press squish), so three
    // actions show six.
    expect(
      find.descendant(of: group, matching: find.byType(M3EToggleButton)),
      findsNWidgets(_signedInGroupButtons),
    );

    // Play all moved into the Top songs header, as it sits on phones.
    expect(
      find.descendant(
        of: find.byType(SectionHeader),
        matching: find.text('Play all'),
      ),
      findsWidgets,
    );

    // The group closes the name row, on its right edge and on the page's
    // right gutter keyline.
    final name = tester.getRect(
      find.descendant(
        of: find.byType(SliverAppBar),
        matching: find.text('Test Artist'),
      ),
    );
    final groupRect = tester.getRect(group);
    expect(groupRect.right, closeTo(_wideWindowWidth - gutter, _tolerance));
    expect(groupRect.left, greaterThan(name.right));

    // ...and it is exactly as wide as the About column below it, so the two
    // share both edges.
    final about = tester.getRect(find.byType(AboutCard));
    expect(groupRect.width, closeTo(about.width, _tolerance));
    expect(groupRect.left, closeTo(about.left, _tolerance));
    expect(groupRect.right, closeTo(about.right, _tolerance));
  });

  testWidgets(
    'mid-width: the group drops below the name instead of '
    'squeezing it',
    (tester) async {
      await _bootArtist(tester, size: const Size(700, 800));

      final name = tester.getRect(
        find.descendant(
          of: find.byType(SliverAppBar),
          matching: find.text('Test Artist'),
        ),
      );
      final groupRect = tester.getRect(find.byType(M3EToggleButtonGroup));
      // Full width for the name, the actions underneath it.
      expect(groupRect.top, greaterThanOrEqualTo(name.bottom));
      expect(groupRect.left, closeTo(gutter, _tolerance));
    },
  );

  testWidgets('wide: the group drops Subscribe when signed out', (
    tester,
  ) async {
    await _bootArtist(tester, size: const Size(1200, 800), signedIn: false);

    final group = find.descendant(
      of: find.byType(SliverAppBar),
      matching: find.byType(M3EToggleButtonGroup),
    );
    expect(group, findsOneWidget);
    expect(find.text('Subscribe'), findsNothing);
    expect(
      find.descendant(of: group, matching: find.byType(M3EToggleButton)),
      findsNWidgets(_signedOutGroupButtons),
    );
  });
}
