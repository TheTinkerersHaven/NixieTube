// First-run setup: a short guided flow that introduces the app, signs
// the user in and offers a couple of choices (accent color, motion,
// Last.fm).
//
// It shows once, on the first start, and is skipped for good once the
// user is through it (the flag lives in the app settings).

import 'dart:async' show unawaited;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:m3e_core/m3e_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/sys/haptics.dart';
import 'package:nixietube/sys/platform_features.dart';
import 'package:nixietube/ui/state/app_state_provider.dart';
import 'package:nixietube/ui/theme.dart';
import 'package:nixietube/ui/widgets/browser_login_dialog.dart';
import 'package:nixietube/ui/widgets/lastfm_auth_actions.dart';

/// The steps of the setup, in order.
enum _Step { welcome, signIn, personalize }

/// The page's side margin on desktop/tablet, shared by every step and the
/// footer so the content sits on one axis from the first line to the buttons.
const double _desktopGutter = 32;

/// The narrower side margin on compact/mobile screens so content and button
/// rows have room to breathe without overflowing.
const double _mobileGutter = 20;

/// How wide the whole flow grows before it stops: a wide window keeps the
/// steps readable instead of stretching a paragraph across the screen.
const double _maxWidth = 620;

const double _mobileStepTop = 16;
const double _desktopStepTop = 40;
const double _mobileStepBottom = 20;
const double _desktopStepBottom = 24;
const double _mobileSectionGap = 20;
const double _desktopSectionGap = 28;

double _gutterFor(BuildContext context) =>
    isCompactLayout(context) ? _mobileGutter : _desktopGutter;

EdgeInsets _stepPaddingFor(BuildContext context) {
  final compact = isCompactLayout(context);
  final gutter = _gutterFor(context);

  return EdgeInsets.fromLTRB(
    gutter,
    compact ? _mobileStepTop : _desktopStepTop,
    gutter,
    compact ? _mobileStepBottom : _desktopStepBottom,
  );
}

/// Preset accent colors offered in the personalization step.
const _seedColors = <(String, int)>[
  ('YouTube red', 0xffff0000),
  ('Purple', 0xff7b1fa2),
  ('Indigo', 0xff3949ab),
  ('Teal', 0xff00897b),
  ('Amber', 0xffffa000),
];

/// The first-run setup.
class OnboardingScreen extends ConsumerStatefulWidget {
  /// Creates the flow, opening on its welcome step.
  const OnboardingScreen({super.key});

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  final _pageController = PageController();
  _Step _step = _Step.welcome;

  /// The cookie pasted by hand, if any.
  final TextEditingController _cookie = TextEditingController();

  void _goTo(_Step step) {
    setState(() => _step = step);
    final index = _Step.values.indexOf(step);
    // The reduced-motion setting is read directly: the motion helper
    // needs a build context, and this runs in an event handler.
    final reduced = ref.read(appStateProvider.notifier).config.reducedMotion;
    if (reduced) {
      // A zero-length scroll animation is not allowed — jump instead.
      _pageController.jumpToPage(index);

      return;
    }
    _pageController.animateToPage(
      index,
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOut,
    );
  }

  /// Leaves the setup for good.
  void _finish() {
    ref.read(appStateProvider.notifier).completeOnboarding();
  }

