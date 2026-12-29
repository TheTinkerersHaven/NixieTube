// Haptics for the app's own controls and m3e_core's drag trackers.
//
// Android's guidance is to use the action-oriented HapticFeedbackConstants
// through View.performHapticFeedback: the platform tunes them to the device,
// falls back when an effect is unsupported, and honours the system touch
// feedback setting (and needs no VIBRATE permission). MainActivity maps the
// app's semantic verbs below onto those constants with the API-level guards
// each one needs. Other hosts fall back to Flutter's HapticFeedback, where a
// host without a vibrator treats the call as a no-op.
//
// m3e_core's own engine drives its sliders and trackers through the
// `m3e_haptics/haptics` channel; MainActivity intercepts that channel too so
// drag texture becomes SEGMENT_FREQUENT_TICK and detent ticks become
// SEGMENT_TICK instead of the plugin's raw Vibrator composition, which would
// ignore the user's touch-feedback setting. The tracker still runs because
// its timing and thresholds are what make the drag ticks feel right.

import 'dart:async' show unawaited;

import 'package:flutter/foundation.dart'
    show
        TargetPlatform,
        ValueChanged,
        VoidCallback,
        defaultTargetPlatform,
        kIsWeb;
import 'package:flutter/services.dart'
    show HapticFeedback, OptionalMethodChannel, PlatformException;

// m3e_core does not export its haptics library from the package entry
// point; this is the single place the app reaches into `src/`.
// ignore: implementation_imports
import 'package:m3e_core/src/haptics/m3e_haptics.dart';

// Re-exported so widgets can configure m3e sliders and swipe trackers
// without importing the `src/` path themselves.
export 'package:m3e_core/src/haptics/m3e_haptics.dart'
    show
        M3EHapticConfig,
        M3EHapticFeedback,
        M3EHapticListener,
        M3EHapticTracker;

/// The app-wide haptics gate and its semantic feedback events.
///
/// [enabled] mirrors `SysConfig.haptics` (`ui.haptics`) and is refreshed by
/// `AppState.refreshConfig()`; switched off, every call and every drag
/// tracker here stays silent.
abstract final class Haptics {
  /// Whether haptics are switched on (Settings → Accessibility → Haptics).
  static bool enabled = true;

  /// Drag configuration for continuous controls (seek, volume, swipe
  /// texture): drag texture ticks, no bookend clicks because the control's
  /// own gesture verbs own thresholds and release.
  ///
  /// Pass this as `M3ESliderDecoration.hapticConfig` alongside
  /// [dragFeedback]; without it m3e's continuous preset fires bookend
  /// clicks at both range ends.
  static const M3EHapticConfig continuousDrag = M3EHapticConfig(
    vibrateOnLowerBookend: false,
    vibrateOnUpperBookend: false,
  );

  /// Drag configuration for discrete controls (a stepped slider): one
  /// `tickCrossing` per detent, no continuous drag texture and no bookends.
  ///
  /// Pass this alongside [dragFeedback] on a slider with `divisions`.
  static const M3EHapticConfig discreteDrag = M3EHapticConfig(
    enableContinuousDrag: false,
    vibrateOnLowerBookend: false,
    vibrateOnUpperBookend: false,
  );

  /// Channel handled by MainActivity's bridge for Android's
  /// HapticFeedbackConstants.
  static const OptionalMethodChannel _channel = OptionalMethodChannel(
    'nixietube/haptics',
  );

  /// The m3e tracker's gate for drag ticks (sliders, seek bars and swipe
  /// texture): light while haptics are on, none when off.
  ///
  /// The emitted types (`dragTexture` while dragging, `tickCrossing` for a
  /// discrete detent) are mapped by the Android bridge to
  /// SEGMENT_FREQUENT_TICK and SEGMENT_TICK.
  static M3EHapticFeedback get dragFeedback =>
      enabled ? M3EHapticFeedback.light : M3EHapticFeedback.none;

  /// A plain button, icon button, card, row, link, menu action, back/scroll
  /// control or transport action: `VIRTUAL_KEY` on Android.
  static void tap() => _perform('tap');

  /// Switching a two-state control into [on] or off: `TOGGLE_ON` /
  /// `TOGGLE_OFF` on Android 14+, `VIRTUAL_KEY` below that.
  static void toggle(bool on) => _perform(on ? 'toggleOn' : 'toggleOff');

  /// Switching between discrete choices — a tab, segment, navigation
  /// destination, option row, sort order or suggestion: `SEGMENT_TICK` on
  /// Android 14+, `CLOCK_TICK` below that.
  static void select() => _perform('select');

  /// A tick from a dense control such as a continuous slider or drag
  /// texture: `SEGMENT_FREQUENT_TICK` on Android 14+, `CLOCK_TICK` below.
  static void frequentTick() => _perform('frequentTick');

  /// A long press: `LONG_PRESS` on Android, `vibrate` elsewhere.
  static void longPress() => _perform('longPress');

  /// Opening a context menu (right click or long-press menu equivalent):
  /// `CONTEXT_CLICK` on Android, `mediumImpact` elsewhere.
  static void contextClick() => _perform('contextClick');

