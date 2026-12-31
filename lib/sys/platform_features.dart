// What the running build can integrate with.
//
// The app ships on two very different hosts: a desktop session (Linux
// AppImage, plus the macOS/Windows scaffolding) and a phone. Several
// integrations only exist on one of them — MPRIS is a Linux session bus,
// Discord's Rich Presence socket lives next to the desktop client, the
// embedded login window is a WebKit view — so the decision "can this
// build use it?" belongs in one place instead of being re-derived with
// `Platform.isX` at every call site.
//
// [currentPlatform] is the only function that touches the OS; the
// predicates are pure and unit-tested.

import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show visibleForTesting;

/// The host the app is running on, as far as integrations care.
enum AppPlatform {
  /// A Linux session, where MPRIS, the accent read and the AppImage update
  /// all exist.
  linux,

  /// A Windows session.
  windows,

  /// A macOS session.
  macOS,

  /// A phone or tablet running Android, the one mobile host with an
  /// embedded login page and the Discord Social SDK.
  android,

  /// A phone or tablet running iOS.
  ios,

  /// Any host none of the above covers; every integration is off there.
  other,
}

/// The host [currentPlatform] answers for, when a test needs the widget
/// tree to behave as another one; null reads the real host.
///
/// The predicates below are pure, but the widgets that ask them read the
/// host through [currentPlatform] on every build — so a test that wants
/// to prove what a phone shows at a tablet's width sets this for its own
/// duration and clears it in a teardown.
@visibleForTesting
AppPlatform? debugHostOverride;

/// The host this process is running on.
AppPlatform currentPlatform() {
  final override = debugHostOverride;
  if (override != null) return override;
  if (Platform.isLinux) return AppPlatform.linux;
  if (Platform.isWindows) return AppPlatform.windows;
  if (Platform.isMacOS) return AppPlatform.macOS;
  if (Platform.isAndroid) return AppPlatform.android;
  if (Platform.isIOS) return AppPlatform.ios;

  return AppPlatform.other;
}

/// Whether [platform] is a desktop session with a window, a tray and
/// local sockets for other desktop apps to talk to.
bool isDesktop(AppPlatform platform) => switch (platform) {
  AppPlatform.linux || AppPlatform.windows || AppPlatform.macOS => true,
  _ => false,
};

/// Whether the host is a phone or tablet rather than a desktop session.
bool isMobilePlatform(AppPlatform platform) =>
    platform == AppPlatform.android || platform == AppPlatform.ios;

/// Whether the player bars should offer a volume slider.
///
/// Touch hosts have hardware volume keys and no system-wide volume
/// slider, so the control is noise there; desktop keeps it.
bool supportsVolumeSlider(AppPlatform platform) => !isMobilePlatform(platform);

/// Whether the app can show a Google sign-in page inside itself, so the
/// user never has to import a cookie: a WebKit window on desktop, the
/// system WebView on Android.
///
/// iOS has neither — a `WKWebView` cannot hand its cookie store to the
/// app — so it stays on the cookie paste.
bool supportsEmbeddedLogin(AppPlatform platform) =>
    isDesktop(platform) || platform == AppPlatform.android;

/// Whether Discord Rich Presence can work over the desktop IPC socket.
///
/// Discord exposes presence over a local IPC socket owned by the desktop
/// client; a phone has neither the socket nor a Discord client to own it.
bool supportsDiscordRpc(AppPlatform platform) => isDesktop(platform);

/// Whether Discord Rich Presence can run through the official Social SDK
/// (the discord_partner_sdk.aar), which publishes presence via the
/// installed Discord app's RPC service. Android only — the SDK ships an
/// AAR; iOS needs the xcframework, which is not vendored.
bool supportsDiscordSocialSdk(AppPlatform platform) =>
    platform == AppPlatform.android;

/// Whether MPRIS media keys can be exported.
///
/// MPRIS is a D-Bus interface of the Linux desktop session.
bool supportsMpris(AppPlatform platform) => platform == AppPlatform.linux;

/// Whether the session publishes an accent colour the app can read.
///
/// A GTK stylesheet and the XDG portal are both things of the Linux
/// desktop session. Everywhere else there is no sheet to look for and no
/// bus to ask — a phone's wallpaper colours arrive through
/// `DynamicColorBuilder` instead — so the read is never started there.
bool supportsSessionAccent(AppPlatform platform) =>
    platform == AppPlatform.linux;

/// Whether the launcher icon can be switched while the app runs.
///
/// Android only: the switch goes through a channel into the activity,
/// which enables one of the icon entries the manifest declares. Every
/// other host has no such channel, so asking it only comes back as a
/// missing plugin.
bool supportsLauncherIconSwitch(AppPlatform platform) =>
    platform == AppPlatform.android;

