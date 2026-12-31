// Application shell: navigation rail, the navigator that holds the
// screens, mini player bar, Now Playing overlay, and playlist dialog.

import 'dart:async' show unawaited;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:m3e_core/m3e_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/sys/haptics.dart';
import 'package:nixietube/ui/app_shell_desktop.dart';
import 'package:nixietube/ui/app_shell_mobile.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/navigation.dart';
import 'package:nixietube/ui/screens/now_playing_screen.dart';
import 'package:nixietube/ui/screens/onboarding_screen.dart';
import 'package:nixietube/ui/state/app_messages.dart';
import 'package:nixietube/ui/state/app_state_provider.dart';
import 'package:nixietube/ui/state/navigation_providers.dart';
import 'package:nixietube/ui/state/player_providers.dart'
    show playerStateProvider;
import 'package:nixietube/ui/theme.dart';
import 'package:nixietube/ui/widgets/app_message.dart' show reportAppMessage;
import 'package:nixietube/ui/widgets/app_message_host.dart';
import 'package:nixietube/ui/widgets/haptic_dialog.dart';
import 'package:nixietube/ui/widgets/player_bar.dart';
import 'package:nixietube/ui/widgets/playlist_dialog.dart';
import 'package:nixietube/ui/widgets/track_menu_scope.dart';

/// Single-window shell with rail navigation and overlays.
class AppShell extends ConsumerStatefulWidget {
  /// Builds the shell: the rail, the tab body and the overlays that sit over
  /// both.
  const AppShell({super.key});

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell> {
  /// The shell's navigator. The system back press is forwarded to it, and
  /// each page in it is a real route, so the platform's predictive-back
  /// gesture can drive a pop itself.
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();

  /// What a back press does, in the order the user sees it: close what
  /// covers the page, then step back a page, then leave the app.
  void _handleBack() {
    // The keyboard is a layer of its own, as it is on Android: while a
    // field holds it, the press only puts it away and the step the user
    // aimed at (a page, or leaving) stays for the next press.
    if (_dismissKeyboard()) return;
    final state = ref.read(appStateProvider.notifier);
    if (state.lyricsFull) {
      state.collapseLyrics();

      return;
    }
    if (state.nowOpen) {
      state.closeNow();

      return;
    }
    final navigator = _navigatorKey.currentState;
    if (navigator != null && navigator.canPop()) {
      // maybePop, not pop: the page may consume it (a settings category
      // returns to the index instead of leaving Settings).
      navigator.maybePop();

      return;
    }
    unawaited(SystemNavigator.pop());
  }

  @override
  Widget build(BuildContext context) {
    // The first-run setup takes over the window until it is done: no
    // rail, no player bar, just the setup.
    if (ref.watch(appShellStateProvider.select((s) => s.needsOnboarding))) {
      return const OnboardingScreen();
    }
    final compact = isCompactLayout(context);
    // The stack is watched as one value: a tick or a library refresh does
    // not move the rail or the page.
    final nav = ref.watch(navigationProvider);
    final screen = nav.screen;
    // On phones the bar keeps the section the pushed screen belongs to
    // highlighted; on desktop a pushed screen leaves the rail unselected.
    final navIndex = compact
        ? _mobileNavIndex(screen, nav.parentScreen)
        : _navIndex(screen);
    final body = _ScreenWithBanners(navigatorKey: _navigatorKey);
    final shell = compact
        ? AppShellMobile(body: body, navIndex: navIndex, onNavTap: _onNavTap)
        : AppShellDesktop(body: body, navIndex: navIndex, onNavTap: _onNavTap);
    // Desktop draws the player bar once, at the top of the window's stack:
    // the pages and the Now Playing overlay pass behind it, and it is never
    // unmounted — entering the player only switches its layout. On phones
    // the bar belongs to the shell's column, above the navigation bar.
    final window = Stack(
      children: [
        shell,
        _NowPlayingOverlay(),
        const _DialogWatcher(),
        const _ErrorWatcher(),
        // The message bar rises from behind the player bar on a wide window,
        // so it is mounted before the bar that paints over its first pixels.
        const AppMessageHost(),
        // Pinned to the bottom edge, above everything else.
        if (!compact)
          const Positioned(left: 0, right: 0, bottom: 0, child: PlayerBar()),
        // Root-overlay anchor at window origin (0, 0) so right-click and
        // overflow menus opened inside nested navigators land at the cursor.
        const TrackMenuRootAnchor(),
      ],
    );

    return PopScope(
      // The shell owns the platform's back press, because the screens
      // below live in a nested navigator the system cannot address. It
      // closes a covering overlay, steps the navigator back a page, and
      // leaves the app only when both are exhausted. The *gesture*
      // never reaches here: the Android predictive-back transition on
      // the top page drives that pop, preview included.
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        _handleBack();
      },
      child: Focus(
        autofocus: true,
        onKeyEvent: (node, event) {
          if (event is KeyDownEvent &&
              event.logicalKey == LogicalKeyboardKey.escape) {
            final state = ref.read(appStateProvider.notifier);
            if (state.lyricsFull) {
              state.collapseLyrics();

              return KeyEventResult.handled;
            }
          }
          if (event is KeyDownEvent &&
              event.logicalKey == LogicalKeyboardKey.space) {
            final focused = FocusManager.instance.primaryFocus;
            final editing = focused != null && _isTextField(focused);
            if (!editing) {
              final state = ref.read(appStateProvider.notifier);
              if (state.playerState.current != null) {
                state.player.togglePlayPause();

                return KeyEventResult.handled;
              }
            }
          }

          return KeyEventResult.ignored;
        },
        child: window,
      ),
    );
  }
}

