// YTM play-count cache: one fetch per track per session, the count is
// remembered, failed fetches stay uncached and refetch on the next ask.

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fakes.dart';

/// A realistic view count: big enough that a count confused with a track id,
/// a duration or another track's total is obvious.
const _bigViewCount = 1234567;

/// The count the retry of a failed fetch returns.
const _retryViewCount = 42;

/// Two distinct counts, so a cache keyed on the wrong track shows up as a
/// wrong number rather than as no number.
const _firstTrackViewCount = 7;
const _secondTrackViewCount = 9;

void main() {
  late FakeTube tube;

  setUp(() {
    tube = FakeTube();
    addTearDown(tube.close);
  });

  Future<void> pumpShell(WidgetTester tester) async {
    await tester.pumpWidget(const Placeholder());
  }

  testWidgets('caches after the first fetch', (tester) async {
    tube.nextViewCount = _bigViewCount;
    final state = await bootAppState(tube: tube);
    await pumpShell(tester);
    expect(tube.viewCountCalls, 0);
    expect(await state.fetchYtmPlayCount('vid1'), _bigViewCount);
    expect(tube.viewCountCalls, 1);
    expect(state.ytmPlayCount('vid1'), _bigViewCount);
    // Second and concurrent ask come from the cache.
    expect(await state.fetchYtmPlayCount('vid1'), _bigViewCount);
    expect(await state.fetchYtmPlayCount('vid1'), _bigViewCount);
    expect(tube.viewCountCalls, 1);
  });

  testWidgets('a failed fetch stays uncached and refetches', (tester) async {
    tube.nextViewCount = null;
    final state = await bootAppState(tube: tube);
    await pumpShell(tester);
    expect(await state.fetchYtmPlayCount('vid2'), 0);
    expect(state.ytmPlayCount('vid2'), isNull);
    tube.nextViewCount = _retryViewCount;
    expect(await state.fetchYtmPlayCount('vid2'), _retryViewCount);
    expect(tube.viewCountCalls, 2);
  });

  testWidgets('a zero count is not cached either', (tester) async {
    tube.nextViewCount = 0;
    final state = await bootAppState(tube: tube);
    await pumpShell(tester);
    expect(await state.fetchYtmPlayCount('vid3'), 0);
    expect(state.ytmPlayCount('vid3'), isNull);
  });

  testWidgets('only the requested track is cached', (tester) async {
    tube.nextViewCount = _firstTrackViewCount;
    final state = await bootAppState(tube: tube);
    await pumpShell(tester);
    expect(await state.fetchYtmPlayCount('a'), _firstTrackViewCount);
    tube.nextViewCount = _secondTrackViewCount;
    expect(await state.fetchYtmPlayCount('b'), _secondTrackViewCount);
    expect(state.ytmPlayCount('a'), _firstTrackViewCount);
  });
}
