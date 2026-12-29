// One message bar for the whole app: the controller behind the shell's
// suspended snackbar, and the clock that decides when it leaves.
//
// A message replaces the one on screen rather than queueing behind it — the
// bar is a spring that settles, not a stack of notices — and it leaves on its
// timer, its action, or its close button.

import 'dart:async';

import 'package:flutter/foundation.dart' show VoidCallback, immutable;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:nixietube/sys/haptics.dart';

/// The state of the message bar: the message on screen (or still leaving)
/// and whether the spring has it up. A small immutable value so the
/// provider can be watched — the host rebuilds when this changes, instead
/// of a `ChangeNotifier` that a `Provider` holding one instance would
/// never rebuild on.
@immutable
class AppMessageState {
  /// Creates a bar state: [message] shown (or leaving), [visible] whether
  /// the spring has it up.
  const AppMessageState(this.message, {this.visible = true});

  /// The message shown, or null when the bar is down.
  final AppMessage? message;

  /// Whether the bar is up; false while the spring carries it away.
  final bool visible;
}

/// The shell's message controller as a Riverpod notifier. `bootstrap`
/// overrides it with the controller the shell owns, so the host and
/// `showAppMessage` share one object and its lifetime. It is a notifier
/// (not a `Provider` holding a stable `ChangeNotifier`) so a new message
/// or a dismissal is a state change the host watches.
final appMessagesProvider = NotifierProvider<AppMessages, AppMessageState>(
  _ThrowingMessages.new,
);

/// The default: reading the provider without an override is a programming
/// error, surfaced as the same message the old provider threw.
class _ThrowingMessages extends AppMessages {
  @override
  AppMessageState build() => throw UnimplementedError(
    'appMessagesProvider must be overridden with the app AppMessages',
  );
}

/// How long a message rests before leaving on its own.
const _messageDuration = Duration(seconds: 4);

/// How long the spring gets to carry the bar away before the host unmounts
/// it. Long enough for the bar to be gone; short enough to free the slot.
const _leaveDuration = Duration(milliseconds: 500);

/// How a message should feel when it arrives.
enum AppMessageKind {
  /// A neutral notice with no success or failure to report.
  neutral,

  /// A confirmation that the action succeeded.
  success,

  /// A failure or refusal.
  failure,
}

/// One message the shell shows: the line, and the action it offers where
/// there is one.
class AppMessage {
  /// Creates a message; [actionLabel] adds the action button and [onAction]
  /// runs after the bar is dismissed.
  const AppMessage(
    this.text, {
    this.actionLabel,
    this.onAction,
    this.kind = AppMessageKind.neutral,
  });

  /// What the bar says.
  final String text;

  /// The action's label, or null for a message with nothing to press.
  final String? actionLabel;

  /// What the action does, once the bar is on its way out.
  final VoidCallback? onAction;

  /// How the message should feel when it arrives.
  final AppMessageKind kind;
}

/// Plays the arrival haptic for [kind].
void announceAppMessage(AppMessageKind kind) {
  switch (kind) {
    case AppMessageKind.neutral:
      Haptics.subtle();
    case AppMessageKind.success:
      Haptics.confirm();
    case AppMessageKind.failure:
      Haptics.reject();
  }
}

/// The shell's message state, provided above it and read by the host and the
/// callers of `showAppMessage`.
class AppMessages extends Notifier<AppMessageState> {
  Timer? _timer;
  Timer? _leave;

  @override
  AppMessageState build() {
    ref.onDispose(() {
      _timer?.cancel();
      _leave?.cancel();
    });

    return const AppMessageState(null, visible: false);
  }

  /// Shows [message], replacing whatever was there.
  void show(AppMessage message) {
    // The bar is the app's own toast: announce its arrival.
    announceAppMessage(message.kind);
    _timer?.cancel();
    _leave?.cancel();
    state = AppMessageState(message);
    _timer = Timer(_messageDuration, dismiss);
  }

  /// Starts the bar's way out: the spring plays, then the host drops it.
  void dismiss() {
    _timer?.cancel();
    final current = state;
    if (current.message == null || !current.visible) return;
    state = AppMessageState(current.message, visible: false);
    _leave?.cancel();
    _leave = Timer(_leaveDuration, () {
      if (!ref.mounted) return;
      final now = state;
      if (now.message == null || now.visible) return;
      state = const AppMessageState(null);
    });
  }

  /// Runs the message's action, then dismisses.
  void runAction() {
    final action = state.message?.onAction;
    dismiss();
    action?.call();
  }
}
