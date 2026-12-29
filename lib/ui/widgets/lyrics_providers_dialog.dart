// The lyrics sheet: what every provider has for the song on screen, and the
// one the tab is showing. The chain picks on its own; a pick made here is for
// this song only, so the next track goes back to automatic.

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/innertube/lyrics.dart'
    show LyricsOffer, LyricsSource;
import 'package:nixietube/sys/haptics.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/state/app_state_provider.dart'
    show appStateProvider, lyricsUiProvider;
import 'package:nixietube/ui/widgets/haptic_dialog.dart';

/// Opens the providers sheet over [context], asking every provider what it
/// has for the current track as it opens.
Future<void> showLyricsProvidersDialog(
  BuildContext context, {
  required AppState state,
}) async {
  unawaited(state.collectLyricsOffers());
  await showHapticDialog<void>(
    context: context,
    builder: (_) => LyricsProvidersDialog(state: state),
  );
}

/// What each provider would give, and which one is on screen.
///
/// The rows fill in as the answers land: the sheet is usable while it is
/// still asking, and a provider that has answered is never asked again for
/// the same track.
class LyricsProvidersDialog extends ConsumerStatefulWidget {
  /// Creates the sheet over the app state that holds the answers and the
  /// current pick.
  const LyricsProvidersDialog({super.key, required this.state});

  /// The app state the offers and the picked provider are read from.
  final AppState state;

  @override
  ConsumerState<LyricsProvidersDialog> createState() =>
      _LyricsProvidersDialogState();
}

class _LyricsProvidersDialogState extends ConsumerState<LyricsProvidersDialog> {
  @override
  void initState() {
    super.initState();
    // After the frame, never from initState: collecting notifies the app,
    // and a notification that arrives while the dialog is being built marks
    // the state provider dirty mid-build. The framework refuses that, and
    // the page below it stops rebuilding for good — playing on, frozen on
    // the song it was showing.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(widget.state.collectLyricsOffers());
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // The offers and the pick live in their own value object, rebuilt only
    // when the chain changes: a progress tick does not rebuild the sheet.
    final ui = ref.watch(lyricsUiProvider);
    final state = ref.read(appStateProvider.notifier);
    final offers = ui.offers;
    final enabled = ui.providers;
    final automatic = ui.pinned == null;
    final auto = offers[ui.autoSource];

    return AlertDialog(
      contentPadding: const EdgeInsets.only(top: 20),
      content: SizedBox(
        width: 420,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxHeight: 540),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Lyrics for this song',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'What each service has for the track on screen. '
                      'Pick one to use it instead of the automatic '
                      'choice — the next song goes back to automatic.',
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  padding: EdgeInsets.zero,
                  children: [
                    _OfferRow(
                      title: 'Automatic',
                      subtitle: enabled.isEmpty
                          ? 'No provider is switched on.'
                          : auto?.label ?? 'Choosing…',
                      selected: automatic,
                      enabled: enabled.isNotEmpty,
                      onTap: state.useAutomaticLyrics,
                    ),
                    for (final source in LyricsSource.values)
                      _ProviderRow(
                        source: source,
                        enabled: enabled.contains(source),
                        selected: ui.pinned == source,
                        asking: ui.asking.contains(source),
                        offer: offers[source],
                        onChoose: () => state.useLyricsSource(source),
                        onToggle: (on) => state.setLyricsProviders(
                          on
                              ? [...enabled, source]
                              : [
                                  for (final s in enabled)
                                    if (s != source) s,
                                ],
                        ),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(
                  left: 16,
                  right: 16,
                  bottom: 8,
                ),
                child: Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: () => Navigator.of(context).maybePop(),
                    child: const Text('Done'),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The automatic row: the chain's own choice, which a pick overrides.
class _OfferRow extends StatelessWidget {
  const _OfferRow({
    required this.title,
    required this.subtitle,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  final String title;
  final String subtitle;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 16),
      leading: Icon(
        selected ? Icons.radio_button_checked : Icons.radio_button_unchecked,
        color: selected ? scheme.primary : scheme.onSurfaceVariant,
      ),
      title: Text(title),
      subtitle: Text(
        subtitle,
        style: TextStyle(color: scheme.onSurfaceVariant),
      ),
      enabled: enabled,
      selected: selected,
      onTap: enabled ? Haptics.selectThen(onTap) : null,
    );
  }
}

/// One provider: what it has, its switch, and a tap to use its answer.
class _ProviderRow extends StatelessWidget {
  const _ProviderRow({
    required this.source,
    required this.enabled,
    required this.selected,
    required this.asking,
    required this.offer,
    required this.onChoose,
    required this.onToggle,
  });

  final LyricsSource source;
  final bool enabled;
  final bool selected;
  final bool asking;
  final LyricsOffer? offer;
  final VoidCallback onChoose;
  final ValueChanged<bool> onToggle;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final offer = this.offer;
    final found = offer?.found ?? false;
    final subtitle = !enabled
        ? 'Switched off'
        : offer == null || asking
        ? 'Asking…'
        : offer.label;

    return ListTile(
      contentPadding: const EdgeInsets.only(left: 16, right: 8),
      leading: Icon(
        selected ? Icons.radio_button_checked : Icons.radio_button_unchecked,
        color: selected
            ? scheme.primary
            : scheme.onSurfaceVariant.withValues(alpha: 0.5),
      ),
      title: Text(
        source.label,
        style: TextStyle(
          color: enabled ? scheme.onSurface : scheme.onSurfaceVariant,
        ),
      ),
      subtitle: Text(
        subtitle,
        style: TextStyle(color: scheme.onSurfaceVariant),
      ),
      selected: selected,
      enabled: enabled && found,
      onTap: enabled && found ? Haptics.selectThen(onChoose) : null,
      trailing: Semantics(
        toggled: enabled,
        label: '${source.label} lyrics',
        child: Switch(
          value: enabled,
          onChanged: Haptics.toggleThen(onToggle),
        ),
      ),
    );
  }
}
