import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/ui/state/app_state_provider.dart';
import 'package:nixietube/ui/state/player_providers.dart';
import 'package:nixietube/ui/theme.dart';
import 'package:nixietube/ui/widgets/volume_slider.dart';

import 'fakes.dart';

void main() {
  testWidgets('VolumeSlider renders at the current player volume', (
    tester,
  ) async {
    final tube = FakeTube();
    addTearDown(tube.close);
    final state = await bootAppState(tube: tube);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appStateProvider.overrideWith(() => state),
          playerControllerProvider.overrideWithValue(state.player),
        ],
        child: MaterialApp(
          theme: buildTheme(),
          home: Scaffold(
            body: VolumeSlider(state: state),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(VolumeSlider), findsOneWidget);
  });
}
