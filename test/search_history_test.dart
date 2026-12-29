// Tests for search history: recording order/dedup through searchFor,
// single-entry removal, and clearing. Each test boots against a temp
// config dir (shared across its boots, so persistence can be re-read),
// never the real one.

import 'dart:io';

import 'package:flutter/widgets.dart' show Column, SizedBox;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nixietube/core/innertube/inner_tube.dart';
import 'package:nixietube/core/innertube/stream_resolver.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/state/app_state_provider.dart'
    show appStateProvider, configStateProvider;
import 'package:nixietube/ui/state/search_providers.dart'
    show searchStateProvider;

import 'fakes.dart';

class _EmptyTube extends InnerTube {
  @override
  Future<SearchResults> search(String query, {String? filter}) async =>
      const SearchResults(sections: {});
}

/// One sandbox config dir per test, deleted afterwards.
Directory _sandbox() {
  final dir = Directory.systemTemp.createTempSync('nt-searchhist-test');
  addTearDown(() => dir.deleteSync(recursive: true));

  return dir;
}

Future<AppState> _boot(Directory dir) async {
  final tube = _EmptyTube();
  addTearDown(tube.close);
  final state = await bootAppState(
    tube: tube,
    configPath: '${dir.path}/config.properties',
    resolveStream: (id) async =>
        ResolvedStream(url: 'https://x/$id', bitrate: 1),
  );
  // The app loads the history with the session at startup; without that
  // the list stays empty until something asks for it.
  await state.loadAuth();

  return state;
}

void main() {
  test('searchFor records trimmed queries newest-first', () async {
    final state = await _boot(_sandbox());
    await state.searchFor('  Kid Again  ');
    await state.searchFor('ivycomb');
    expect(state.searchHistory, ['ivycomb', 'Kid Again']);
    // Re-searching bumps to the front without duplicating.
    await state.searchFor('kid again');
    expect(state.searchHistory, ['kid again', 'ivycomb']);
  });

  testWidgets(
    'search updates rebuild the search domain, not unrelated slices',
    (tester) async {
      final state = await _boot(_sandbox());
      final container = ProviderContainer(
        overrides: [appStateProvider.overrideWith(() => state)],
      );
      addTearDown(container.dispose);
      var searchBuilds = 0;
      var configBuilds = 0;
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: Column(
            children: [
              Consumer(
                builder: (context, ref, _) {
                  ref.watch(searchStateProvider);
                  searchBuilds++;

                  return const SizedBox.shrink();
                },
              ),
              Consumer(
                builder: (context, ref, _) {
                  ref.watch(configStateProvider.select((c) => c.highContrast));
                  configBuilds++;

                  return const SizedBox.shrink();
                },
              ),
            ],
          ),
        ),
      );
      expect(searchBuilds, 1);
      expect(configBuilds, 1);

      await state.searchFor('kid again');
      await tester.pump();
      expect(searchBuilds, greaterThan(1));
      expect(configBuilds, 1, reason: 'search is its own domain');
    },
  );

  test('removeSearchHistory drops one entry and persists', () async {
    final dir = _sandbox();
    final state = await _boot(dir);
    await state.searchFor('aaa');
    await state.searchFor('bbb');
    await state.searchFor('ccc');
    state.removeSearchHistory('bbb');
    expect(state.searchHistory, ['ccc', 'aaa']);
    // Unknown entries are a no-op (and notify nothing observable).
    state.removeSearchHistory('zzz');
    expect(state.searchHistory, ['ccc', 'aaa']);

    await pumpEventQueue();
    // A fresh state reads back the persisted remainder on startup.
    final reread = await _boot(dir);
    expect(reread.searchHistory, ['ccc', 'aaa']);
  });

  test('clearSearchHistory empties memory and disk', () async {
    final dir = _sandbox();
    final state = await _boot(dir);
    await state.searchFor('aaa');
    expect(state.searchHistory, isNotEmpty);
    state.clearSearchHistory();
    expect(state.searchHistory, isEmpty);

    await pumpEventQueue();
    final reread = await _boot(dir);
    expect(reread.searchHistory, isEmpty);
  });
}
