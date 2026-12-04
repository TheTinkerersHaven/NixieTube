// The quality pill beside the Now Playing actions: it names the stream the
// player actually got, in the two lengths the header has room for, and shows
// nothing before one has been resolved.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/innertube/inner_tube.dart';
import 'package:nixietube/core/innertube/stream_resolver.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/core/player/player_state.dart' show SleepTimerMode;
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/screens/now_playing_mobile.dart';
import 'package:nixietube/ui/theme.dart';
import 'package:nixietube/ui/widgets/player_dock.dart';
import 'package:nixietube/ui/widgets/quality_pill.dart';
import 'package:provider/provider.dart';

import 'fakes.dart';

/// What the fake resolver opens every stream at, and the loudness it reads
/// off the stream (the pill prints neither the codec choice nor this).
const _bitrate = 160000;
const _loudnessDb = 2.29;

/// The share of the surface behind a control the glass may take before it
/// stops reading as glass.
const _maxGlassAlpha = 0.2;

const _track = Track(
  videoId: 'v1',
  title: 'Cities',
  artists: [ArtistRef('Throttle', browseId: 'UC1')],
  album: AlbumRef('Where U Are'),
  durationSec: 200,
);

/// InnerTube stub: no network, no timers outliving the test.
class _QuietTube extends InnerTube {
  @override
  Future<Track> enrichTrack(Track track) async => track;

  @override
  Future<RatingStatus> rating(String videoId) async => RatingStatus.unknown;

  @override
  Future<Map<String, RatingStatus>> ratings(
    List<String> videoIds, {
    int concurrency = 8,
  }) async => {};
}

Future<AppState> _boot(
  WidgetTester tester, {
  Size size = const Size(1200, 800),
  Widget? body,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  final dir = Directory.systemTemp.createTempSync('nt-quality-pill');
  addTearDown(() => dir.deleteSync(recursive: true));
  final state = await bootAppState(
    tube: _QuietTube(),
    configDirPath: dir.path,
    resolveStream: (id) async => ResolvedStream(
      url: 'https://x/$id',
      bitrate: _bitrate,
      codec: 'opus',
      loudnessDb: _loudnessDb,
    ),
  );
  await tester.pumpWidget(
    MaterialApp(
      theme: buildTheme(),
      home: MultiProvider(
        providers: [ChangeNotifierProvider.value(value: state)],
        child: Scaffold(body: Center(child: body ?? const QualityPill())),
      ),
    ),
  );
  await tester.pump();

  return state;
}

Future<void> _play(AppState state, WidgetTester tester) async {
  state.player.playTracks([_track]);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 20));
}

void main() {
  testWidgets('nothing to report draws nothing', (tester) async {
    await _boot(tester);

    expect(find.byType(QualityPill), findsOneWidget);
    expect(find.byType(Text), findsNothing);
  });

  testWidgets('the resolved stream is named once one is open', (tester) async {
    final state = await _boot(tester);

    await _play(state, tester);

    expect(find.text('Opus · 160 kbps'), findsOneWidget);
  });

  testWidgets('a phone drops the unit to keep the header narrow', (
    tester,
  ) async {
    final state = await _boot(tester, size: const Size(400, 800));

    await _play(state, tester);

    expect(find.text('Opus · 160k'), findsOneWidget);
  });

  testWidgets('the loudness it read is on the state too', (tester) async {
    final state = await _boot(tester);

    await _play(state, tester);

    expect(state.playerState.quality?.loudnessDb, _loudnessDb);
  });

  testWidgets('the pill wears the same glass as the transport thumbs', (
    tester,
  ) async {
    final state = await _boot(tester);
    await _play(state, tester);
    state.testAccount = 'Tester';
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTheme(),
        home: MultiProvider(
          providers: [ChangeNotifierProvider.value(value: state)],
          child: Scaffold(
            body: Row(
              children: [
                const QualityPill(),
                PlayerThumbPair(state: state),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    Container pillOf(Finder finder) => tester.widget<Container>(
      find.descendant(of: finder, matching: find.byType(Container)).first,
    );

    BoxDecoration glassOf(Finder finder) {
      final decoration = pillOf(finder).decoration;
      if (decoration is! BoxDecoration) {
        fail('the pill should paint a BoxDecoration');
      }

      return decoration;
    }

    Border borderOf(BoxDecoration decoration) {
      final border = decoration.border;
      if (border is! Border) fail('the pill should draw a Border');

      return border;
    }

    BorderRadius radiusOf(BoxDecoration decoration) {
      final radius = decoration.borderRadius;
      if (radius is! BorderRadius) fail('the pill should round its corners');

      return radius;
    }

    final pill = glassOf(find.byType(QualityPill));
    final thumbs = glassOf(find.byType(PlayerThumbPair));

    // One recipe for the header's chrome: the same wash, the same hairline,
    // and the same capsule edge as the thumbs in the bottom bar.
    expect(pill.color, thumbs.color);
    expect(borderOf(pill).top.color, borderOf(thumbs).top.color);
    expect(radiusOf(pill).topLeft.x, radiusOf(thumbs).topLeft.x);
    // Glass, not a painted chip: the surface behind it shows through.
    expect(pill.color?.a, lessThan(_maxGlassAlpha));
  });

  testWidgets(
    'the phone header holds it beside the menu, without overflowing',
    (tester) async {
      final state = await _boot(
        tester,
        size: const Size(360, 800),
        body: const NowPlayingMobile(
          track: _track,
          signedIn: true,
          libraryAvailable: true,
          hasQueue: true,
          sleepMode: SleepTimerMode.off,
          sleepEndsAt: null,
        ),
      );
      await _play(state, tester);
      await tester.pump(const Duration(milliseconds: 100));

      expect(find.text('Opus · 160k'), findsOneWidget);
      final pill = tester.getRect(find.text('Opus · 160k'));
      final menu = tester.getRect(find.byTooltip('More actions'));
      expect(pill.right, lessThanOrEqualTo(menu.left));
      expect(pill.center.dy, closeTo(menu.center.dy, 1));
      // A 360dp phone is where the header has the least room: a Row that did
      // not fit would have thrown by now.
      expect(tester.takeException(), isNull);
    },
  );
}