  Future<void> _loginWithBrowserWindow() async {
    final state = ref.read(appStateProvider.notifier);
    final cookie = await showBrowserLoginDialog(context);
    if (cookie == null || cookie.isEmpty || !mounted) return;
    try {
      await state.login(cookie);
    } on Object catch (_) {
      // login() reports known failures via loginDetail.
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final state = ref.read(appStateProvider.notifier);
    final signedIn = ref.watch(
      accountStateProvider.select((s) => s.hasCookieSession),
    );
    final loginBusy = ref.watch(
      accountStateProvider.select((s) => s.loginBusy),
    );
    final loginDetail = ref.watch(
      accountStateProvider.select((s) => s.loginDetail),
    );
    final last = _Step.values.length - 1;
    final index = _Step.values.indexOf(_step);
    final compact = isCompactLayout(context);
    final gutter = _gutterFor(context);

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: _maxWidth),
            child: Column(
              children: [
                if (compact)
                  Padding(
                    padding: EdgeInsets.fromLTRB(gutter, 8, gutter - 8, 4),
                    child: Row(
                      children: [
                        _StepDots(count: _Step.values.length, active: index),
                        const Spacer(),
                        TextButton(
                          onPressed: Haptics.tapThen(_finish),
                          child: const Text('Skip setup'),
                        ),
                      ],
                    ),
                  ),
                Expanded(
                  child: PageView(
                    controller: _pageController,
                    physics: const NeverScrollableScrollPhysics(),
                    onPageChanged: (i) {
                      setState(() => _step = _Step.values[i]);
                    },
                    children: [
                      _WelcomeStep(scheme: scheme),
                      _SignInStep(
                        scheme: scheme,
                        signedIn: signedIn,
                        loginBusy: loginBusy,
                        loginDetail: loginDetail,
                        cookie: _cookie,
                        onBrowserWindow: _loginWithBrowserWindow,
                        onPaste: () => state.login(_cookie.text),
                      ),
                      const _PersonalizeStep(),
                    ],
                  ),
                ),
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    gutter,
                    compact ? 12 : 8,
                    gutter,
                    compact ? 16 : 20,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (!compact) ...[
                        _StepDots(count: _Step.values.length, active: index),
                        const SizedBox(height: 16),
                      ],
                      Row(
                        children: [
                          if (!compact) ...[
                            TextButton(
                              onPressed: Haptics.tapThen(_finish),
                              child: const Text('Skip setup'),
                            ),
                            const Spacer(),
                          ],
                          if (index > 0) ...[
                            TextButton(
                              onPressed: Haptics.tapThen(
                                () => _goTo(_Step.values[index - 1]),
                              ),
                              child: const Text('Back'),
                            ),
                            SizedBox(width: compact ? 12 : 8),
                          ],
                          if (compact)
                            Expanded(
                              child: M3EFilledButton(
                                onPressed: Haptics.tapThen(() {
                                  if (index == last) {
                                    _finish();
                                  } else {
                                    _goTo(_Step.values[index + 1]);
                                  }
                                }),
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    index == last ? 'Start listening' : 'Next',
                                  ),
                                ),
                              ),
                            )
                          else
                            M3EFilledButton(
                              onPressed: Haptics.tapThen(() {
                                if (index == last) {
                                  _finish();
                                } else {
                                  _goTo(_Step.values[index + 1]);
                                }
                              }),
                              child: Text(
                                index == last ? 'Start listening' : 'Next',
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _pageController.dispose();
    _cookie.dispose();
    super.dispose();
  }
}

/// The three steps as dots, the one in view stretched into a pill: the flow
/// is short enough that this is the whole progress report, and it tells a
/// first run how much is left before it commits.
class _StepDots extends StatelessWidget {
  const _StepDots({required this.count, required this.active});

  /// The resting dot's side, and the width the active one grows to.
  static const double _dot = 8;
  static const double _pill = 22;

  final int count;
  final int active;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Semantics(
      label: 'Step ${active + 1} of $count',
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < count; i++)
            AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOut,
              margin: const EdgeInsets.symmetric(horizontal: 3),
              width: i == active ? _pill : _dot,
              height: _dot,
              decoration: BoxDecoration(
                borderRadius: const BorderRadius.all(Radius.circular(4)),
                color: i == active ? scheme.primary : scheme.outlineVariant,
              ),
            ),
        ],
      ),
    );
  }
}

/// Step one: what the app is.
class _WelcomeStep extends StatelessWidget {
  const _WelcomeStep({required this.scheme});

  final ColorScheme scheme;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final compact = isCompactLayout(context);