/// Whether [node] is a text field's focus node, i.e. the platform
/// keyboard is up for it and typing keys belong to it.
bool _isTextField(FocusNode node) =>
    node.context?.findAncestorWidgetOfExactType<EditableText>() != null;

/// Puts the platform keyboard away when a text field holds it, and says
/// whether it did. A field that something covers is only hidden, never
/// unmounted, so it keeps its IME connection: it has to give up focus,
/// not just be asked to stop showing the keyboard.
bool _dismissKeyboard() {
  final focused = FocusManager.instance.primaryFocus;
  if (focused == null || !_isTextField(focused)) return false;
  focused.unfocus();

  return true;
}

int? _navIndex(Screen screen) {
  switch (screen) {
    case Screen.home:
    case Screen.detail:
      return 0;
    case Screen.search:
      return 1;
    case Screen.library:
      return 2;
    case Screen.settings:
      return null;
  }
}

/// Mobile bar selection: a pushed screen keeps the destination it was
/// opened from highlighted, so Settings under the library and a detail
/// page under Search never leave the bar on the wrong tab.
int _mobileNavIndex(Screen screen, Screen? parent) {
  switch (screen) {
    case Screen.home:
      return 0;
    case Screen.search:
      return 1;
    case Screen.library:
      return 2;
    case Screen.detail:
    case Screen.settings:
      return switch (parent) {
        Screen.search => 1,
        Screen.library => 2,
        _ => 0,
      };
  }
}

void _onNavTap(BuildContext context, int index) {
  Haptics.select();
  final state = ProviderScope.containerOf(context, listen: false).read(
    appStateProvider.notifier,
  );
  switch (index) {
    case 0:
      state.go(Screen.home);
    case 1:
      state.go(Screen.search);
    case 2:
      // A playlist opened from here is a page of its own, so the tab is
      // always the library index.
      if (state.screen != Screen.library) {
        state.go(Screen.library);
      }
  }
}

/// The navigator that holds the screens, plus the banners floating above
/// it.
class _ScreenWithBanners extends StatelessWidget {
  const _ScreenWithBanners({required this.navigatorKey});

