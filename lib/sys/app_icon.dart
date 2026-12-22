// Launcher icon that follows the phone's accent colour.
//
// Android cannot repaint a launcher icon at runtime: an icon is a compiled
// resource, and the launcher draws what the package declares. What a package
// *can* do is declare several launcher entries — one `activity-alias` per
// icon, each with its own icon — and enable exactly one. So the app ships
// eight hue buckets of its mark, reads the platform accent the system
// already exposes for Material You, and turns the closest bucket on.
//
// Nothing here works on desktop (the channel is Android-only, and the
// switch returns before asking it there). A phone without dynamic colour,
// or the frames before its accent arrives, uses the YouTube-red bucket.

import 'dart:async';

import 'package:flutter/painting.dart' show Color, HSVColor;
import 'package:flutter/services.dart';

import 'package:nixietube/sys/log.dart';
import 'package:nixietube/sys/platform_features.dart'
    show currentPlatform, supportsLauncherIconSwitch;

const _log = TaggedLog('icon');

/// The channel `MainActivity.kt` exposes for the alias switch.
const _channel = MethodChannel('nixietube/app_icon');

/// How many hue buckets the manifest declares, 45° apart.
const appIconBuckets = 8;

/// The hue circle the buckets are spaced around, in degrees.
const _degreesInCircle = 360;

/// The launcher entry for [bucket] (0…[appIconBuckets] - 1).
String appIconAliasFor(int bucket) => 'IconHue$bucket';

/// The icon installed before an accent is known, and the fallback when the
/// phone has no dynamic colour. Bucket zero is the app's YouTube-red mark.
const defaultAppIconAlias = 'IconHue0';

/// The bucket whose colour is closest to [hue] (degrees).
///
/// Buckets start at red and step 45°, so this is the same as rounding.
int appIconBucketFor(double hue) {
  final normalised = hue % _degreesInCircle;

  return (normalised / (_degreesInCircle / appIconBuckets)).round() %
      appIconBuckets;
}

/// The alias last applied in this run, so a rebuild does not re-send it.
String? _applied;

/// Shows the icon bucket closest to [accent] on the launcher, or the red
/// default when [accent] is null.
///
/// Best effort: only Android has the channel, and a refused switch leaves
/// whatever icon the launcher already shows. Another host is not asked
/// at all — the theme rebuilds on every accent change, and each call
/// there would only have come back as a missing plugin.
Future<void> syncLauncherIcon(Color? accent) async {
  if (!supportsLauncherIconSwitch(currentPlatform())) return;
  final alias = accent == null
      ? defaultAppIconAlias
      : appIconAliasFor(appIconBucketFor(HSVColor.fromColor(accent).hue));
  if (alias == _applied) return;
  // Set before the await: two builds in one frame must not both switch.
  final previous = _applied;
  _applied = alias;
  try {
    await _channel.invokeMethod<String>('setIcon', {'alias': alias});
    _log.d('launcher icon $alias');
  } on MissingPluginException {
    // Not Android: the icon is whatever the platform builds ship.
  } on Object catch (error) {
    _applied = previous;
    _log.d('launcher icon switch failed: $error');
  }
}