    return SingleChildScrollView(
      padding: _stepPaddingFor(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Image.asset(
            'assets/icon/nixietube.png',
            width: compact ? 56 : 72,
            height: compact ? 56 : 72,
          ),
          SizedBox(height: compact ? 16 : 24),
          Text(
            'Welcome to NixieTube',
            style: compact ? text.headlineSmall : text.headlineMedium,
          ),
          const SizedBox(height: 10),
          Text(
            // The same first run welcomes a phone, which is not a desktop:
            // naming the wrong host was the first thing a phone read.
            'A YouTube Music client for your '
            '${isMobilePlatform(currentPlatform()) ? 'phone' : 'desktop'}, '
            'with the look and feel of Material You.',
            style: text.bodyLarge?.copyWith(color: scheme.onSurfaceVariant),
          ),
          SizedBox(height: compact ? 24 : 32),
          const _Point(
            icon: Icons.login_rounded,
            title: 'Sign in once',
            body:
                'A browser session unlocks playback, your listening '
                'history and your whole library.',
          ),
          const _Point(
            icon: Icons.library_music_rounded,
            title: 'Your library, in order',
            body:
                'Playlists, liked songs, recent activity and the artists '
                'you follow.',
          ),
          const _Point(
            icon: Icons.download_rounded,
            title: 'Offline-friendly',
            body:
                'Artwork and metadata are cached, so the app stays snappy '
                'on a slow connection.',
          ),
        ],
      ),
    );
  }
}

/// One selling point on the welcome step: a tonal icon, a title and a line.
class _Point extends StatelessWidget {
  const _Point({required this.icon, required this.title, required this.body});

  final IconData icon;
  final String title;
  final String body;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final compact = isCompactLayout(context);

    return Padding(
      padding: EdgeInsets.only(bottom: compact ? 16 : 20),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 40,
            height: 40,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: scheme.secondaryContainer,
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 20, color: scheme.onSecondaryContainer),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: text.titleMedium),
                const SizedBox(height: 2),
                Text(
                  body,
                  style: text.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Step two: the sign-in.
class _SignInStep extends StatelessWidget {
  const _SignInStep({
    required this.scheme,
    required this.signedIn,
    required this.loginBusy,
    required this.loginDetail,
    required this.cookie,
    required this.onBrowserWindow,
    required this.onPaste,
  });

  final ColorScheme scheme;
  final bool signedIn;
  final bool loginBusy;
  final String? loginDetail;
  final TextEditingController cookie;
  final Future<void> Function() onBrowserWindow;
  final Future<void> Function() onPaste;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final compact = isCompactLayout(context);

    return SingleChildScrollView(
      padding: _stepPaddingFor(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Sign in to your account',
            style: compact ? text.headlineSmall : text.headlineMedium,
          ),
          const SizedBox(height: 10),
          Text(
            'One sign-in covers everything. Your session is kept in the '
            "device's secure storage, never in a plain-text file.",
            style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
          ),
          SizedBox(height: compact ? 20 : 28),
          if (signedIn)
            _Note(
              icon: Icons.check_circle_rounded,
              text: 'Signed in — you are all set.',
              color: scheme.primary,
              background: scheme.primaryContainer,
              foreground: scheme.onPrimaryContainer,
            )
          else ...[
            // Desktop has a WebKit window and Android a system WebView;
            // iOS still pastes a cookie from a browser.
            if (supportsEmbeddedLogin(currentPlatform())) ...[
              SizedBox(
                width: compact ? double.infinity : null,
                child: M3EFilledButton.icon(
                  onPressed: loginBusy
                      ? null
                      : () => unawaited(onBrowserWindow()),
                  icon: const Icon(Icons.login_rounded),
                  label: Text(
                    loginBusy ? 'Verifying…' : 'Log in with browser',
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Text(
                'Opens the sign-in page right here — sign in with Google and '
                'the session is picked up when you confirm.',
                style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
              ),
              SizedBox(height: compact ? 20 : 28),
            ] else ...[
              // iOS has no embedded login window, so this is the whole
              // flow there: the cookie is copied out of a browser and
              // pasted in.
              Text(
                'This build has no built-in login window. Open '
                'music.youtube.com in a browser on a computer, sign in, and '
                'copy the Cookie header of any youtubei request (Settings → '
                'Account lists the exact steps).',
                style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
              ),
              const SizedBox(height: 16),
            ],
            Text('Or paste the cookie by hand', style: text.titleSmall),
            const SizedBox(height: 8),
            TextField(
              controller: cookie,
              decoration: const InputDecoration(
                hintText: 'Cookie header value',
                border: OutlineInputBorder(),
              ),
              maxLines: 2,
              minLines: 1,
            ),
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerRight,
              child: M3ETextButton(
                onPressed: loginBusy ? null : Haptics.tapThen(onPaste),
                child: const Text('Sign in with this cookie'),
              ),
            ),
          ],
          if (loginDetail case final detail?) ...[
            const SizedBox(height: 16),
            _Note(
              icon: Icons.error_outline_rounded,
              text: detail,
              color: scheme.error,
              background: scheme.errorContainer,
              foreground: scheme.onErrorContainer,
            ),
          ],
        ],
      ),
    );
  }
}