  final GlobalKey<NavigatorState> navigatorKey;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Column(
          children: [
            // No SafeArea here: each screen owns its own top inset so its
            // backdrop (the home gradient, the library/detail wash) can
            // run behind the transparent status bar while its content
            // stays clear.
            Expanded(child: _NavBody(navigatorKey: navigatorKey)),
          ],
        ),
        // Banners overlay the content (never push the layout), stacked
        // so session + backend notes can show together. On phones they
        // start below the status bar.
        const Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: SafeArea(
            bottom: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                _SessionBanner(),
                _AudioBackendBanner(),
                _UpdateBanner(),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// The navigation stack as routes: one page per entry, so back pops the
/// top one and the page under it is still the page the user left.
class _NavBody extends ConsumerWidget {
  const _NavBody({required this.navigatorKey});

  final GlobalKey<NavigatorState> navigatorKey;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final nav = ref.watch(navigationProvider);
    final pages = nav.pages;
    final state = ref.read(appStateProvider.notifier);

    return Navigator(
      key: navigatorKey,
      // A page-based route popped from outside the app (a system back
      // gesture, the platform's back button) comes back this way; the
      // stack has to follow it or the page would be shown again.
      onDidRemovePage: (page) {
        if (page is NavScreenPage) state.navPopped(page.entry.id);
      },
      pages: [
        for (final entry in pages)
          NavScreenPage(key: ValueKey<int>(entry.id), entry: entry),
      ],
    );
  }
}

/// Persistent notice when a saved cookie session has expired.
///
/// stats/* beacons ack with 204 regardless of auth, so an expired
/// LOGIN_INFO otherwise goes unnoticed: history silently stops
/// recording. The banner only shows for a saved cookie session
/// (a token-only session has no cookie to expire) and is hidden
/// on the settings page, where the account card states it inline.
class _SessionBanner extends ConsumerWidget {
  const _SessionBanner();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.read(appStateProvider.notifier);
    final screen = ref.watch(navigationProvider.select((s) => s.screen));
    final expired = ref.watch(
      accountStateProvider.select((s) => s.hasCookieSession && !s.loginValid),
    );
    final dismissed = ref.watch(
      appShellStateProvider.select((s) => s.sessionBannerDismissed),
    );
    if (screen == Screen.settings || !expired || dismissed) {
      return const SizedBox.shrink();
    }
    final scheme = Theme.of(context).colorScheme;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      color: scheme.errorContainer,
      child: Row(
        children: [
          Icon(
            Icons.warning_amber_rounded,
            size: 20,
            color: scheme.onErrorContainer,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'YouTube session expired — listening history '
              "and likes won't sync.",
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(color: scheme.onErrorContainer),
            ),
          ),
          M3ETextButton(
            onPressed: Haptics.tapThen(() => state.go(Screen.settings)),
            child: Text(
              'Sign in',
              style: TextStyle(color: scheme.onErrorContainer),
            ),
          ),
          const SizedBox(width: 8),
          IconButton(
            icon: const Icon(Icons.close_rounded),
            color: scheme.onErrorContainer,
            iconSize: 20,
            visualDensity: VisualDensity.compact,
            tooltip: 'Dismiss',
            onPressed: Haptics.tapThen(state.dismissSessionBanner),
          ),
        ],
      ),
    );
  }
}

/// Persistent notice that the native audio backend failed the startup
/// probe (missing mpv): playback refuses to start with this
/// explanation instead of hanging. Overlays the content like
/// [_SessionBanner].
class _AudioBackendBanner extends ConsumerWidget {
  const _AudioBackendBanner();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final unavailable = ref.watch(
      appShellStateProvider.select((s) => s.audioBackendUnavailable),
    );
    if (!unavailable) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      color: scheme.errorContainer,
      child: Row(
        children: [
          Icon(
            Icons.volume_off_rounded,
            size: 20,
            color: scheme.onErrorContainer,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Playback unavailable — the audio engine (mpv) is '
              'missing. Install mpv for your distribution, then '
              'restart NixieTube.',
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(color: scheme.onErrorContainer),
            ),
          ),
        ],
      ),
    );
  }
}

