// The system share panel, for handing a link to another app.
//
// Only Android's chooser is wired up: the channel lives in MainActivity and
// sends a plain-text intent. Everywhere else this answers false without
// asking, and the menus fall back to the clipboard — which is why the call
// reports whether the panel opened instead of throwing.

import 'package:flutter/services.dart';

import 'package:nixietube/sys/log.dart';
import 'package:nixietube/sys/platform_features.dart';

const _log = TaggedLog('share');

/// The channel `MainActivity.kt` exposes for the chooser.
const _channel = MethodChannel('nixietube/share');

/// Opens the system share panel with [text], under [subject] where the panel
/// shows a title. Answers false when the host has no panel or refused, so the
/// caller can copy the link instead.
Future<bool> openSharePanel(String text, {String? subject}) async {
  if (!supportsShareSheet(currentPlatform())) return false;
  try {
    final opened = await _channel.invokeMethod<bool>('share', {
      'text': text,
      'subject': ?subject,
    });

    return opened ?? false;
  } on MissingPluginException {
    // A build without the channel: there is no panel to open.
    return false;
  } on PlatformException catch (error) {
    _log.d('share panel: ${error.message}');

    return false;
  }
}