/// A tonal note: an icon and a line, for a result or a problem.
class _Note extends StatelessWidget {
  const _Note({
    required this.icon,
    required this.text,
    required this.color,
    required this.background,
    required this.foreground,
  });

  final IconData icon;
  final String text;

  /// The icon's own colour, and the container the note sits in.
  final Color color;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: background,
        borderRadius: const BorderRadius.all(Radius.circular(16)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: color),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: foreground),
            ),
          ),
        ],
      ),
    );
  }
}

/// Step three: the choices.
class _PersonalizeStep extends ConsumerWidget {
  const _PersonalizeStep();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Watched, not read: the toggles write to the config, and the
    // step has to rebuild for the switches and the swatches to show
    // the new values. Only the fields the controls render are selected,
    // so unrelated app-state notifications do not rebuild the step.
    final snapshot = ref.watch(
      configStateProvider.select(
        (c) => (
          themeSource: c.themeSource,
          themeSeedColor: c.themeSeedColor,
          showArtistLogos: c.showArtistLogos,
          seamlessPlayback: c.seamlessPlayback,
          loudnessNormalization: c.loudnessNormalization,
          audioCacheEnabled: c.audioCacheEnabled,
          reducedMotion: c.reducedMotion,
          highContrast: c.highContrast,
          underlineLinks: c.underlineLinks,
          reportPlayback: c.reportPlayback,
          lastfmEnabled: c.lastfmEnabled,
          lastfmSignedIn: c.lastfmSessionKey.trim().isNotEmpty,
          listenbrainzEnabled: c.listenbrainzEnabled,
          listenbrainzToken: c.listenbrainzToken,
          mprisEnabled: c.mprisEnabled,
          discordEnabled: c.discordEnabled,
        ),
      ),
    );
    final state = ref.read(appStateProvider.notifier);
    final config = state.config;
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final compact = isCompactLayout(context);
    final platform = currentPlatform();
    final systemAccent =
        ThemeSource.fromKey(snapshot.themeSource) == ThemeSource.system;
    final sectionGap = compact ? _mobileSectionGap : _desktopSectionGap;

