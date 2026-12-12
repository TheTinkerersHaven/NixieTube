// Tests for search history: recording order/dedup through searchFor,
// single-entry removal, and clearing. Run with XDG_CONFIG_HOME pointed
// at a temp dir — history persists under the global config dir.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nixietube/core/innertube/inner_tube.dart';
import 'package:nixietube/core/innertube/stream_resolver.dart';
import 'package:nixietube/ui/app_state.dart';

import 'fakes.dart';

class _EmptyTube extends InnerTube {
  @override
  Future<SearchResults> search(String query, {String? filter}) async =>
      const SearchResults(sections: {});
}

Future<AppState> _boot() async {
  final dir = Directory.systemTemp.createTempSync('nt-searchhist-test');
  addTearDown(() => dir.deleteSync(recursive: true));
  final tube = _EmptyTube();
  addTearDown(tube.close);
  final state = await bootAppState(
    tube: tube,
    resolveStream: (id) async =>
        ResolvedStream(url: 'https://x/$id', bitrate: 1),
  );
  addTearDown(() async => await state.deletePersistedSearchHistory());
  // The app loads the history with the session at startup; without that
  // the list stays empty until something asks for it.
  await state.loadAuth();

  return state;
}

/// History persists under the global config dir, so these tests only
/// run against an isolated XDG_CONFIG_HOME (otherwise a plain
/// `flutter test` would scribble on the real user config).
final bool _isolated = Platform.environment['XDG_CONFIG_HOME'] != null;

Object? _needsIsolation() => _isolated
    ? null
    : 'Set XDG_CONFIG_HOME to a temp dir to run config-persistence tests';

void main() {
  test(
    'searchFor records trimmed queries newest-first',
    skip: _needsIsolation(),
    () async {
      final state = await _boot();
      await state.searchFor('  Kid Again  ');
      await state.searchFor('ivycomb');
      expect(state.searchHistory, ['ivycomb', 'Kid Again']);
      // Re-searching bumps to the front without duplicating.
      await state.searchFor('kid again');
      expect(state.searchHistory, ['kid again', 'ivycomb']);
    },
  );

  test(
    'removeSearchHistory drops one entry and persists',
    skip: _needsIsolation(),
    () async {
      final state = await _boot();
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
      final reread = await _boot();
      expect(reread.searchHistory, ['ccc', 'aaa']);
    },
  );

  test(
    'clearSearchHistory empties memory and disk',
    skip: _needsIsolation(),
    () async {
      final state = await _boot();
      await state.searchFor('aaa');
      expect(state.searchHistory, isNotEmpty);
      state.clearSearchHistory();
      expect(state.searchHistory, isEmpty);
      final reread = await _boot();
      expect(reread.searchHistory, isEmpty);
    },
  );
}
