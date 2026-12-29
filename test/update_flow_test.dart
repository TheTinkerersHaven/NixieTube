// The update banner and the App updates card share one check: tapping
// Install must land on the section with the release already in hand,
// instead of asking for a second scan.

import 'package:flutter_test/flutter_test.dart';
import 'package:nixietube/main.dart';
import 'package:nixietube/sys/discord.dart';
import 'package:nixietube/sys/lastfm.dart';
import 'package:nixietube/sys/mpris.dart';
import 'package:nixietube/sys/platform_features.dart';
import 'package:nixietube/sys/updater.dart';
import 'package:nixietube/ui/app_state.dart';

import 'fakes.dart';

/// How far down the settings page the App updates heading has to sit for the
/// banner's Install to land on it rather than on the top of the page.
const _appUpdatesHeadingTopPx = 300;

const _info = UpdateInfo(
  version: '9.9.9',
  downloadUrl: 'https://example.com/NixieTube-x86_64.AppImage',
);

class _FakeUpdater extends Updater {
  _FakeUpdater(
    this.info, {
    this.installable = true,
    this.packageInstallable = false,
  });

  final UpdateInfo? info;

  /// Whether this build can replace its own binary directly.
  final bool installable;

  /// Whether this build can hand an APK to Android's installer.
  final bool packageInstallable;
  int checks = 0;
  UpdateInfo? applied;

  @override
  bool get canInstallInPlace => installable;

  @override
  bool get canInstallPackage => packageInstallable;

  @override
  Future<UpdateInfo?> checkForUpdates() async {
    checks++;

    return info;
  }

  @override
  Future<String?> applyUpdate(UpdateInfo info) async {
    applied = info;

    return packageInstallable
        ? '/tmp/NixieTube.apk'
        : '/tmp/NixieTube.AppImage';
  }
}

/// Boots the app shell with a fake updater and registers the usual
/// teardowns. [opened] collects every URL the app hands to the system
/// browser, so a download link can be asserted.
Future<(AppState, _FakeUpdater)> _pumpApp(
  WidgetTester tester, {
  bool installable = true,
  bool packageInstallable = false,
  List<String>? opened,
}) async {
  final updater = _FakeUpdater(
    _info,
    installable: installable,
    packageInstallable: packageInstallable,
  );
  final state = await bootAppState(
    tube: FakeTube(),
    updater: updater,
    openUrl: (url) async => opened?.add(url),
  );
  final mpris = MprisService(controller: state.player);
  addTearDown(mpris.dispose);
  final DiscordPresenceBase discord = DiscordPresence();
  addTearDown(discord.dispose);
  final lastfm = LastFmService(config: state.config);
  addTearDown(lastfm.dispose);
  await tester.pumpWidget(
    playerScope(
      state,
      NixieTubeApp(
        mpris: mpris,
        discord: discord,
        lastfm: lastfm,
      ),
    ),
  );
  await tester.pump();

  return (state, updater);
}

/// Taps a control through its text; M3E buttons need the position
/// rather than the widget finder.
Future<void> _tapText(WidgetTester tester, String text) async {
  await tester.tapAt(tester.getCenter(find.text(text)));
}

void main() {
  testWidgets('Install on the banner lands on App updates without a rescan', (
    tester,
  ) async {
    final (state, updater) = await _pumpApp(tester);
    await state.checkForUpdates();
    await tester.pump();

    expect(updater.checks, 1);
    expect(find.text('Version 9.9.9 is available.'), findsOneWidget);

    await _tapText(tester, 'Install');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 500));

    expect(state.screen, Screen.settings);
    // The startup result is reused: no second scan, and the section is
    // already in view.
    expect(updater.checks, 1);
    expect(state.focusAppUpdates, isFalse);
    expect(find.text('Version 9.9.9 is available.'), findsOneWidget);
    final title = tester.getRect(find.text('App updates'));
    expect(title.top, lessThan(_appUpdatesHeadingTopPx));
  });

  testWidgets('The updates card only rescans when asked', (tester) async {
    final (state, updater) = await _pumpApp(tester);
    await state.checkForUpdates();
    await tester.pump();
    state.openAppUpdates();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 500));
    expect(updater.checks, 1);

    await _tapText(tester, 'Check for updates');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(updater.checks, 2);
    expect(find.text('Version 9.9.9 is available.'), findsOneWidget);
  });

  testWidgets('Install update from the card applies the release', (
    tester,
  ) async {
    final (state, updater) = await _pumpApp(tester);
    await state.checkForUpdates();
    await tester.pump();
    state.openAppUpdates();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 500));

    await _tapText(tester, 'Install update');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(updater.applied, same(_info));
    expect(
      find.text('Update installed. Restart NixieTube to use the new version.'),
      findsOneWidget,
    );
  });

  testWidgets('Android hands the APK to the system installer', (tester) async {
    debugHostOverride = AppPlatform.android;
    addTearDown(() => debugHostOverride = null);
    final (state, updater) = await _pumpApp(
      tester,
      installable: false,
      packageInstallable: true,
    );
    await state.checkForUpdates();
    await tester.pump();

    expect(find.text('Install'), findsOneWidget);
    state.openAppUpdates();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Check for updates'), findsOneWidget);

    await _tapText(tester, 'Install update');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(updater.applied, same(_info));
    expect(
      find.text('Update downloaded. Confirm the installation in Android.'),
      findsOneWidget,
    );
    expect(
      find.text('Update installed. Restart NixieTube to use the new version.'),
      findsNothing,
    );
  });

  testWidgets('a build that cannot install offers the download page', (
    tester,
  ) async {
    final opened = <String>[];
    final (state, updater) = await _pumpApp(
      tester,
      installable: false,
      opened: opened,
    );
    await state.checkForUpdates();
    await tester.pump();

    // The banner links straight to the release: there is nothing to
    // install this build could act on.
    expect(find.text('Version 9.9.9 is available.'), findsOneWidget);
    expect(find.text('Install'), findsNothing);
    await _tapText(tester, 'Download');
    await tester.pump();
    expect(opened.single, githubReleasesPageUrl);
    expect(updater.applied, isNull);

    // The card says the same thing instead of showing a dead button,
    // and the button sits on the trailing edge of the card.
    state.openAppUpdates();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Open the download page'), findsOneWidget);
    expect(find.text('Check for updates'), findsNothing);
    expect(find.text('Install update'), findsNothing);
    final button = tester.getRect(find.text('Open the download page'));
    final logicalWidth =
        tester.view.physicalSize.width / tester.view.devicePixelRatio;
    expect(button.center.dx, greaterThan(logicalWidth / 2));
  });
}
