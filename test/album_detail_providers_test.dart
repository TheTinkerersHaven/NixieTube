// Album detail pages own their load state in Riverpod while the catalogue
// response stays in a repository. These tests pin the split: one fetch per
// album, a repository copy across page visits, and rating updates that never
// reload the album.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/navigation.dart';
import 'package:nixietube/ui/screens/album_detail_screen.dart';
import 'package:nixietube/ui/state/album_detail_providers.dart';
import 'package:nixietube/ui/state/app_state_provider.dart';
import 'package:nixietube/ui/state/player_providers.dart'
    show playerControllerProvider;
import 'package:nixietube/ui/theme.dart';

import 'fakes.dart';

const _albumId = 'MPREalbum';

const _album = AlbumDetail(
  title: 'Test Album',
  subtitle: 'Test Artist',
  description: 'A test album.',
  thumbnails: [],
  tracks: [
    Track(videoId: 'a', title: 'First Song', durationSec: 100),
    Track(videoId: 'b', title: 'Second Song', durationSec: 200),
  ],
  artist: ArtistRef('Test Artist', browseId: 'UCartist'),
);

const _item = BrowseItem(
  title: 'Test Album',
  subtitle: 'Test Artist',
  browseId: _albumId,
  thumbnails: [],
);

Future<({AppState state, FakeTube tube})> _boot(WidgetTester tester) async {
  final tube = FakeTube();
  addTearDown(tube.close);
  final state = await bootAppState(tube: tube);

  return (state: state, tube: tube);
}

Widget _host(
  AppState state,
  AlbumDetailRepository repository, {
  Widget? child,
}) {
  return ProviderScope(
    overrides: [
      appStateProvider.overrideWith(() => state),
      playerControllerProvider.overrideWithValue(state.player),
      albumDetailRepositoryProvider.overrideWithValue(repository),
      ratingsServiceProvider.overrideWithValue(state.rating),
    ],
    child: MaterialApp(
      theme: buildTheme(),
      home: Scaffold(
        body: child ?? const AlbumDetailScreen(item: _item),
      ),
    ),
  );
}

AlbumDetailRepository _repository(
  FakeTube tube,
  List<int> calls, {
  Future<AlbumDetail?> Function(String id)? loader,
}) {
  return AlbumDetailRepository(
    tube: tube,
    loader:
        loader ??
        (id) async {
          calls[0]++;

          return _album;
        },
  );
}

void main() {
  testWidgets('album page loads once and renders its tracks', (tester) async {
    final env = await _boot(tester);
    final state = env.state;
    final calls = <int>[0];
    final repository = _repository(env.tube, calls);

    await tester.pumpWidget(
      _host(state, repository),
    );
    await tester.pumpAndSettle();

    expect(find.text('First Song'), findsOneWidget);
    expect(find.text('Second Song'), findsOneWidget);
    expect(calls.single, 1);
  });

  testWidgets('navigation opens the album page from the repository', (
    tester,
  ) async {
    final env = await _boot(tester);
    final state = env.state;
    final calls = <int>[0];
    final repository = _repository(env.tube, calls);

    state.go(Screen.detail, detail: _item);
    await tester.pumpWidget(
      _host(
        state,
        repository,
        child: const NavScreenView(
          entry: NavEntry(id: 1, screen: Screen.detail, detail: _item),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(calls.single, 1);
    expect(find.text('First Song'), findsOneWidget);
  });

  testWidgets('rating changes the page without reloading the album', (
    tester,
  ) async {
    final env = await _boot(tester);
    final state = env.state;
    state.testAccount = 'test-user';
    final calls = <int>[0];
    final repository = _repository(env.tube, calls);
    await tester.pumpWidget(_host(state, repository));
    await tester.pumpAndSettle();
    expect(find.text('First Song'), findsOneWidget);

    await tester.tap(find.byTooltip('Like').first);
    await tester.pumpAndSettle();

    expect(calls.single, 1);
    expect(find.byTooltip('Remove like'), findsOneWidget);
  });

  testWidgets('reopening a page reuses the repository copy', (tester) async {
    final env = await _boot(tester);
    final state = env.state;
    final calls = <int>[0];
    final repository = _repository(env.tube, calls);

    await tester.pumpWidget(_host(state, repository));
    await tester.pumpAndSettle();
    expect(calls.single, 1);

    // Remove the page so the autoDispose provider dies, then show it again.
    await tester.pumpWidget(
      _host(state, repository, child: const SizedBox.shrink()),
    );
    await tester.pump();
    await tester.pumpWidget(_host(state, repository));
    await tester.pumpAndSettle();

    expect(calls.single, 1);
    expect(find.text('First Song'), findsOneWidget);
  });

  test(
    'repository coalesces concurrent loads and keeps a bounded cache',
    () async {
      final tube = FakeTube();
      addTearDown(tube.close);
      final calls = <int>[0];
      final gate = Completer<AlbumDetail?>();
      final repository = AlbumDetailRepository(
        tube: tube,
        loader: (id) {
          calls[0]++;

          return gate.future;
        },
      );

      final first = repository.load(_albumId);
      final second = repository.load(_albumId);
      expect(calls.single, 1);

      gate.complete(_album);
      expect(await first, _album);
      expect(await second, _album);
      expect(repository.cached(_albumId), _album);

      // The cache is capped; the oldest entry can be evicted without losing
      // the response for the page still open.
      for (var i = 0; i < AlbumDetailRepository.cap; i++) {
        await repository.load('MPRE$i');
      }
      expect(repository.cached(_albumId), isNull);
    },
  );
}