/// Persistent notice that a newer release is available on GitHub.
///
/// Shown once the startup update check completes; hidden while it is
/// in flight, when nothing is available, and once an install is under
/// way. Tapping "Install" opens Settings scrolled to the App updates
/// section, which already shows the version found at startup.
class _UpdateBanner extends ConsumerWidget {
  const _UpdateBanner();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.read(appStateProvider.notifier);
    final info = ref.watch(updatesStateProvider.select((s) => s.info));
    final checking = ref.watch(
      updatesStateProvider.select((s) => s.checking),
    );
    final checked = ref.watch(
      updatesStateProvider.select((s) => s.checked),
    );
    final applying = ref.watch(
      updatesStateProvider.select((s) => s.applying),
    );
    final applied = ref.watch(
      updatesStateProvider.select((s) => s.applied),
    );
    final screen = ref.watch(navigationProvider.select((s) => s.screen));
    final dismissed = ref.watch(
      updatesStateProvider.select((s) => s.bannerDismissed),
    );
    if (checking ||
        applying ||
        applied ||
        !checked ||
        info == null ||
        screen == Screen.settings ||
        dismissed) {
      return const SizedBox.shrink();
    }
    final scheme = Theme.of(context).colorScheme;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      color: scheme.primaryContainer,
      child: Row(
        children: [
          Icon(
            Icons.download_rounded,
            size: 20,
            color: scheme.onPrimaryContainer,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              'Version ${info.version} is available.',
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(color: scheme.onPrimaryContainer),
            ),
          ),
          M3ETextButton(
            onPressed: Haptics.tapThen(() {
              // AppImage and Android builds both install from Settings;
              // a build with no install flow goes straight to the release page.
              if (state.canInstallUpdates) {
                state.openAppUpdates();
              } else {
                unawaited(state.openReleasesPage());
              }
            }),
            child: Text(
              state.canInstallUpdates ? 'Install' : 'Download',
              style: TextStyle(color: scheme.onPrimaryContainer),
            ),
          ),
          const SizedBox(width: 8),
          IconButton(
            icon: const Icon(Icons.close_rounded),
            color: scheme.onPrimaryContainer,
            iconSize: 20,
            visualDensity: VisualDensity.compact,
            tooltip: 'Dismiss',
            onPressed: Haptics.tapThen(state.dismissUpdateBanner),
          ),
        ],
      ),
    );
  }
}

/// Now Playing overlay with a warm tree: the screen stays mounted
/// while closed (paint skipped via [Offstage]) so opening is
/// paint-only — no first build, layout, or cover decode runs inside
/// the 250ms slide. Track switches pre-warm it in the background
/// through the same narrow selects the visible view uses.
class _NowPlayingOverlay extends ConsumerStatefulWidget {
  @override
  ConsumerState<_NowPlayingOverlay> createState() => _NowPlayingOverlayState();
}

