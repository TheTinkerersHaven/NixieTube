// The navigation stack's owner: a push or a pop notifies the provider, an
// unrelated app-state change does not, and the derived fields follow the
// stack.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/state/app_state_provider.dart';
import 'package:nixietube/ui/state/navigation_providers.dart';

import 'fakes.dart';

ProviderContainer _container(AppState state) {
  final container = ProviderContainer(
    overrides: [appStateProvider.overrideWith(() => state)],
  );
  addTearDown(container.dispose);

  return container;
}

void main() {
  test('a push and a pop republish the stack, a tick does not', () async {
    final state = await bootAppState(tube: FakeTube());
    final container = _container(state);

    final first = container.read(navigationProvider);
    expect(first.screen, Screen.home);
    expect(first.canGoBack, isFalse);
    expect(first.parentScreen, isNull);

    var rebuilds = 0;
    container.listen(navigationProvider, (previous, next) => rebuilds++);

    // An app-state change that is not a navigation (the controller only
    // notifies on a real navigation) leaves the value alone.
    state.refreshSnapshot();
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(rebuilds, 0);
    expect(identical(container.read(navigationProvider), first), isTrue);

    state.go(Screen.search);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(rebuilds, 1);

    final pushed = container.read(navigationProvider);
    expect(pushed.screen, Screen.search);
    expect(pushed.canGoBack, isTrue);
    expect(pushed.parentScreen, Screen.home);

    state.goBack();
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(rebuilds, 2);

    final back = container.read(navigationProvider);
    expect(back.screen, Screen.home);
    expect(back.canGoBack, isFalse);
    expect(back.parentScreen, isNull);
    expect(back.pages, first.pages);
  });

  testWidgets('a detail entry carries its item and its parent', (tester) async {
    final state = await bootAppState(tube: FakeTube());
    final container = _container(state);

    const item = BrowseItem(
      title: 'Artist',
      subtitle: 'Artist name',
      browseId: 'UCartist',
      thumbnails: [],
    );
    state.go(Screen.detail, detail: item);

    final view = container.read(navigationProvider);
    expect(view.screen, Screen.detail);
    expect(view.detailItem?.browseId, 'UCartist');
    expect(view.detailItem?.title, 'Artist');
    expect(view.parentScreen, Screen.home);
    expect(view.canGoBack, isTrue);

    // Going back to the root clears the detail.
    state.goBack();
    final root = container.read(navigationProvider);
    expect(root.screen, Screen.home);
    expect(root.detailItem, isNull);
  });

  testWidgets('tapping the current tab does not republish', (tester) async {
    final state = await bootAppState(tube: FakeTube());
    final container = _container(state);
    container.read(navigationProvider);

    var rebuilds = 0;
    container.listen(navigationProvider, (previous, next) => rebuilds++);

    state.go(Screen.home);
    expect(rebuilds, 0);
  });
}
