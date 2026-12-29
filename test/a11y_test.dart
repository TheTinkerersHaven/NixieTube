import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/ui/a11y.dart';
import 'package:nixietube/ui/state/app_state_provider.dart';

import 'fakes.dart';

void main() {
  testWidgets(
    'readMotionDuration falls back to full duration without AppState',
    (
      tester,
    ) async {
      const d = Duration(milliseconds: 300);
      late Duration got;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              got = readMotionDuration(context, d);

              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(got, d);
    },
  );

  testWidgets('motionDuration collapses to zero when reduced motion is on', (
    tester,
  ) async {
    final dir = Directory.systemTemp.createTempSync('nt-a11y');
    addTearDown(() => dir.deleteSync(recursive: true));
    final tube = FakeTube();
    addTearDown(tube.close);
    final state = await bootAppState(tube: tube);
    state.config.setBool('a11y.reducedMotion', true);
    const d = Duration(milliseconds: 300);
    late Duration got;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [appStateProvider.overrideWith(() => state)],
        child: MaterialApp(
          home: Builder(
            builder: (context) {
              got = readMotionDuration(context, d);

              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );
    expect(got, Duration.zero);
  });
}