    return SingleChildScrollView(
      padding: _stepPaddingFor(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Make it yours',
            style: compact ? text.headlineSmall : text.headlineMedium,
          ),
          const SizedBox(height: 10),
          Text(
            'Everything here can be changed later in Settings.',
            style: text.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
          ),
          SizedBox(height: sectionGap),
          _SectionLabel(label: 'Appearance', scheme: scheme),
          const SizedBox(height: 12),
          M3EToggleButtonGroup(
            type: M3EButtonGroupType.connected,
            semanticLabel: 'Theme colour source',
            selectedIndex: systemAccent ? 0 : 1,
            onSelectedIndexChanged: Haptics.selectIndexThen((i) {
              // Selection-required: tapping the active source keeps it.
              if (i == null) return;
              config.themeSource = i == 0
                  ? ThemeSource.system.name
                  : ThemeSource.custom.name;
              state.refreshConfig();
            }),
            actions: const [
              M3EToggleButtonGroupAction(label: Text('System accent')),
              M3EToggleButtonGroupAction(label: Text('Custom color')),
            ],
            decoration: toggleButtonGroupDecoration(scheme),
          ),
          if (!systemAccent) ...[
            const SizedBox(height: 16),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (final (name, color) in _seedColors)
                  _SeedDot(
                    name: name,
                    color: Color(color),
                    selected: snapshot.themeSeedColor == color,
                    onTap: () {
                      config.themeSeedColor = color;
                      state.refreshConfig();
                    },
                  ),
              ],
            ),
          ],
          const SizedBox(height: 14),
          _Toggle(
            title: 'Artist logos',
            body:
                'Draws the artist wordmark where the name would go when a '
                'cut-out logo is available.',
            value: snapshot.showArtistLogos,
            onChanged: (v) {
              config.showArtistLogos = v;
              state.refreshConfig();
            },
          ),
          SizedBox(height: sectionGap - 8),
          _SectionLabel(label: 'Playback', scheme: scheme),
          const SizedBox(height: 6),
          _Toggle(
            title: 'Seamless playback',
            body: 'One track runs straight into the next, with no gap.',
            value: snapshot.seamlessPlayback,
            onChanged: (v) {
              config.seamlessPlayback = v;
              state.refreshConfig();
            },
          ),
          _Toggle(
            title: 'Volume normalization',
            body:
                'Balances loud and quiet songs without making music too quiet.',
            value: snapshot.loudnessNormalization,
            onChanged: (v) {
              config.loudnessNormalization = v;
              state.player.refreshGain();
              state.refreshConfig();
            },
          ),
          _Toggle(
            title: 'Keep audio on disk',
            body: 'Caches played and upcoming songs for offline resilience.',
            value: snapshot.audioCacheEnabled,
            onChanged: (v) {
              config.setBool('audio.cache', v);
              state.refreshConfig();
            },
          ),
          SizedBox(height: sectionGap - 8),
          _SectionLabel(label: 'Accessibility', scheme: scheme),
          const SizedBox(height: 6),
          _Toggle(
            title: 'Reduce motion',
            body: 'Calms the animations down.',
            value: snapshot.reducedMotion,
            onChanged: (v) {
              config.reducedMotion = v;
              state.refreshConfig();
            },
          ),
          _Toggle(
            title: 'High contrast',
            body: 'Stronger colors and borders.',
            value: snapshot.highContrast,
            onChanged: (v) {
              config.highContrast = v;
              state.refreshConfig();
            },
          ),
          _Toggle(
            title: 'Underline links',
            body: 'Underlines tappable links in the info tab.',
            value: snapshot.underlineLinks,
            onChanged: (v) {
              config.underlineLinks = v;
              state.refreshConfig();
            },
          ),
          SizedBox(height: sectionGap - 8),
          _SectionLabel(label: 'Connections & scrobbling', scheme: scheme),
          const SizedBox(height: 6),
          _Toggle(
            title: 'Report listening history',
            body:
                'Send watchtime beacons so plays appear in your YouTube '
                'history.',
            value: snapshot.reportPlayback,
            onChanged: (v) {
              config.setBool('reportPlayback', v);
              state.refreshConfig();
            },
          ),
          _LastFmRow(
            enabled: snapshot.lastfmEnabled,
            signedIn: snapshot.lastfmSignedIn,
            onEnabled: (v) {
              // The toggle renders from the config value, so it only moves
              // when the step is told to rebuild.
              config.lastfmEnabled = v;
              state.refreshConfig();
            },
          ),
          const SizedBox(height: 14),
          _ListenBrainzRow(
            enabled: snapshot.listenbrainzEnabled,
            token: snapshot.listenbrainzToken,
            onEnabled: (v) {
              config.listenbrainzEnabled = v;
              state.refreshConfig();
            },
            onSaveToken: (token) {
              config.listenbrainzToken = token;
              state.refreshConfig();
            },
          ),
          if (supportsMpris(platform)) ...[
            const SizedBox(height: 14),
            _Toggle(
              title: 'MPRIS (media keys)',
              body: 'Expose playback controls to the desktop session.',
              value: snapshot.mprisEnabled,
              onChanged: (v) {
                config.setBool('mpris.enabled', v);
                state.refreshConfig();
              },
            ),
          ],
          if (supportsDiscordRpc(platform) ||
              supportsDiscordSocialSdk(platform)) ...[
            if (!supportsMpris(platform)) const SizedBox(height: 14),
            _Toggle(
              title: 'Discord Rich Presence',
              body: 'Show what you are listening to on your Discord profile.',
              value: snapshot.discordEnabled,
              onChanged: (v) {
                config.setBool('discord.enabled', v);
                state.refreshConfig();
              },
            ),
          ],
        ],
      ),
    );
  }
}

/// A small primary-tinted section label for the personalization step.
class _SectionLabel extends StatelessWidget {
  const _SectionLabel({required this.label, required this.scheme});