class _NowPlayingOverlayState extends ConsumerState<_NowPlayingOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<Offset> _slide;
  bool _lastOpen = false;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      duration: AppState.nowPlayingTransition,
      vsync: this,
    );
    _slide = Tween<Offset>(
      begin: const Offset(0, 1),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeOut));
    // Flip the paint gate when the exit animation lands; the
    // controller ticks alone don't rebuild this wrapper.
    _controller.addStatusListener((status) {
      if ((status == AnimationStatus.dismissed ||
              status == AnimationStatus.completed) &&
          mounted) {
        setState(() {});
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final open = ref.watch(
      nowPlayingUiStateProvider.select((s) => s.nowOpen),
    );
    // Follow the reduced-motion setting: this selector joins the
    // one above, so a flip rebuilds the wrapper and the controller
    // adopts the collapsed duration — the next forward/reverse
    // (and the mirrored palette hold) is then instant.
    _controller.duration = ref.watch(
      nowPlayingUiStateProvider.select(
        (s) => s.nowPlayingTransitionDuration,
      ),
    );
    // Drive the transition on flag flips only: steady-state opens
    // rebuild nothing but this wrapper — the content tree is already
    // laid out and its cover decoded.
    if (open != _lastOpen) {
      _lastOpen = open;
      if (open) {
        // The covered page keeps its focus — and with it the keyboard,
        // which would draw over the player and pop back up when the
        // overlay closes.
        _dismissKeyboard();
        _controller.forward();
      } else {
        _controller.reverse();
      }
    }
    final parked = !open && _controller.status == AnimationStatus.dismissed;

    // Slide only, no fade: fading a fullscreen tree forces an offscreen
    // compositing layer for the whole transition, which is exactly the
    // raster work Impeller's OpenGL path is slowest at. A plain slide
    // is a cheap layer transform with identical motion language.
    return Offstage(
      offstage: parked,
      child: SlideTransition(
        position: _slide,
        // The overlay composites as one cached layer while sliding
        // instead of repainting artwork, rails and the backdrop wash
        // on every transition frame.
        child: const RepaintBoundary(child: NowPlayingScreen()),
      ),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }
}

/// Shows the playlist dialog while a dialog track is set.
class _DialogWatcher extends ConsumerStatefulWidget {
  const _DialogWatcher();

  @override
  ConsumerState<_DialogWatcher> createState() => _DialogWatcherState();
}

class _DialogWatcherState extends ConsumerState<_DialogWatcher> {
  String? _shownFor;
  bool _dialogOpen = false;

  @override
  Widget build(BuildContext context) {
    final track = ref.watch(
      playlistDialogStateProvider.select((s) {
        final dialogTrack = s.track;

        return dialogTrack == null ? null : TrackRef(dialogTrack.videoId);
      }),
    );
    final id = track?.videoId;
    if (id != _shownFor) {
      _shownFor = id;
      if (id != null && !_dialogOpen) {
        _dialogOpen = true;
        final appState = ref.read(appStateProvider.notifier);
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          if (!mounted) return;
          await showHapticDialog(
            context: context,
            builder: (_) => const PlaylistPickerDialog(),
          );
          _dialogOpen = false;
          if (!mounted) return;
          if (appState.playlistDialogTrack?.videoId == id) {
            appState.closePlaylistDialog();
          }
        });
      }
    }

    return const SizedBox.shrink();
  }
}

/// Shows a SnackBar on fresh playback errors so a dead stream is
/// noticeable (and actionable) instead of a silent spinner or a tiny
/// inline line. Benign MPV cache noise is skipped.
class _ErrorWatcher extends ConsumerStatefulWidget {
  const _ErrorWatcher();

  @override
  ConsumerState<_ErrorWatcher> createState() => _ErrorWatcherState();
}

class _ErrorWatcherState extends ConsumerState<_ErrorWatcher> {
  String? _shownFor;

  @override
  Widget build(BuildContext context) {
    final error = ref.watch(
      playerStateProvider.select((s) => s.error),
    );
    // A one-shot message from a failed user action (a "load more" that
    // could not reach YouTube) rides the same SnackBar.
    final transient = ref.watch(
      appShellStateProvider.select((s) => s.transientMessage),
    );
    final shown = transient ?? error;
    if (shown != _shownFor) {
      _shownFor = shown;
      // The engine reports MPV's benign file-cache notice as an error;
      // it resolves on its own and must not page the user.
      if (shown != null && !shown.contains('Failed to create file cache')) {
        final action = ref.read(appStateProvider.notifier).transientAction;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          // An alert on a phone, the suspended bar elsewhere; either way the
          // message does not wait on its own action button to leave.
          reportAppMessage(
            context,
            shown,
            actionLabel: action == null ? null : 'Retry',
            onAction: action,
            kind: AppMessageKind.failure,
          );
        });
      }
    }
    if (transient != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ref.read(appStateProvider.notifier).clearTransientMessage();
      });
    }

    return const SizedBox.shrink();
  }
}

/// Stable identity wrapper so select() only fires on track change.
class TrackRef {
  /// Stands for the track `videoId` names, so two references only compare
  /// equal when they point at the same track.
  TrackRef(this.videoId);

  /// Id of the track this reference stands for.
  final String videoId;

  @override
  int get hashCode => videoId.hashCode;

  @override
  bool operator ==(Object other) =>
      other is TrackRef && other.videoId == videoId;
}
