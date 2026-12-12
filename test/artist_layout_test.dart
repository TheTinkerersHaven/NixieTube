// Artist page reading order: on a phone the bio ("About") sits between
// the top songs and the rails, while a wide window keeps it beside the
// top songs.

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/innertube/inner_tube.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/screens/detail_screen.dart';
import 'package:nixietube/ui/theme.dart';
import 'package:provider/provider.dart';

import 'fakes.dart';

/// Boots an `AppState` whose detail is already a loaded `artist`.
Future<void> _pumpArtist(WidgetTester tester, {required Size size}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  final state = await bootAppState(tube: InnerTube());
  state.detail = DetailUiState(loading: false, artist: _artist);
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
}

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
  topSongs: [Track(videoId: 'v1', title: 'Song', durationSec: 120)],
  albums: [_railItem],
  singlesAndEps: [_railItem],
  relatedPlaylists: [_railItem],
  similarArtists: [_railItem],
);

double _topOf(WidgetTester tester, String label) =>
    tester.getTopLeft(find.text(label)).dy;

void main() {
  testWidgets('phone: the About card renders between songs and rails', (
    tester,
  ) async {
    await _pumpArtist(tester, size: const Size(400, 4000));

    final aboutY = _topOf(tester, 'About');
    expect(aboutY, greaterThan(_topOf(tester, 'Top songs')));
    expect(aboutY, lessThan(_topOf(tester, 'Albums')));
  });

  testWidgets('wide: the About card renders before the rails', (tester) async {
    await _pumpArtist(tester, size: const Size(1200, 4000));

    final aboutY = _topOf(tester, 'About');
    expect(aboutY, lessThan(_topOf(tester, 'Albums')));
  });

  testWidgets('hero fade and app bar match scaffoldBackgroundColor', (
    tester,
  ) async {
    await _pumpArtist(tester, size: const Size(1200, 768));

    final theme = buildTheme();
    expect(theme.scaffoldBackgroundColor, isNot(theme.colorScheme.surface));

    final appBar = tester.widget<SliverAppBar>(find.byType(SliverAppBar));
    expect(appBar.backgroundColor, theme.scaffoldBackgroundColor);
    expect(appBar.expandedHeight, isNotNull);
    expect((appBar.expandedHeight ?? 0) % 1, 0);

    final gradients = tester
        .widgetList<DecoratedBox>(find.byType(DecoratedBox))
        .map((box) => box.decoration)
        .whereType<BoxDecoration>()
        .map((dec) => dec.gradient)
        .whereType<LinearGradient>()
        .toList();
    expect(gradients, isNotEmpty);
    expect(gradients.first.colors.last, theme.scaffoldBackgroundColor);
  });
}
