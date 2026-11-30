// Launcher icon that follows the phone's accent colour.
//
// Android cannot repaint a launcher icon at runtime: an icon is a compiled
// resource, and the launcher draws what the package declares. What a package
// *can* do is declare several launcher entries — one `activity-alias` per
// icon, each with its own icon — and enable exactly one. So the app ships
// eight hue buckets of its mark, reads the platform accent the system
// already exposes for Material You, and turns the closest bucket on.
//
// Nothing here works on desktop (the channel is Android-only), and the
// switch is a no-op on a phone without dynamic colour: the neutral icon
// stays.

import 'dart:async';

import 'package:flutter/painting.dart' show Color, HSVColor;
import 'package:flutter/services.dart';

import 'log.dart';

const _log = TaggedLog('icon');

/// The channel `MainActivity.kt` exposes for the alias switch.
const _channel = MethodChannel('nixietube/app_icon');

/// How many hue buckets the manifest declares, 45° apart.
const appIconBuckets = 8;

/// The launcher entry for [bucket] (0…[appIconBuckets] - 1).
String appIconAliasFor(int bucket) => 'IconHue$bucket';

/// The bucket whose colour is closest to [hue] (degrees).
///
/// Buckets start at red and step 45°, so this is the same as rounding.
int appIconBucketFor(double hue) {
  final normalised = hue % 360;
  return (normalised / (360 / appIconBuckets)).round() % appIconBuckets;
}

/// The alias last applied in this run, so a rebuild does not re-send it.
String? _applied;

/// Shows the icon bucket closest to [accent] on the launcher.
///
/// Best effort: a platform without the channel (desktop, tests) and a
/// refused switch leave whatever icon the launcher already shows.
Future<void> syncLauncherIcon(Color? accent) async {
  final alias = accent == null
      ? null
      : appIconAliasFor(appIconBucketFor(HSVColor.fromColor(accent).hue));
  if (alias == null || alias == _applied) return;
  // Set before the await: two builds in one frame must not both switch.
  final previous = _applied;
  _applied = alias;
  try {
    await _channel.invokeMethod<String>('setIcon', {'alias': alias});
    _log.d('launcher icon $alias');
  } on MissingPluginException {
    // Not Android: the icon is whatever the platform builds ship.
  } catch (error) {
    _applied = previous;
    _log.d('launcher icon switch failed: $error');
  }
}
