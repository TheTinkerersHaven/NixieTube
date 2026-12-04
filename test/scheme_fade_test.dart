// The cover accent crossfades, but it lands in a handful of steps rather
// than once per frame: a `Theme` handed a new `ColorScheme` rebuilds every
// descendant that reads the scheme, and on an album page that is each
// visible track row. Ten steps over half a second read the same.

import 'package:flutter_test/flutter_test.dart';

import 'package:material_ui/material_ui.dart';

import 'package:nixietube/ui/theme.dart';
import 'package:nixietube/ui/widgets/palette_backdrop.dart';

final _base = buildTheme().colorScheme;
final _first = _base.copyWith(primary: const Color(0xFFE7B9DA));
final _second = _base.copyWith(primary: const Color(0xFF3A7BD5));

/// Records the scheme's primary every time it is built.
class _Watch extends StatelessWidget {
  const _Watch(this.log);

  final List<Color> log;

  @override
  Widget build(BuildContext context) {
    log.add(Theme.of(context).colorScheme.primary);

    return const SizedBox.shrink();
  }
}

int _argb(Color c) => c.toARGB32();

Widget _app(ColorScheme scheme, List<Color> log, {Duration? duration}) =>
    MaterialApp(
      theme: buildTheme(),
      home: SchemeFade(
        scheme: scheme,
        duration: duration ?? const Duration(milliseconds: 300),
        child: _Watch(log),
      ),
    );

/// Frames pumped through a fade: 25 × 16 ms is 400 ms of animation, more
/// than the fade takes, so a per-frame rebuild would show up as 26 builds.
const _fadeFrames = 25;

void main() {
  testWidgets('the accent lands in a handful of steps, not every frame', (
    tester,
  ) async {
    final log = <Color>[];
    await tester.pumpWidget(_app(_first, log));
    expect(log.map(_argb), [_argb(_first.primary)]);
    await tester.pumpAndSettle();

    // Swap the accent, then walk the whole fade a frame at a time.
    await tester.pumpWidget(_app(_second, log));
    for (var i = 0; i < _fadeFrames; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pumpAndSettle();

    // It animated (more than the two endpoints)...
    expect(log.length, greaterThan(2));
    // ...in steps, not per frame: 25 pumped frames would have been 26 builds.
    expect(log.length, lessThanOrEqualTo(schemeFadeSteps + 2));
    // ...and it ends exactly on the scheme it was handed.
    expect(_argb(log.last), _argb(_second.primary));
  });

  testWidgets('the first build wears the accent with nothing to fade', (
    tester,
  ) async {
    final log = <Color>[];
    await tester.pumpWidget(_app(_first, log));
    // No ramp up from the theme's own accent: the cover is already there.
    expect(log.map(_argb), [_argb(_first.primary)]);
  });

  testWidgets('an interrupted fade carries on from where it was', (
    tester,
  ) async {
    final log = <Color>[];
    await tester.pumpWidget(_app(_first, log));
    await tester.pumpAndSettle();

    await tester.pumpWidget(_app(_second, log));
    await tester.pump(const Duration(milliseconds: 150));
    final interrupted = log.last;
    expect(interrupted, isNot(_first.primary));
    expect(interrupted, isNot(_second.primary));

    // A third accent arrives mid-fade: the next build must start from the
    // colour that was on screen, not snap back to the first one.
    final third = _base.copyWith(primary: const Color(0xFF1DB954));
    await tester.pumpWidget(_app(third, log));
    expect(log.last, interrupted);
    await tester.pumpAndSettle();
    expect(_argb(log.last), _argb(third.primary));
  });

  testWidgets('no duration cuts, as reduced motion asks', (tester) async {
    final log = <Color>[];
    await tester.pumpWidget(_app(_first, log, duration: Duration.zero));
    await tester.pumpWidget(_app(_second, log, duration: Duration.zero));
    // One rebuild, already at the new accent.
    expect(log.map(_argb), [_argb(_first.primary), _argb(_second.primary)]);
  });
}
