// Sleep timer controls: the moon button and the sheet it opens. Shared by
// the player bar's fullscreen layout and the Now Playing title menu, so the
// two never offer different choices.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:m3e_core/m3e_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/player/player_state.dart';
import 'package:nixietube/ui/state/app_state_provider.dart';
import 'package:nixietube/ui/state/player_providers.dart'
    show playerStateProvider;
import 'package:nixietube/ui/widgets/haptic_dialog.dart';

/// Moon button opening the sleep timer sheet.
///
/// Static indicator only (active colour) — the live remaining time lives in
/// the title menu's label, so no ticking timers exist anywhere in this UI.
class SleepTimerButton extends ConsumerWidget {
  /// Creates the button; the current sleep timer mode comes from the
  /// app state above.
  const SleepTimerButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(
      playerStateProvider.select((s) => s.sleepTimerMode),
    );
    final scheme = Theme.of(context).colorScheme;
    final active = mode != SleepTimerMode.off;

    return IconButton(
      icon: Icon(active ? Icons.bedtime_rounded : Icons.bedtime_outlined),
      tooltip: active ? 'Sleep timer on' : 'Sleep timer',
      color: active ? scheme.primary : scheme.onSurface,
      onPressed: () => showSleepTimerSheet(context),
    );
  }
}

/// Sleep timer option sheet. The caller applies the choice, so the dialog
/// stays free of player wiring.
enum _SleepChoice { off, m15, m30, m45, m60, endOfTrack, endOfQueue }

/// Shows the sleep timer choices and applies the picked one to the player.
///
/// The future completes when the sheet closes, whether or not a timer was
/// set, so a caller can await the decision.
Future<void> showSleepTimerSheet(BuildContext context) async {
  final appState = ProviderScope.containerOf(context, listen: false).read(
    appStateProvider.notifier,
  );
  final mode = appState.playerState.sleepTimerMode;
  String label(_SleepChoice c) => switch (c) {
    _SleepChoice.off => 'Cancel timer',
    _SleepChoice.m15 => 'In 15 minutes',
    _SleepChoice.m30 => 'In 30 minutes',
    _SleepChoice.m45 => 'In 45 minutes',
    _SleepChoice.m60 => 'In 1 hour',
    _SleepChoice.endOfTrack => 'End of track',
    _SleepChoice.endOfQueue => 'End of queue',
  };
  final choices = [
    if (mode != SleepTimerMode.off) _SleepChoice.off,
    _SleepChoice.m15,
    _SleepChoice.m30,
    _SleepChoice.m45,
    _SleepChoice.m60,
    _SleepChoice.endOfTrack,
    _SleepChoice.endOfQueue,
  ];
  final choice = await showHapticDialog<_SleepChoice>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('Sleep timer'),
      // Scrollable: seven choices plus the title need ~380dp, and a short
      // window (a phone in landscape) painted the last ones below the
      // dialog's own box, where a tap hit the barrier instead.
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final c in choices)
              M3ETextButton(
                onPressed: () => Navigator.of(context).pop(c),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(label(c)),
                ),
              ),
          ],
        ),
      ),
    ),
  );
  if (choice == null || !context.mounted) return;
  final player = ProviderScope.containerOf(context, listen: false)
      .read(
        appStateProvider.notifier,
      )
      .player;
  switch (choice) {
    case _SleepChoice.off:
      player.cancelSleepTimer();
    case _SleepChoice.m15:
      player.setSleepTimerDuration(const Duration(minutes: 15));
    case _SleepChoice.m30:
      player.setSleepTimerDuration(const Duration(minutes: 30));
    case _SleepChoice.m45:
      player.setSleepTimerDuration(const Duration(minutes: 45));
    case _SleepChoice.m60:
      player.setSleepTimerDuration(const Duration(hours: 1));
    case _SleepChoice.endOfTrack:
      player.setSleepTimerEndOfTrack();
    case _SleepChoice.endOfQueue:
      player.setSleepTimerEndOfQueue();
  }
}
