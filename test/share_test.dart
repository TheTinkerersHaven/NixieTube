// The Share entry: the system panel's channel call, the clipboard fallback
// where a host has no panel, the line a menu hands the chooser, and the
// template behind that line.

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/artwork/artwork_store.dart';
import 'package:nixietube/core/innertube/inner_tube.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/core/player/player_controller.dart';
import 'package:nixietube/sys/discord.dart';
import 'package:nixietube/sys/lastfm.dart';
import 'package:nixietube/sys/mpris.dart';
import 'package:nixietube/sys/platform_features.dart';
import 'package:nixietube/sys/share.dart';
import 'package:nixietube/sys/sys_config.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/screens/settings_screen.dart';
import 'package:nixietube/ui/state/app_state_provider.dart';
import 'package:nixietube/ui/state/service_providers.dart';
import 'package:nixietube/ui/widgets/share_action.dart';
import 'package:nixietube/ui/widgets/track_row.dart';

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

/// How far one scroll step moves the settings list in the dialog test:
/// enough to clear the fold without overshooting past the row.
const _scrollDeltaPx = 200.0;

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

  test('a track without artists shares its title and its link', () {
    const bare = Track(videoId: 'v2', title: 'Bare');

    expect(shareTextForTrack(bare), 'Bare\nhttps://youtu.be/v2');
  });

  group('share templates', () {
    const full = Track(
      videoId: 'v9',
      title: 'Song',
      artists: [ArtistRef('Artist A'), ArtistRef('Artist B')],
      album: AlbumRef('Album', kind: ReleaseKind.album, year: '2024'),
      durationSec: 213,
    );

    const bare = Track(videoId: 'v2', title: 'Bare');

    test('every song keyword fills in', () {
      expect(
        shareTextForTrack(
          full,
          template:
              '<title> — <artists> [<album>, <year>] · <duration>\n<link>',
        ),
        'Song — Artist A, Artist B [Album, 2024] · 3:33\n'
        'https://youtu.be/v9',
      );
      expect(shareTextForTrack(full, template: '<artist>'), 'Artist A');
      expect(shareTextForTrack(full, template: '<url>'), 'https://youtu.be/v9');
      expect(shareTextForTrack(full, template: '<kind>'), 'Album');
    });

    test('an empty keyword takes its separators with it', () {
      // Leading, trailing and between-words positions all tidy up, and
      // the album-only line drops rather than leaving punctuation.
      expect(
        shareTextForTrack(
          bare,
          template: '<artists>, <title>\n<album>\n<link>',
        ),
        'Bare\nhttps://youtu.be/v2',
      );
      expect(
        shareTextForTrack(bare, template: '<title> <album> end'),
        'Bare end',
      );
      expect(
        shareTextForTrack(bare, template: '<album> (<year>)<title>'),
        'Bare',
      );
    });

    test('an unknown keyword stays as written', () {
      expect(shareTextForTrack(full, template: '<title> <foo>'), 'Song <foo>');
    });

    test('a template that renders nothing shares just the link', () {
      expect(shareTextForTrack(full, template: ''), 'https://youtu.be/v9');
      expect(
        shareTextForTrack(bare, template: '<album>'),
        'https://youtu.be/v2',
      );
    });

    test('a record fills its own keywords and leaves the song ones empty', () {
      expect(
        shareTextForRecord(
          title: 'Album',
          subtitle: 'Artist A · 2024',
          url: 'https://music.youtube.com/browse/MPRE1',
          kindLabel: 'Album',
        ),
        'Album\nhttps://music.youtube.com/browse/MPRE1',
      );
      expect(
        shareTextForRecord(
          title: 'Album',
          subtitle: 'Artist A · 2024',
          url: 'https://music.youtube.com/browse/MPRE1',
          kindLabel: 'Album',
          template: '<kind>: <title> — <subtitle>\n<link>',
        ),
        'Album: Album — Artist A · 2024\n'
        'https://music.youtube.com/browse/MPRE1',
      );
    });

    test('the template defaults and survives the settings file', () {
      final dir = Directory.systemTemp.createTempSync('nt-share-');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}/config.properties';
      final config = SysConfig(configPath: path);

      expect(config.shareTemplate, defaultShareTemplate);
      config.shareTemplate = '<title>\n<link>';
      expect(
        SysConfig(configPath: path).shareTemplate,
        '<title>\n<link>',
      );
    });
  });

  testWidgets('the row menu offers Share on a phone and not on the desktop', (
    tester,
  ) async {
    final state = await bootAppState(tube: FakeTube());

    Future<void> pumpMenu() async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [appStateProvider.overrideWith(() => state)],
          child: MaterialApp(
            home: Scaffold(
              body: Builder(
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

  testWidgets('the share message editor writes the template and previews it', (
    tester,
  ) async {
    final dir = Directory.systemTemp.createTempSync('nt-share-dialog-');
    addTearDown(() => dir.deleteSync(recursive: true));
    final tube = InnerTube();
    addTearDown(tube.close);
    final config = SysConfig(configPath: '${dir.path}/config.properties');
    final player = PlayerController(
      engine: FakeEngine(),
      tube: tube,
      configDirPath: dir.path,
    );
    addTearDown(player.dispose);
    final art = ArtworkStore(cacheDirPath: '${dir.path}/art');
    addTearDown(art.close);
    final state = AppState(
      tube: tube,
      player: player,
      art: art,
      config: config,
      openUrl: (_) async {},
    );
    addTearDown(state.dispose);
    final mpris = MprisService(controller: player);
    addTearDown(mpris.dispose);
    final discord = DiscordPresence();
    addTearDown(discord.dispose);
    final lastfm = LastFmService(config: config);
    addTearDown(lastfm.dispose);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appStateProvider.overrideWith(() => state),
          mprisServiceProvider.overrideWithValue(mpris),
          discordServiceProvider.overrideWithValue(discord),
          lastfmServiceProvider.overrideWithValue(lastfm),
        ],
        child: const MaterialApp(home: Scaffold(body: SettingsScreen())),
      ),
    );

    await openSettingsCategory(tester, 'Connections');
    await tester.scrollUntilVisible(
      find.text('Share message'),
      _scrollDeltaPx,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();
    // M3E buttons answer to a tap at their centre, not a widget tap.
    await tester.tapAt(tester.getCenter(find.text('Edit')));
    await tester.pumpAndSettle();

    expect(find.text('Message template'), findsOneWidget);
    expect(
      find.text(
        'Song title — Artist A, Artist B\nhttps://youtu.be/abcdefghijk',
      ),
      findsOneWidget,
    );

    await tester.enterText(
      find.byType(TextField).first,
      '<title> by <artists> (<year>)\n<link>',
    );
    await tester.pump();

    expect(config.shareTemplate, '<title> by <artists> (<year>)\n<link>');
    expect(
      find.text(
        'Song title by Artist A, Artist B (2024)\n'
        'https://youtu.be/abcdefghijk',
      ),
      findsOneWidget,
    );
    // The record sample has no artists or year: both drop away, but the
    // literal word between them stays — only punctuation is tidied.
    expect(
      find.text(
        'Album title by\nhttps://music.youtube.com/browse/MPREb1a2c3d4e5',
      ),
      findsOneWidget,
    );

    // A keyword chip inserts at the caret (the end, after enterText).
    await tester.tapAt(tester.getCenter(find.text('<album>')));
    await tester.pump();

    expect(config.shareTemplate, endsWith('<album>'));

    // The dialog scrolls on a short window: bring its buttons into view.
    await tester.ensureVisible(find.text('Reset to default'));
    await tester.pumpAndSettle();
    await tester.tapAt(tester.getCenter(find.text('Reset to default')));
    await tester.pump();

    expect(config.shareTemplate, defaultShareTemplate);
  });
}
