// The ticks are counters in the app snapshot; each provider exposes one
// slice, so a widget rebuilds when its own generation moves and not when
// an unrelated domain changes.

import 'package:flutter/widgets.dart' show Column, SizedBox;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/state/app_state_provider.dart';

import 'fakes.dart';

/// Boots the app state and a container over it.
Future<(AppState, ProviderContainer)> _harness() async {
  final state = await bootAppState(tube: FakeTube());
  final container = ProviderContainer(
    overrides: [appStateProvider.overrideWith(() => state)],
  );

  return (state, container);
}

void main() {
  testWidgets('each tick provider exposes the state counter', (tester) async {
    final (state, container) = await _harness();

    expect(container.read(paletteTickProvider), state.paletteTickCount);
    expect(container.read(progressTickProvider), state.progressTickCount);
    expect(container.read(volumeTickProvider), state.volumeTickCount);
    container.dispose();
  });

  testWidgets('a tick rebuilds only its own provider', (tester) async {
    final (state, container) = await _harness();

    var domainBuilds = 0;
    var tickBuilds = 0;
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: Column(
          children: [
            // A page that renders one config field: a bare app-state
            // notification changes nothing it reads, so it stays still.
            Consumer(
              builder: (context, ref, child) {
                ref.watch(
                  configStateProvider.select((c) => c.highContrast),
                );
                domainBuilds++;

                return const SizedBox.shrink();
              },
            ),
            // A row that watches the palette tick: it must not rebuild
            // when the app state notifies for an unrelated reason.
            Consumer(
              builder: (context, ref, child) {
                ref.watch(paletteTickProvider);
                tickBuilds++;

                return const SizedBox.shrink();
              },
            ),
          ],
        ),
      ),
    );
    expect(domainBuilds, 1);
    expect(tickBuilds, 1);

    state.refreshSnapshot();
    await tester.pump();
    expect(
      domainBuilds,
      1,
      reason: 'a bare snapshot changes no selected field',
    );
    expect(tickBuilds, 1, reason: 'an app-state notification is not a tick');

    state.config.highContrast = true;
    state.refreshConfig();
    await tester.pump();
    expect(domainBuilds, 2);

    state.bumpPaletteTick();
    await tester.pump();
    expect(tickBuilds, 2);
    expect(domainBuilds, 2, reason: 'a palette tick is not a config change');
    container.dispose();
  });
}
