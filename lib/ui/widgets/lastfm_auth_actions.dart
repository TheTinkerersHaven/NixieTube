// The Last.fm sign-in panel: connect, confirm, or reopen.
//
// Shared by the settings card and the first-run setup, so the account
// can be connected from either place. The panel owns the flow state
// (the pending token, the in-flight flag and the failure notice), so
// both screens stay free of duplicated bookkeeping.

import 'dart:async' show unawaited;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:m3e_core/m3e_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/sys/haptics.dart';
import 'package:nixietube/ui/state/app_state_provider.dart';
import 'package:nixietube/ui/state/service_providers.dart';

/// The Last.fm sign-in actions, including the failure notice.
class LastFmAuthActions extends ConsumerStatefulWidget {
  /// Creates the sign-in actions, which read the service and the app state
  /// from the widgets above them.
  const LastFmAuthActions({super.key});

  @override
  ConsumerState<LastFmAuthActions> createState() => _LastFmAuthActionsState();
}

class _LastFmAuthActionsState extends ConsumerState<LastFmAuthActions> {
  bool _busy = false;
  bool _failed = false;
  String? _token;

  /// Asks Last.fm for a token and opens the approval page.
  Future<void> _requestToken() async {
    setState(() {
      _failed = false;
      _busy = true;
    });
    final lastfm = ref.read(lastfmServiceProvider);
    final app = ref.read(appStateProvider.notifier);
    final fresh = await lastfm.requestToken();
    if (!mounted) return;
    if (fresh == null) {
      setState(() => _failed = true);
    } else {
      setState(() => _token = fresh);
      await app.openUrl(lastfm.authorizeUrl(fresh));
    }
    if (mounted) setState(() => _busy = false);
  }

  /// Reopens the browser at the token's approval page.
  void _reopenBrowser(String token) {
    final lastfm = ref.read(lastfmServiceProvider);
    final app = ref.read(appStateProvider.notifier);
    unawaited(app.openUrl(lastfm.authorizeUrl(token)));
  }

  /// Confirms the token the user approved in the browser.
  Future<void> _complete(String token) async {
    setState(() {
      _failed = false;
      _busy = true;
    });
    final lastfm = ref.read(lastfmServiceProvider);
    final ok = await lastfm.completeAuth(token);
    if (!mounted) return;
    if (ok) {
      setState(() => _token = null);
    } else {
      setState(() => _failed = true);
    }
    setState(() => _busy = false);
  }

  /// The actions shown while a token waits for the browser approval.
  Widget _approvalActions(BuildContext context, String token) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Approve NixieTube in the browser tab, then continue here.',
          style: Theme.of(context).textTheme.bodySmall
              ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            M3EFilledButton(
              onPressed: _busy ? null : Haptics.tapThen(() => _complete(token)),
              child: Text(_busy ? 'Verifying…' : "I've authorized it"),
            ),
            // The token is short-lived: if it expired before the
            // approval, a fresh one is the way forward — without
            // leaving the settings.
            M3ETextButton(
              onPressed: _busy ? null : Haptics.tapThen(_requestToken),
              child: const Text('Get a new token'),
            ),
            M3ETextButton(
              onPressed: Haptics.tapThen(() => _reopenBrowser(token)),
              child: const Text('Reopen browser'),
            ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // The token outlives this build, so read it once: the approval
    // actions only exist while it is present.
    final token = _token;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_failed) ...[
          Text(
            'Sign-in failed or was denied. Check the key/secret and try '
            'again.',
            style: TextStyle(color: scheme.error),
          ),
          const SizedBox(height: 8),
        ],
        if (token == null)
          M3EFilledButton(
            onPressed: _busy ? null : Haptics.tapThen(_requestToken),
            child: Text(_busy ? 'Requesting…' : 'Connect with last.fm'),
          )
        else
          _approvalActions(context, token),
      ],
    );
  }
}
