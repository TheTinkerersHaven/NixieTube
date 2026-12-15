// The Share entry: the system panel's channel call, the clipboard fallback
// where a host has no panel, and the line a menu hands the chooser.

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/sys/platform_features.dart';
import 'package:nixietube/sys/share.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/widgets/share_action.dart';
import 'package:nixietube/ui/widgets/track_row.dart';
import 'package:provider/provider.dart';

import 'fakes.dart';

const _track = Track(
  videoId: 'v1',
  title: 'Song',
  artists: [ArtistRef('Artist A'), ArtistRef('Artist B')],
);

/// The link a row's menu hands the panel.
const _shareText = 'Song — Artist A, Artist B\nhttps://youtu.be/v1';

/// The channel the Android side answers.
const _channel = MethodChannel('nixietube/share');

void main() {
  tearDown(() => debugHostOverride = null);

  test(
    'the panel opens on Android with the track line and its title',
    () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      debugHostOverride = AppPlatform.android;
      final calls = <MethodCall>[];
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(_channel, (call) async {
        calls.add(call);

        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));

      final opened = await openSharePanel(
        shareTextForTrack(_track),
        subject: _track.title,
      );

      expect(opened, isTrue);
      expect(calls, hasLength(1));
      expect(calls.single.method, 'share');
      expect(calls.single.arguments, {'text': _shareText, 'subject': 'Song'});
    },
  );

  test('a host with no panel is not asked at all', () async {
    debugHostOverride = AppPlatform.linux;
    var calls = 0;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_channel, (call) async {
      calls++;

      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));

    expect(await openSharePanel('anything'), isFalse);
    expect(calls, 0);
    expect(supportsShareSheet(AppPlatform.linux), isFalse);
    expect(supportsShareSheet(AppPlatform.android), isTrue);
  });

  test('a track without artists shares just its link', () {
    const bare = Track(videoId: 'v2', title: 'Bare');

    expect(shareTextForTrack(bare), 'https://youtu.be/v2');
  });

  testWidgets('the row menu offers Share on a phone and not on the desktop', (
    tester,
  ) async {
    final state = await bootAppState(tube: FakeTube());

    Future<void> pumpMenu() async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ChangeNotifierProvider<AppState>.value(
              value: state,
              child: Builder(
                builder: (context) => Column(
                  children: trackMenuItems(context, _track),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
    }

    await pumpMenu();
    expect(find.text('Share'), findsNothing);
    expect(find.text('Copy link'), findsOneWidget);

    debugHostOverride = AppPlatform.android;
    await pumpMenu();
    expect(find.text('Share'), findsOneWidget);
    expect(find.text('Copy link'), findsOneWidget);
  });
}
