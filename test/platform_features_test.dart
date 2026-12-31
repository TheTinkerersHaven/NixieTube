// Which integrations a build can use. The predicates are pure so the
// desktop/phone split is testable without running on the platform.

import 'package:flutter_test/flutter_test.dart';

import 'package:nixietube/sys/platform_features.dart';

void main() {
  test('desktop sessions have a window, a tray and local sockets', () {
    for (final p in [
      AppPlatform.linux,
      AppPlatform.windows,
      AppPlatform.macOS,
    ]) {
      expect(isDesktop(p), isTrue, reason: '$p');
      expect(supportsTray(p), isTrue, reason: '$p');
      expect(supportsEmbeddedLogin(p), isTrue, reason: '$p');
      expect(supportsDiscordRpc(p), isTrue, reason: '$p');
      expect(supportsBackgroundAudio(p), isFalse, reason: '$p');
    }
  });

  test('only the media_kit hosts carry the cubic volume curve', () {
    // Linux and Windows play through just_audio_media_kit (mpv, whose
    // volume is the cube of the amplitude); macOS has no media_kit plugin
    // and the phones take a linear fraction.
    expect(engineVolumeIsCubic(AppPlatform.linux), isTrue);
    expect(engineVolumeIsCubic(AppPlatform.windows), isTrue);
    expect(engineVolumeIsCubic(AppPlatform.macOS), isFalse);
    expect(engineVolumeIsCubic(AppPlatform.android), isFalse);
    expect(engineVolumeIsCubic(AppPlatform.ios), isFalse);
  });

  test('a quiet master is lifted only where the player amplifies', () {
    // mpv takes its volume past full scale (its `volume-max` of 130 is
    // (1.3)³ of amplitude, about +6.8 dB), so a boost has somewhere to go.
    expect(engineVolumeCeiling(AppPlatform.linux), greaterThan(100));
    expect(engineVolumeCeiling(AppPlatform.windows), greaterThan(100));
    expect(engineMaxBoostDb(AppPlatform.linux), greaterThan(0));
    expect(engineMaxBoostDb(AppPlatform.windows), greaterThan(0));
    // Android uses native AndroidLoudnessEnhancer (+6 dB with peak limiter).
    expect(engineVolumeCeiling(AppPlatform.android), greaterThan(100));
    expect(engineMaxBoostDb(AppPlatform.android), greaterThan(0));
    // iOS linear player stops at unity.
    expect(engineVolumeCeiling(AppPlatform.ios), 100);
    expect(engineMaxBoostDb(AppPlatform.ios), 0);
  });

  test('phones have no desktop session, tray or Discord socket', () {
    for (final p in [AppPlatform.android, AppPlatform.ios]) {
      expect(isDesktop(p), isFalse, reason: '$p');
      expect(supportsTray(p), isFalse, reason: '$p');
      expect(supportsDiscordRpc(p), isFalse, reason: '$p');
      // ...but they do need the OS media session to keep playing.
      expect(supportsBackgroundAudio(p), isTrue, reason: '$p');
      expect(engineVolumeIsCubic(p), isFalse, reason: '$p');
    }
    // The Social SDK ships an AAR for Android; presence goes through the
    // installed Discord app's RPC service there.
    expect(supportsDiscordSocialSdk(AppPlatform.android), isTrue);
    for (final p in [
      AppPlatform.ios,
      AppPlatform.linux,
      AppPlatform.windows,
      AppPlatform.macOS,
      AppPlatform.other,
    ]) {
      expect(supportsDiscordSocialSdk(p), isFalse, reason: '$p');
    }
  });

  test('an in-app sign-in page runs on desktop and Android only', () {
    // iOS has neither a WebKit window nor a cookie store the app can
    // read, so it stays on the cookie paste.
    for (final p in [
      AppPlatform.linux,
      AppPlatform.windows,
      AppPlatform.macOS,
      AppPlatform.android,
    ]) {
      expect(supportsEmbeddedLogin(p), isTrue, reason: '$p');
    }
    expect(supportsEmbeddedLogin(AppPlatform.ios), isFalse);
    expect(supportsEmbeddedLogin(AppPlatform.other), isFalse);
  });

  test('desktop and Android have an update flow', () {
    // Desktop replaces an AppImage; Android hands its ABI-matching APK to
    // the system installer. iOS has no sideloading path in this build.
    for (final p in [
      AppPlatform.linux,
      AppPlatform.windows,
      AppPlatform.macOS,
      AppPlatform.android,
    ]) {
      expect(supportsSelfUpdate(p), isTrue, reason: '$p');
    }
    for (final p in [AppPlatform.ios, AppPlatform.other]) {
      expect(supportsSelfUpdate(p), isFalse, reason: '$p');
    }
  });

  test('MPRIS is the Linux session bus and nothing else', () {
    expect(supportsMpris(AppPlatform.linux), isTrue);
    for (final p in [
      AppPlatform.windows,
      AppPlatform.macOS,
      AppPlatform.android,
      AppPlatform.ios,
      AppPlatform.other,
    ]) {
      expect(supportsMpris(p), isFalse, reason: '$p');
    }
  });

  test('only a Linux session has an accent of its own to read', () {
    // A GTK stylesheet and the XDG portal are Linux session things: a
    // phone's accent arrives through the wallpaper plugin instead, and the
    // read is never started there.
    expect(supportsSessionAccent(AppPlatform.linux), isTrue);
    for (final p in [
      AppPlatform.windows,
      AppPlatform.macOS,
      AppPlatform.android,
      AppPlatform.ios,
      AppPlatform.other,
    ]) {
      expect(supportsSessionAccent(p), isFalse, reason: '$p');
    }
  });

  test('the launcher icon switch and the cookie jar are Android alone', () {
    // Both go through a channel into MainActivity: anywhere else the call
    // would only come back as a missing plugin.
    for (final p in [
      AppPlatform.linux,
      AppPlatform.windows,
      AppPlatform.macOS,
      AppPlatform.ios,
      AppPlatform.other,
    ]) {
      expect(supportsLauncherIconSwitch(p), isFalse, reason: '$p');
      expect(ownsWebViewCookieJar(p), isFalse, reason: '$p');
    }
    expect(supportsLauncherIconSwitch(AppPlatform.android), isTrue);
    expect(ownsWebViewCookieJar(AppPlatform.android), isTrue);
  });

  group('menusOpenOnHold', () {
    test('a phone keeps the hold at every width', () {
      // No hover reveals the ⋮ and there is no right-click, so a tablet or a
      // sideways phone — which takes the wide layout — still needs the hold.
      for (final p in [AppPlatform.android, AppPlatform.ios]) {
        expect(menusOpenOnHold(p, compact: true), isTrue, reason: '$p');
        expect(menusOpenOnHold(p, compact: false), isTrue, reason: '$p');
      }
    });

    test('a desktop keeps the hold in a narrow window only', () {
      for (final p in [
        AppPlatform.linux,
        AppPlatform.windows,
        AppPlatform.macOS,
        AppPlatform.other,
      ]) {
        expect(menusOpenOnHold(p, compact: true), isTrue, reason: '$p');
        expect(menusOpenOnHold(p, compact: false), isFalse, reason: '$p');
      }
    });
  });

  test('a test can stand in as another host, and only until it clears it', () {
    final real = currentPlatform();
    expect(debugHostOverride, isNull);
    debugHostOverride = AppPlatform.android;
    addTearDown(() => debugHostOverride = null);
    expect(currentPlatform(), AppPlatform.android);
    expect(supportsVolumeSlider(currentPlatform()), isFalse);

    debugHostOverride = null;
    expect(currentPlatform(), real);
  });
}
