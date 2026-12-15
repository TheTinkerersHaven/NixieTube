// The system's own toast, for hosts that have one.
//
// Android toasts are fire-and-forget little banners the system draws over
// whatever is on screen: no layout, no action button, nothing to dismiss.
// That is exactly what app news wants there — the bottom edge already
// carries the navigation bar, the transport and the gesture pill. The
// channel lives in MainActivity; every other host answers false and the
// caller falls back to its own bar.

import 'package:flutter/services.dart';

import 'package:nixietube/sys/log.dart';
import 'package:nixietube/sys/platform_features.dart';

const _log = TaggedLog('toast');

/// The channel `MainActivity.kt` exposes for the system toast.
const _channel = MethodChannel('nixietube/toast');

/// Shows [message] in the system's own toast. Answers false when the host
/// has none or refused, so the caller can use its own bar instead.
Future<bool> showSystemToast(String message) async {
  if (!messagesAsToasts(currentPlatform())) return false;
  try {
    final shown = await _channel.invokeMethod<bool>('show', {'text': message});

    return shown ?? false;
  } on MissingPluginException {
    // A build without the channel: there is no system toast to ask.
    return false;
  } on PlatformException catch (error) {
    _log.d('system toast: ${error.message}');

    return false;
  }
}