  /// The finger lands for a drag or swipe gesture: `GESTURE_START` on
  /// Android 11+, `VIRTUAL_KEY` below.
  static void gestureStart() => _perform('gestureStart');

  /// The gesture finishes: `GESTURE_END` on Android 11+, the key-release
  /// fallback on Android 8.1–10, `VIRTUAL_KEY` below.
  static void gestureEnd() => _perform('gestureEnd');

  /// A swipe or drag crosses the threshold where releasing commits its
  /// action: `GESTURE_THRESHOLD_ACTIVATE` on Android 14+, `CLOCK_TICK`
  /// below.
  static void thresholdActivate() => _perform('thresholdActivate');

  /// The gesture crosses back under that threshold: `GESTURE_THRESHOLD_DEACTIVATE`
  /// on Android 14+, `CLOCK_TICK` below.
  static void thresholdDeactivate() => _perform('thresholdDeactivate');

  /// Picking up a list item to reorder it: `DRAG_START` on Android 14+,
  /// `GESTURE_START` on Android 11–13, `LONG_PRESS` below.
  static void dragStart() => _perform('dragStart');

  /// A user interaction completed successfully: `CONFIRM` on Android 11+,
  /// `VIRTUAL_KEY` below.
  static void confirm() => _perform('confirm');

  /// A user interaction failed or was rejected: `REJECT` on Android 11+,
  /// `LONG_PRESS` below.
  static void reject() => _perform('reject');

  /// A subtle state transition — a dialog or sheet arriving or leaving, or a
  /// neutral message landing: `CLOCK_TICK` on Android.
  static void subtle() => _perform('subtle');

  /// [callback] with a [tap] fired first; null stays null so a disabled
  /// control stays disabled.
  static VoidCallback? tapThen(VoidCallback? callback) => _wrap(callback, tap);

  /// [callback] with a [select] fired first; null stays null.
  static VoidCallback? selectThen(VoidCallback? callback) =>
      _wrap(callback, select);

  /// [callback] with a [confirm] fired first; null stays null.
  static VoidCallback? confirmThen(VoidCallback? callback) =>
      _wrap(callback, confirm);

  /// [callback] with a [reject] fired first; null stays null.
  static VoidCallback? rejectThen(VoidCallback? callback) =>
      _wrap(callback, reject);

  /// [callback] with a [longPress] fired first; null stays null.
  static VoidCallback? longPressThen(VoidCallback? callback) =>
      _wrap(callback, longPress);

  /// [callback] with a [select] fired first, for a segmented control whose
  /// selection may be null (tapping the active segment keeps it); null stays
  /// null.
  static ValueChanged<int?>? selectIndexThen(ValueChanged<int?>? callback) {
    if (callback == null) return null;

    return (index) {
      select();
      callback(index);
    };
  }

  /// [callback] with a [toggle] fired first, for a control that reports a
  /// nullable bool; null stays null.
  static ValueChanged<bool?>? toggleNullableThen(
    ValueChanged<bool?>? callback,
  ) {
    if (callback == null) return null;

    return (on) {
      toggle(on ?? false);
      callback(on);
    };
  }

  /// [callback] with a [contextClick] fired first; null stays null.
  static VoidCallback? contextClickThen(VoidCallback? callback) =>
      _wrap(callback, contextClick);

  /// [callback] with a [toggle] fired first, using the state the control is
  /// moving to; null stays null.
  static ValueChanged<bool>? toggleThen(ValueChanged<bool>? callback) {
    if (callback == null) return null;

    return (on) {
      toggle(on);
      callback(on);
    };
  }

  static VoidCallback? _wrap(VoidCallback? callback, void Function() haptic) {
    if (callback == null) return null;

    return () {
      haptic();
      callback();
    };
  }

  static void _perform(String effect) {
    if (!enabled) return;
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      unawaited(_performAndroid(effect));
    } else {
      _fallback(effect);
    }
  }

  static Future<void> _performAndroid(String effect) async {
    try {
      await _channel.invokeMethod<void>('perform', effect);
    } on PlatformException {
      _fallback(effect);
    }
  }

  static void _fallback(String effect) {
    final Future<void> feedback = switch (effect) {
      'tap' ||
      'gestureStart' ||
      'gestureEnd' ||
      'thresholdDeactivate' => HapticFeedback.lightImpact(),
      'select' ||
      'frequentTick' ||
      'toggleOn' ||
      'toggleOff' ||
      'subtle' => HapticFeedback.selectionClick(),
      'longPress' => HapticFeedback.vibrate(),
      'contextClick' ||
      'thresholdActivate' ||
      'dragStart' => HapticFeedback.mediumImpact(),
      'confirm' => HapticFeedback.successNotification(),
      'reject' => HapticFeedback.errorNotification(),
      _ => HapticFeedback.selectionClick(),
    };
    unawaited(_silence(feedback));
  }

  static Future<void> _silence(Future<void> future) async {
    try {
      await future;
    } on PlatformException {
      // A host with no platform haptic implementation simply stays silent.
    }
  }
}