  final String label;
  final ColorScheme scheme;

  @override
  Widget build(BuildContext context) {
    return Text(
      label,
      style: Theme.of(context).textTheme.titleSmall?.copyWith(
        color: scheme.primary,
        letterSpacing: 0.2,
      ),
    );
  }
}

/// The ListenBrainz row of the personalization step: toggle plus an inline
/// token field when enabled so the user can paste their user token right away.
class _ListenBrainzRow extends StatefulWidget {
  const _ListenBrainzRow({
    required this.enabled,
    required this.token,
    required this.onEnabled,
    required this.onSaveToken,
  });

  final bool enabled;
  final String token;
  final ValueChanged<bool> onEnabled;
  final ValueChanged<String> onSaveToken;

  @override
  State<_ListenBrainzRow> createState() => _ListenBrainzRowState();
}

class _ListenBrainzRowState extends State<_ListenBrainzRow> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.token,
  );

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final hasToken = widget.token.trim().isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Toggle(
          title: 'ListenBrainz scrobbling',
          body: 'Submit your plays to ListenBrainz using your user token.',
          value: widget.enabled,
          onChanged: widget.onEnabled,
        ),
        if (widget.enabled) ...[
          if (hasToken)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  Icon(Icons.check_circle_rounded, color: scheme.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'ListenBrainz token saved.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
            )
          else ...[
            TextField(
              controller: _controller,
              decoration: const InputDecoration(
                hintText: 'ListenBrainz user token',
                border: OutlineInputBorder(),
              ),
              obscureText: true,
              onSubmitted: (value) {
                Haptics.tap();
                widget.onSaveToken(value.trim());
              },
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: M3ETextButton(
                onPressed: Haptics.tapThen(
                  () => widget.onSaveToken(_controller.text.trim()),
                ),
                child: const Text('Save token'),
              ),
            ),
          ],
        ],
      ],
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }
}

/// The Last.fm row of the personalization step: the toggle plus the
/// sign-in, so the account can be connected right away.
class _LastFmRow extends StatefulWidget {
  const _LastFmRow({
    required this.enabled,
    required this.signedIn,
    required this.onEnabled,
  });

  /// Whether scrobbling is on.
  final bool enabled;

  /// Whether a Last.fm account is connected.
  final bool signedIn;

  /// Called with the new toggle state.
  final ValueChanged<bool> onEnabled;

  @override
  State<_LastFmRow> createState() => _LastFmRowState();
}

class _LastFmRowState extends State<_LastFmRow> {
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Toggle(
          title: 'Last.fm scrobbling',
          body:
              'Scrobble what you play to your Last.fm account. '
              'You can set the API keys later.',
          value: widget.enabled,
          onChanged: widget.onEnabled,
        ),
        if (widget.signedIn)
          Row(
            children: [
              Icon(Icons.check_circle_rounded, color: scheme.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Connected to Last.fm.',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ],
          )
        else
          const LastFmAuthActions(),
      ],
    );
  }
}

/// A preset color button.
class _SeedDot extends StatelessWidget {
  const _SeedDot({
    required this.name,
    required this.color,
    required this.selected,
    required this.onTap,
  });

  final String name;
  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Tooltip(
      message: name,
      child: InkWell(
        onTap: Haptics.tapThen(onTap),
        customBorder: const CircleBorder(),
        child: Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: color,
            border: Border.all(
              color: selected ? scheme.onSurface : Colors.transparent,
              width: 3,
            ),
          ),
        ),
      ),
    );
  }
}

/// A switch with a title and a hint.
class _Toggle extends StatelessWidget {
  const _Toggle({
    required this.title,
    required this.body,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String body;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;

    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        children: [
          Expanded(
            // The whole row toggles, not just the switch.
            child: InkWell(
              onTap: () {
                final next = !value;
                Haptics.toggle(next);
                onChanged(next);
              },
              borderRadius: const BorderRadius.all(Radius.circular(8)),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: text.titleSmall),
                    const SizedBox(height: 2),
                    Text(
                      body,
                      style: text.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Switch(
            value: value,
            onChanged: Haptics.toggleThen(onChanged),
          ),
        ],
      ),
    );
  }
}
