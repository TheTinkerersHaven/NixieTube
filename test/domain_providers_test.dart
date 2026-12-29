// The domain snapshot providers replace the old whole-state tuple: each
// listens to AppState and publishes only its own slice, so a change in one
// domain (or a bare notification) does not rebuild widgets that read
// another.

import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/state/app_state_provider.dart';
import 'package:nixietube/ui/state/search_providers.dart';

import 'fakes.dart';

class _SilentPlayTube extends FakeTube {
  @override
  Future<String?> squareCoverOf(String videoId, {String? albumId}) async =>
      null;

  @override
  Future<int?> videoLikeCount(String videoId) async => null;
}

class _SuggestingTube extends _SilentPlayTube {
  @override
  Future<List<String>> searchSuggestions(String query) async => ['$query bar'];
}

Future<(AppState, ProviderContainer)> _harness({FakeTube? tube}) async {
  final state = await bootAppState(
    tube: tube ?? _SilentPlayTube(),
    lrclibLyrics: (_) async => (lines: const <LyricLine>[], album: null),
    ytmLyrics: (_) async => const <LyricLine>[],
  );
  final container = ProviderContainer(
    overrides: [appStateProvider.overrideWith(() => state)],
  );

  return (state, container);
}

void main() {
  testWidgets('an unrelated app-state notification wakes no domain', (
    tester,
  ) async {
    final (state, container) = await _harness();
    var configBuilds = 0;
    var accountBuilds = 0;
    var libraryBuilds = 0;
    var shellBuilds = 0;

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: Column(
          children: [
            Consumer(
              builder: (context, ref, child) {
                ref.watch(configStateProvider.select((c) => c.highContrast));
                configBuilds++;

                return const SizedBox.shrink();
              },
            ),
            Consumer(
              builder: (context, ref, child) {
                ref.watch(accountStateProvider.select((a) => a.account));
                accountBuilds++;

                return const SizedBox.shrink();
              },
            ),
            Consumer(
              builder: (context, ref, child) {
                ref.watch(
                  libraryStateProvider.select((l) => l.playlists.length),
                );
                libraryBuilds++;

                return const SizedBox.shrink();
              },
            ),
            Consumer(
              builder: (context, ref, child) {
                ref.watch(appShellStateProvider.select((s) => s.offline));
                shellBuilds++;

                return const SizedBox.shrink();
              },
            ),
          ],
        ),
      ),
    );
    expect(
      [configBuilds, accountBuilds, libraryBuilds, shellBuilds],
      [
        1,
        1,
        1,
        1,
      ],
    );

    // A notification that changes none of the watched fields rebuilds
    // nothing, even though the slice notifier itself heard it.
    state.refreshSnapshot();
    await tester.pump();
    expect(
      [configBuilds, accountBuilds, libraryBuilds, shellBuilds],
      [
        1,
        1,
        1,
        1,
      ],
    );

    // A config change rebuilds the config reader only.
    state.config.highContrast = true;
    state.refreshConfig();
    await tester.pump();
    expect(
      [configBuilds, accountBuilds, libraryBuilds, shellBuilds],
      [
        2,
        1,
        1,
        1,
      ],
    );

    // An account change rebuilds the account reader only.
    state.testAccount = 'listener';
    state.refreshSnapshot();
    await tester.pump();
    expect(
      [configBuilds, accountBuilds, libraryBuilds, shellBuilds],
      [
        2,
        2,
        1,
        1,
      ],
    );

    container.dispose();
  });

  testWidgets('artwork ticks follow the state ValueNotifiers alone', (
    tester,
  ) async {
    final (state, container) = await _harness();
    var cacheBuilds = 0;
    var squareBuilds = 0;

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: Column(
          children: [
            Consumer(
              builder: (context, ref, child) {
                ref.watch(artworkTicksProvider.select((t) => t.cache));
                cacheBuilds++;

                return const SizedBox.shrink();
              },
            ),
            Consumer(
              builder: (context, ref, child) {
                ref.watch(artworkTicksProvider.select((t) => t.squareCover));
                squareBuilds++;

                return const SizedBox.shrink();
              },
            ),
          ],
        ),
      ),
    );
    expect([cacheBuilds, squareBuilds], [1, 1]);

    state.bumpSquareCoverTick();
    await tester.pump();
    expect([cacheBuilds, squareBuilds], [1, 2]);

    state.bumpArtworkCacheTick();
    await tester.pump();
    expect([cacheBuilds, squareBuilds], [2, 2]);

    // A general app-state notification does not bump either tick.
    state.refreshSnapshot();
    await tester.pump();
    expect([cacheBuilds, squareBuilds], [2, 2]);

    container.dispose();
  });

  testWidgets(
    'searchStateProvider ignores unrelated ticks and notifies on changes',
    (
      tester,
    ) async {
      final (state, container) = await _harness(tube: _SuggestingTube());
      var searchBuilds = 0;

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: Consumer(
            builder: (context, ref, child) {
              ref.watch(searchStateProvider);
              searchBuilds++;

              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(searchBuilds, 1);

      state.bumpPaletteTick();
      await tester.pump();
      expect(searchBuilds, 1);

      state.bumpArtworkCacheTick();
      await tester.pump();
      expect(searchBuilds, 1);

      state.refreshSnapshot();
      await tester.pump();
      expect(searchBuilds, 1);

      await state.fetchSearchSuggestions('foo');
      await tester.pump();
      expect(searchBuilds, 2);
      expect(
        container.read(searchStateProvider).searchSuggestions,
        ['foo bar'],
      );

      state.clearSearchSuggestions();
      await tester.pump();
      expect(searchBuilds, 3);
      expect(container.read(searchStateProvider).searchSuggestions, isEmpty);

      container.dispose();
    },
  );

  testWidgets('playCounts selector notifies when a track is played', (
    tester,
  ) async {
    final (state, container) = await _harness();
    var builds = 0;
    Map<String, int> seen = const {};

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: Consumer(
          builder: (context, ref, child) {
            seen = ref.watch(homeStateProvider.select((s) => s.playCounts));
            builds++;

            return const SizedBox.shrink();
          },
        ),
      ),
    );
    expect(builds, 1);
    expect(seen, isEmpty);

    state.player.playTracks(const [Track(videoId: 'v1', title: 'Song')]);
    await tester.pump();
    expect(builds, 2);
    expect(seen, {'v1': 1});

    container.dispose();
  });
}