/// Whether signing out has an in-app browser cookie jar to clear.
///
/// Only Android's in-app sign-in page keeps a jar the app can reach; the
/// channel that empties it (`nixietube/cookies`) exists there alone.
bool ownsWebViewCookieJar(AppPlatform platform) =>
    platform == AppPlatform.android;

/// Whether a row's menu opens from a press-and-hold.
///
/// A list row shows its ⋮ button under a mouse and opens its menu on a
/// right-click too; a touch screen offers neither. So a phone needs the
/// hold — at every width, because a tablet or a phone turned sideways
/// takes the wide layout, and a hold keyed on the width alone left those
/// without a way into the menu. A narrow window keeps the hold as well,
/// so a touch screen on a desktop can use it there. [compact] says
/// whether the layout is the narrow one.
bool menusOpenOnHold(AppPlatform platform, {required bool compact}) =>
    compact || isMobilePlatform(platform);

/// Whether a tray icon can be shown.
bool supportsTray(AppPlatform platform) => isDesktop(platform);

/// Whether the host has a release flow the app can act on.
///
/// Desktop replaces an AppImage itself. Android downloads the APK for its
/// ABI and asks the system package installer to install it; iOS has no
/// sideloading path here, so it keeps no update row or startup check.
bool supportsSelfUpdate(AppPlatform platform) =>
    isDesktop(platform) || platform == AppPlatform.android;

/// Whether playback must stay alive through an OS media session.
///
/// Android and iOS suspend a backgrounded app, so a phone needs the
/// foreground service / background audio mode the media session starts;
/// desktop keeps playing without one.
bool supportsBackgroundAudio(AppPlatform platform) => switch (platform) {
  AppPlatform.android || AppPlatform.ios => true,
  _ => false,
};

/// Whether the host has a system share panel the app can hand a link to.
///
/// Android's chooser is the one this build wires up (the channel lives in
/// `MainActivity`); elsewhere the menus keep Copy link instead of offering a
/// panel that would only be a stub.
bool supportsShareSheet(AppPlatform platform) =>
    platform == AppPlatform.android;

/// Whether app-level messages go to the system's own toast on this host.
///
/// Android's bottom edge belongs to the navigation bar, the transport and the
/// system gesture pill, so news rides the system toast instead of a snackbar
/// there. A toast cannot carry a button, so a message with an action keeps
/// the bar (see `showAppMessage`). Small confirmations ("Link copied") keep
/// their snackbar everywhere: stopping the user for those is worse than the
/// bar.
bool messagesAsToasts(AppPlatform platform) => platform == AppPlatform.android;

/// Whether the audio backend applies the volume it is handed on a cubic
/// curve instead of a linear gain.
///
/// Linux and Windows play through `just_audio_media_kit`, i.e. mpv, whose
/// `volume` property is the cube of the amplitude — measured off the
/// command line: 50 % leaves −18 dB, 25 % leaves −36 dB, and every step
/// between fits `(volume/100)³`. Sending a linear fraction straight through
/// therefore made the app far quieter than the number said. The phones hand
/// their player a linear fraction, so only the desktop needs the inverse.
bool engineVolumeIsCubic(AppPlatform platform) => switch (platform) {
  AppPlatform.linux || AppPlatform.windows => true,
  _ => false,
};

/// The most positive boost (in dB above unity) the host's audio engine can
/// apply safely for loudness normalization.
///
/// - Desktop (Linux/Windows via mpv): `volume-max` is 130 on a cubic curve,
///   so `20 * log10(1.3^3) ≈ +6.8 dB`.
/// - Android: `just_audio`'s `AndroidLoudnessEnhancer` provides native
///   positive gain with AOSP's built-in peak-protection limiter; capped at
///   `+6.0 dB` to stay transparent without audible pumping.
/// - iOS / macOS / other: linear player stops at unity (`0.0 dB`).
double engineMaxBoostDb(AppPlatform platform) => switch (platform) {
  AppPlatform.linux || AppPlatform.windows => _mpvMaxBoostDb,
  AppPlatform.android => _androidMaxBoostDb,
  _ => 0.0,
};

/// The most a host's player can be asked for, as a percentage of full-scale
/// amplitude (`100` = unity).
int engineVolumeCeiling(AppPlatform platform) => switch (platform) {
  AppPlatform.linux || AppPlatform.windows => _mpvAmplitudeCeilingPercent,
  AppPlatform.android => _androidAmplitudeCeilingPercent,
  _ => 100,
};

/// mpv's default `volume-max` of 130, as an amplitude percentage
/// (`(130/100)^3 ≈ 2.197`) and in decibels (`20 * log10(2.197) ≈ 6.8 dB`).
const int _mpvAmplitudeCeilingPercent = 219;
const double _mpvMaxBoostDb = 6.8;

/// Android `LoudnessEnhancer` boost cap: `+6.0 dB` (`10^(6/20) ≈ 1.995`,
/// floored to `199%`).
const int _androidAmplitudeCeilingPercent = 199;
const double _androidMaxBoostDb = 6.0;
