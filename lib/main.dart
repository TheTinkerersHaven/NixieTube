import 'dart:async' show unawaited;
import 'dart:io' show exit;
import 'dart:ui' show PlatformDispatcher;

import 'package:dynamic_color/dynamic_color.dart';
import 'package:flutter/foundation.dart' show kDebugMode;
import 'package:flutter/services.dart';
import 'package:just_audio_media_kit/just_audio_media_kit.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/artwork/artwork_store.dart';
import 'package:nixietube/core/innertube/inner_tube.dart';
import 'package:nixietube/core/innertube/stream_resolver.dart';
import 'package:nixietube/core/player/audio_backend.dart';
import 'package:nixietube/core/player/audio_cache.dart';
import 'package:nixietube/core/player/downloads.dart';
import 'package:nixietube/core/player/just_audio_player_engine.dart';
import 'package:nixietube/core/player/player_controller.dart';
import 'package:nixietube/core/player/stream_proxy.dart';
import 'package:nixietube/sys/app_icon.dart';
import 'package:nixietube/sys/artist_logo.dart';
import 'package:nixietube/sys/cache_store.dart';
import 'package:nixietube/sys/discord.dart';
import 'package:nixietube/sys/discord_sdk_mobile.dart';
import 'package:nixietube/sys/facts.dart';
import 'package:nixietube/sys/lastfm.dart';
import 'package:nixietube/sys/listenbrainz.dart';
import 'package:nixietube/sys/log.dart';
import 'package:nixietube/sys/media_session.dart';
import 'package:nixietube/sys/mpris.dart';
import 'package:nixietube/sys/musicbrainz.dart';
import 'package:nixietube/sys/paths.dart'
    show downloadsDirPath, initPlatformPaths;
import 'package:nixietube/sys/platform_features.dart';
import 'package:nixietube/sys/sleep_inhibit.dart';
import 'package:nixietube/sys/sys_config.dart';
import 'package:nixietube/sys/system_accent.dart';
import 'package:nixietube/sys/theaudiodb.dart';
import 'package:nixietube/sys/tray_service.dart';
import 'package:nixietube/sys/version.dart';
import 'package:nixietube/sys/wikipedia.dart';
import 'package:nixietube/ui/app.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/theme.dart';
import 'package:nixietube/ui/widgets/js_solver_host.dart';
import 'package:nixietube/ui/widgets/player_dock.dart';
import 'package:nixietube/ui/widgets/track_menu_scope.dart';
import 'package:provider/provider.dart';
import 'package:skeletonizer/skeletonizer.dart';
import 'package:url_launcher/url_launcher.dart';

/// Image cache ceilings, in megabytes: a desktop keeps more covers around
/// than a phone needs.
const _desktopCacheMb = 64;
const _mobileCacheMb = 32;

/// What the audio backend pre-buffers, in megabytes.
const _audioBufferMb = 8;

/// Radix of the hex ARGB the accent log prints.
const _hexRadix = 16;

/// Caps the in-memory image cache. `maximumSizeBytes` is the memory bound;
/// `maximumSize` (entry count) is left at its default — setting it to a byte
/// value would conflate count with bytes and disable the entry-count LRU.
void _configureImageCache(AppPlatform platform) {
  // Every entry is decoded at the box it is painted in (`ResizeImage` with
  // 1.5x headroom, DPI-correct), so the cost is set by the display: a
  // 280dp cover is ~2.8 MB of bitmap at 2x and ~6.3 MB at 3x, a 200dp tile
  // ~1.4 MB at 2x. A cap of 256 MB therefore held an afternoon of covers —
  // and never grew past whatever was browsed, since the bound is a ceiling,
  // not a reservation — while still letting one long scroll own most of the
  // process's memory. These numbers keep about two screens of covers either
  // side of where the user is, and the disk cache absorbs the scroll-back:
  // a miss is a re-decode from a local file, not a download.
  const desktopCache = _desktopCacheMb * 1024 * 1024;
  const mobileCache = _mobileCacheMb * 1024 * 1024;

  final int cacheSizeBytes = isDesktop(platform) ? desktopCache : mobileCache;

  PaintingBinding.instance.imageCache.maximumSizeBytes = cacheSizeBytes;
}

/// Writes uncaught errors to the app log.
///
/// Nothing caught them before, and a desktop app launched from a menu has no
/// console to print to: a failure could stop the UI, and the log simply
/// ended mid-sentence with no way to tell what had happened. Both channels
/// now record the error and its stack, and keep Flutter's own reporting so
/// `flutter run` still shows the red screen.
void _logUncaughtErrors() {
  const log = TaggedLog('error');
  final previous = FlutterError.onError;
  FlutterError.onError = (details) {
    log.e(
      'framework: ${details.exceptionAsString()}',
      error: details.exception,
      stackTrace: details.stack,
    );
    (previous ?? FlutterError.presentError)(details);
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    log.e('uncaught: $error', error: error, stackTrace: stack);

    // Debug keeps Flutter's own reporting (the console banner); a release
    // build has no console, and the log entry is the record.
    return !kDebugMode;
  };
}

/// Clears the in-memory image cache when the OS reports memory
/// pressure, so a long scroll session can't pin decoded covers
/// forever. The disk cache is the real store; the in-memory cache
/// is only a render shortcut.
class _ImageCachePressureObserver extends WidgetsBindingObserver {
  @override
  void didHaveMemoryPressure() {
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
  }
}

/// App entrypoint: wires services (player, auth, tray, MPRIS,
/// Discord, Last.fm), restores the session, and runs the app. All
/// service startups are best-effort so none can break launch.
void main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();
  // One reading of the host, reused by every integration decision below.
  final platform = currentPlatform();
  // Phones draw behind the status and navigation bars. Android 14 does
  // not force this on its own, so opt in explicitly; the transparent
  // bar colours live in the root AnnotatedRegion (ui/app.dart), which
  // survives MaterialApp/AppBar re-applying the default styles.
  if (supportsBackgroundAudio(platform)) {
    // The notification's fallback artwork is a file: the OS loads it
    // itself, and a Flutter asset is not reachable from there.
    unawaited(cacheNotificationLogo());
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  }
  // Mobile apps have no writable HOME/XDG dirs: resolve the sandbox
  // before anything (logging, settings, caches) asks for a path.
  await initPlatformPaths();
  WidgetsBinding.instance.addObserver(_ImageCachePressureObserver());
  _configureImageCache(platform);
  // libmpv's demuxer cache defaults to 32 MB, and it fills as far ahead as
  // the network and the seal allow. What it reads here is either the
  // loopback proxy in front of the disk cache (`StreamProxy`, which every
  // stream goes through while the cache is on) or a 128–256 kbps audio
  // stream, so a fraction of that still buffers minutes ahead — far more
  // than a skip or a gapless handover needs. It is a per-player field and
  // the app runs one player, but it has to be set before the backend
  // registers the plugin, which is why it sits above ensureInitialized.
  JustAudioMediaKit.bufferSize = _audioBufferMb * 1024 * 1024;
  JustAudioMediaKit.ensureInitialized();
  // Opens the next entry of the two-track window while the current one
  // plays, so the handover at a track boundary is already buffered.
  JustAudioMediaKit.prefetchPlaylist = true;
  // Console and file logging for the stream resolver, updater and the
  // rest of the app.
  initLogging();
  _logUncaughtErrors();
  // A run's start and end in the log, so a log that stops mid-sentence can
  // be told from a log that was closed properly.
  const lifecycle = TaggedLog('app');
  lifecycle.i('$appVersionLabel starting on ${platform.name}');
  final config = SysConfig();
  final tube = InnerTube();
  final streamResolver = StreamResolver(
    auth: tube.auth,
    authProvider: () => tube.auth,
    quality: () => config.audioQuality,
  );
  // The first play otherwise pays for the YouTube homepage read that
  // yields the visitor id; fetching it while the app starts hides that
  // round trip from the user. Fire-and-forget: a failure is retried by
  // the normal resolve path.
  streamResolver.warmUp();
  // Played tracks and the next few queue rows are kept on disk, so a
  // connection that dies mid-queue only costs the track already playing.
  // The cache resolves its own raw URL (unproxied, fresh visitor) instead
  // of reusing the playback one, whose byte budget the play is spending.
  // A manifest is not a track: caching one would serve its playlist text as
  // audio/mp4 for that video id forever after, so only progressive URLs are
  // handed to the cache and to the proxy's re-resolve.
  Future<String?> freshRawUrl(String videoId) async {
    final stream = await streamResolver.resolve(
      videoId,
      proxy: false,
      force: true,
      // The proxy splices ranges of one file; an HLS rendition cannot
      // answer those, so its re-resolve stays progressive.
      preferHls: false,
    );
    if (stream == null || stream.codec == 'hls') return null;

    return stream.url;
  }

  final audioCache = AudioCache(
    resolveUrl: freshRawUrl,
    // Downloads go segment by segment over HLS when a manifest answers:
    // each segment is its own request, so the edge's per-URL budget that
    // progressive chunking spends re-resolves against never comes up.
    // The proxy's re-resolve above stays progressive — it splices ranges
    // of one file, which a manifest cannot answer.
    resolveHlsUrl: (videoId) async =>
        (await streamResolver.resolveHls(videoId))?.url,
    isEnabled: () => config.audioCacheEnabled,
    maxBytes: () => config.audioCacheMb * 1024 * 1024,
    // Explicit downloads live outside the cache: a cache cleaner or the
    // size trim must not take a song the user asked to keep.
    downloadsDirPath: downloadsDirPath(),
  );
  StreamProxy.instance.cache = audioCache;
  // When the media edge's per-URL budget runs out mid-stream, the
  // loopback proxy asks for a fresh raw URL for the same video.
  StreamProxy.instance.resolveFresh = freshRawUrl;
  final player = PlayerController(
    engine: JustAudioPlayerEngine(),
    tube: tube,
    resolveStream: streamResolver.resolve,
    refreshStream: streamResolver.refreshVisitor,
    resetStream: streamResolver.reset,
    resolveHlsStream: streamResolver.resolveHls,
    resolveFailure: () => streamResolver.lastFailure,
    createEngine: JustAudioPlayerEngine.new,
    downloadTrack: audioCache.download,
    downloadAhead: () => config.audioDownloadAhead,
    cachedUrlFor: (videoId) async => audioCache.isCached(videoId)
        ? await StreamProxy.instance.cachedUrl(videoId)
        : null,
    isCached: audioCache.isCached,
    seamlessPlayback: () => config.seamlessPlayback,
    trackGapMs: () => config.trackGapMs,
    attenuationDb: () => config.audioAttenuationDb.toDouble(),
    normalizeLoudness: () => config.loudnessNormalization,
    volumeCeilingPercent: () => engineVolumeCeiling(platform),
  );
  // A progressive stream the edge cuts mid-track is held open by the proxy
  // while the player reopens the same song over its HLS manifest.
  StreamProxy.instance.onStreamStalled = player.recoverStalledStream;
  // Phones suspend a backgrounded app, so playback has to be attached to
  // an OS media session (a foreground service on Android, the audio
  // background mode on iOS) to survive the screen locking. The same
  // session draws the notification and lock-screen controls and serves
  // Android Auto, Wear and headset buttons. Desktop has no such thing to
  // attach to — MPRIS and the tray cover it — so nothing is started.
  if (supportsBackgroundAudio(platform)) {
    // audio_service requires init to finish before runApp; the handler
    // catches its own failures, so a phone with no plugin still starts.
    await startBackgroundAudio(player);
    // Closing the app parks the session for resumption: playback stops
    // and the paused player stays published, so the notification panel
    // keeps a resumption player to offer instead of ending like a fully
    // closed app. The host activity reports when it is being finished
    // (back gesture) through this same channel.
    const lifecycleChannel = MethodChannel('nixietube/lifecycle');
    lifecycleChannel.setMethodCallHandler((call) async {
      if (call.method == 'closeForGood') {
        await closeBackgroundAudioForGood();
      }

      return null;
    });
  }
  final state = AppState(
    tube: tube,
    player: player,
    art: ArtworkStore(),
    config: config,
    openUrl: (url) =>
        launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication),
    downloads: Downloads(audioCache),
    streamResolver: streamResolver,
  );
  // The notification's like button needs the app's rating path (the
  // optimistic update, the liked list and the backend call), which only
  // exists once the state does.
  backgroundAudio?.connectRatings(
    canRate: () => state.ratingsAvailable,
    onLike: (videoId, rating) async {
      await state.rateTrack(videoId, rating);
    },
  );

  // Desktop integrations (best-effort; failures never block the UI).
  // Window close hides to the tray (see TrayService); quitting
  // flushes the session first, from either MPRIS or the tray menu.
  // Sleep inhibition must drop before exit, or the lock outlives us.
  //
  // Discord presence rides the local IPC socket on desktop and the
  // official Social SDK AAR on Android (presence via the installed
  // Discord app's RPC service, no OAuth) — both behind the shared
  // DiscordPresenceBase surface.
  final DiscordPresenceBase discord = supportsDiscordSocialSdk(platform)
      ? DiscordSdkPresence(
          appId: config.discordAppIdOrDefault,
          enabled: config.discordEnabled,
          statusText: discordStatusTextFromKey(config.discordStatusText),
          pauseHideAfter: Duration(minutes: config.discordPauseHideMinutes),
        )
      : DiscordPresence(
          appId: config.discordAppId,
          enabled: config.discordEnabled,
          statusText: discordStatusTextFromKey(config.discordStatusText),
          pauseHideAfter: Duration(minutes: config.discordPauseHideMinutes),
          supported: supportsDiscordRpc(platform),
        );
  unawaited(player.states.forEach(discord.update));
  unawaited(discord.start());

  final sleepInhibit = SleepInhibitService(controller: player);
  Future<void> quitApp() async {
    lifecycle.i('quitting');
    await sleepInhibit.dispose();
    await StreamProxy.instance.close();
    audioCache.close();
    streamResolver.close();
    // Covers resolved in the last couple of seconds are still waiting on
    // their debounce: close() only schedules the write, and exit() would
    // drop it.
    await tube.flushSquareCovers().timeout(
      const Duration(seconds: 2),
      onTimeout: () {},
    );
    await player.flushSession().timeout(
      const Duration(seconds: 2),
      onTimeout: () {},
    );
    try {
      await discord.shutdown().timeout(const Duration(seconds: 2));
    } on Object catch (_) {}
    // Queued cache writes (recents, play counts, enrichment) are flushed
    // in a microtask; exit() would drop them. Credential writes are queued
    // on the secret store the same way, and a keyring that is slow to
    // answer used to lose the cookies written just before quitting.
    state.flushCaches();
    await config.flushCredentials().timeout(
      const Duration(seconds: 2),
      onTimeout: () {},
    );
    exit(0);
  }

  final mpris = MprisService(controller: player, artworkStore: state.art)
    ..onQuit = () => unawaited(quitApp());
  if (config.mprisEnabled && supportsMpris(platform)) {
    unawaited(mpris.start());
  }
  // The tray is a desktop thing, and so is everything the service builds
  // — its own update checker included. A phone has no tray to show, no
  // window to hide on close and no binary to replace, so nothing of it is
  // constructed there.
  if (supportsTray(platform)) {
    final tray = TrayService(
      controller: player,
      onQuit: quitApp,
      scheme: state.displayScheme,
    );
    unawaited(tray.start().catchError((_) {}));
  }

  final lastfm = LastFmService(config: config);
  unawaited(player.states.forEach(lastfm.update));
  final listenbrainz = ListenBrainzService(config: config);
  unawaited(player.states.forEach(listenbrainz.update));
  final musicbrainz = MusicBrainzService();
  final wikipedia = WikipediaService();
  final audioDb = TheAudioDbService();
  // The info panels' facts: MusicBrainz, Wikipedia, TheAudioDB and Deezer
  // behind one cache that keeps an answer for a fortnight. It shares the
  // MusicBrainz client, so its rate gate covers the whole app.
  final facts = FactsService(
    musicbrainz: musicbrainz,
    wikipedia: wikipedia,
    audioDb: audioDb,
    cache: CacheStore(dir: config.directory),
  );
  // Where an artist's wordmark comes from: Wikidata's press-kit logo first,
  // then TheAudioDB's, with what it finds kept for two months.
  final artistLogos = ArtistLogoService(
    musicbrainz: musicbrainz,
    wikipedia: wikipedia,
    audioDb: audioDb,
    cache: CacheStore(dir: config.directory),
  );

  // The credentials live in the platform secret store: load them in
  // the background (the legacy plain-text file is migrated into the
  // store and deleted on the first run), then let the integrations
  // that read them pick the values up.
  unawaited(
    config.loadCredentials().then((_) {
      lastfm.refreshStatus();
    }),
  );

  // Sleep stays unblocked until the first play takes the lock.
  unawaited(sleepInhibit.start().catchError((_) {}));

  // Probe the native audio backend before the user plays anything: a
  // missing mpv otherwise fails on first play with console noise and
  // a 20s hang that reads as a freeze. Best-effort; the UI reports it.
  // Phones have no mpv to probe — their player is the platform one — and
  // probing would only ask them to install a Linux package.
  if (isDesktop(platform)) {
    unawaited(_probeAudioBackend(state));
  }

  unawaited(player.restoreSession());
  // The session decides what the feeds are, so the feeds start once it is
  // known: fetching home before the cookie is restored paints anonymous
  // rows that the account's own fetch then replaces, wave after wave. The
  // first run holds them back entirely while the setup is up, so nothing is
  // fetched for the anonymous session the setup is about to replace.
  unawaited(state.loadAuth().then((_) => state.startFeeds()));
  // Hosts with an install flow check at startup; a plain SDK build and
  // iOS never pay for a GitHub round trip they cannot act on.
  if (state.canInstallUpdates) {
    unawaited(state.checkForUpdates());
  }
  runApp(
    NixieTubeApp(
      state: state,
      mpris: mpris,
      discord: discord,
      lastfm: lastfm,
      listenbrainz: listenbrainz,
      facts: facts,
      audioDb: audioDb,
      artistLogos: artistLogos,
    ),
  );
}

/// Probes the native audio backend and reports a failure so playback
/// refuses to start with guidance instead of hanging.
Future<void> _probeAudioBackend(AppState state) async {
  final result = await probeAudioBackend();
  if (result.status == AudioBackendStatus.ok) return;
  final message = result.message;
  if (message == null) return;
  state.reportAudioBackendUnavailable(message);
}

/// Application root.
class NixieTubeApp extends StatelessWidget {
  /// Creates the root that provides `state` and the integrations to everything
  /// below it.
  const NixieTubeApp({
    super.key,
    required this.state,
    required this.mpris,
    required this.discord,
    required this.lastfm,
    this.listenbrainz,
    this.facts,
    this.audioDb,
    this.artistLogos,
    this.systemAccent,
  });

  /// The app's own state: account, navigation, library and the player.
  final AppState state;

  /// The MPRIS service that publishes the player to the desktop's media
  /// controls.
  final MprisService mpris;

  /// The Discord Rich Presence client, whichever transport the platform uses.
  final DiscordPresenceBase discord;

  /// The Last.fm scrobbler, which also publishes what is playing.
  final LastFmService lastfm;

  /// The ListenBrainz scrobbler; null leaves it out of the tree, as a test
  /// would.
  final ListenBrainzService? listenbrainz;

  /// The keyless metadata lookup behind the info panels; null leaves it out
  /// of the tree, as a test would.
  final FactsService? facts;

  /// TheAudioDB lookups: the biography the info panels fall back on and the
  /// wordmark an artist page draws; null leaves them out of the tree.
  final TheAudioDbService? audioDb;

  /// The artist wordmark resolver an artist page asks for addresses; null
  /// leaves it out of the tree, as a test would.
  final ArtistLogoService? artistLogos;

  /// Reads the desktop accent (GTK stylesheet, then the XDG portal).
  /// Injectable so a test can hand the theme a colour without either.
  final Future<Color?> Function()? systemAccent;

  @override
  Widget build(BuildContext context) {
    return MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: state),
        ChangeNotifierProvider.value(value: mpris),
        ChangeNotifierProvider.value(value: discord),
        ChangeNotifierProvider.value(value: lastfm),
        if (listenbrainz case final service?)
          ChangeNotifierProvider.value(value: service),
        if (facts case final service?)
          Provider<FactsService>.value(value: service),
        if (audioDb case final service?)
          Provider<TheAudioDbService>.value(value: service),
        if (artistLogos case final service?)
          Provider<ArtistLogoService>.value(value: service),
      ],
      child: _ThemedApp(systemAccent: systemAccent),
    );
  }
}

/// The themed shell. The [DynamicColorBuilder] must wrap the
/// [MaterialApp]: it fetches the platform accent (XDG portal /
/// GTK theme on Linux) asynchronously and rebuilds exactly here
/// when it lands — [ColorScheme]s cannot travel through the
/// config notifier, so they enter the tree at this boundary.
class _ThemedApp extends StatefulWidget {
  const _ThemedApp({this.systemAccent});

  final Future<Color?> Function()? systemAccent;

  @override
  State<_ThemedApp> createState() => _ThemedAppState();
}

const _accentLog = TaggedLog('accent');

class _ThemedAppState extends State<_ThemedApp> {
  /// Scheme built from the accent read from the desktop itself.
  ColorScheme? _desktopScheme;
  bool _asked = false;

  /// Reads the desktop's accent once, and builds the system scheme from it.
  ///
  /// `dynamic_color` asks GTK, and GTK's answer is only as good as the theme
  /// it resolves: on XWayland — where every Linux session now runs, because
  /// the Wayland surface path freezes on a resize — it either answers
  /// nothing or answers the *theme's* selection colour instead of the one the
  /// wallpaper engine wrote. The stylesheet is that answer's source, so it is
  /// read directly and the plugin is the fallback, not the other way round.
  /// Asking from build is safe: the answer arrives later, and nothing is set
  /// while the frame is built.
  ///
  /// Only a Linux session has a stylesheet or a portal to ask. A phone's
  /// accent arrives through `DynamicColorBuilder` on its own, and on any
  /// other host the lookup would only go looking for files that are not
  /// there — so there the plugin's answer is the whole of it.
  void _readDesktopAccent() {
    if (_asked) return;
    _asked = true;
    final injected = widget.systemAccent;
    final read =
        injected ??
        (supportsSessionAccent(currentPlatform()) ? readSystemAccent : null);
    if (read == null) return;
    unawaited(
      read()
          .then((accent) {
            if (!mounted || accent == null) return;
            _accentLog.i(
              'system accent ${accent.toARGB32().toRadixString(_hexRadix)}',
            );
            setState(() {
              _desktopScheme = ColorScheme.fromSeed(
                seedColor: accent,
                brightness: Brightness.dark,
              );
            });
          })
          .catchError((Object _) {}),
    );
  }

  @override
  Widget build(BuildContext context) {
    return DynamicColorBuilder(
      builder: (lightDynamic, darkDynamic) {
        _readDesktopAccent();

        return _ThemedMaterialApp(darkDynamic: _desktopScheme ?? darkDynamic);
      },
    );
  }
}

/// Publishes the effective [scheme] for non-widget consumers (tray
/// icon) and returns it for [MaterialApp]. Only the tray listens, so
/// publishing mid-build schedules no widget rebuilds.
ColorScheme? _publishScheme(BuildContext context, ColorScheme? scheme) {
  final displayScheme = context.read<AppState>().displayScheme;
  if (displayScheme.value != scheme) displayScheme.value = scheme;

  return scheme;
}

/// The [MaterialApp] itself. Selects the accessibility flags
/// plus every theme setting, so the root rebuilds when any of
/// them flips (theme + skeleton effect) and on nothing else —
/// the frequent progress ticks never rebuild the tree.
class _ThemedMaterialApp extends StatefulWidget {
  const _ThemedMaterialApp({this.darkDynamic});

  /// System dark scheme from [DynamicColorBuilder], or null
  /// when the platform reports no dynamic colors.
  final ColorScheme? darkDynamic;

  @override
  State<_ThemedMaterialApp> createState() => _ThemedMaterialAppState();
}

class _ThemedMaterialAppState extends State<_ThemedMaterialApp> {
  /// One menu coordinator for the whole app: opening a track menu closes
  /// whichever one is already open, so a right-click elsewhere swaps the
  /// menu in the same gesture.
  final _menus = TrackMenuCoordinator();

  @override
  Widget build(BuildContext context) {
    final darkDynamic = widget.darkDynamic;
    final highContrast = context.select<AppState, bool>(
      (s) => s.config.highContrast,
    );
    final reducedMotion = context.select<AppState, bool>(
      (s) => s.config.reducedMotion,
    );
    final themeSource = context.select<AppState, String>(
      (s) => s.config.themeSource,
    );
    final themeSeed = context.select<AppState, int>(
      (s) => s.config.themeSeedColor,
    );
    final themePrimary = context.select<AppState, int?>(
      (s) => s.config.themePrimaryOverride,
    );
    final themeSecondary = context.select<AppState, int?>(
      (s) => s.config.themeSecondaryOverride,
    );
    final themeTertiary = context.select<AppState, int?>(
      (s) => s.config.themeTertiaryOverride,
    );
    final themeSurface = context.select<AppState, int?>(
      (s) => s.config.themeSurfaceOverride,
    );
    final rememberedSystem = context.select<AppState, int?>(
      (s) => s.config.themeSystemPrimary,
    );
    // Remember the live desktop accent for the next cold start: the
    // tray/window icon renders before this async fetch lands, so
    // without the remembered value it would start on the built-in
    // fallback every launch. Writes only on change; `set` itself
    // never notifies, so no build loop.
    if (darkDynamic != null) {
      final live = darkDynamic.primary.toARGB32();
      if (rememberedSystem != live) {
        context.read<AppState>().config.themeSystemPrimary = live;
      }
    }
    // The launcher icon follows the same platform accent (an alias per hue
    // bucket; see sys/app_icon.dart). The remembered value covers a cold
    // start's first frames; with neither value, the red default applies.
    unawaited(
      syncLauncherIcon(
        darkDynamic?.primary ??
            (rememberedSystem == null ? null : Color(rememberedSystem)),
      ),
    );
    final theme = buildTheme(
      highContrast: highContrast,
      scheme: _publishScheme(
        context,
        resolveColorScheme(
          source: ThemeSource.fromKey(themeSource),
          seedColor: themeSeed,
          systemDark: darkDynamic,
          rememberedSystemPrimary: rememberedSystem,
          primaryOverride: themePrimary,
          secondaryOverride: themeSecondary,
          tertiaryOverride: themeTertiary,
          surfaceOverride: themeSurface,
        ),
      ),
      // Suspended clear of the player bar on a wide window; on a phone the
      // bar sits at the bottom of the screen instead, just clear of the edge,
      // because the navigation bar and the transport are the system's and
      // the player's to own there (and Android takes its news as a toast).
      snackBarBottomInset: isCompactLayout(context)
          ? snackBarEdge
          : playerBarHeight +
                MediaQuery.viewPaddingOf(context).bottom +
                snackBarEdge,
    );
    Widget buildHome() => _SkeletonConfig(
      reducedMotion: reducedMotion,
      child: const Scaffold(body: AppShell()),
    );

    return MaterialApp(
      title: 'NixieTube',
      theme: theme,
      // The menu coordinator sits above the navigator, so every track
      // row and rail card can swap the open menu in one gesture.
      //
      // The overlay style is an AnnotatedRegion (not a one-shot
      // SystemChrome call) so it participates in the per-frame
      // hit-test: MaterialApp, Scaffolds and AppBars can re-apply their
      // default light/dark style, but this region stays on top and
      // keeps the status and navigation bars transparent. The builder
      // sits below the app's AnimatedTheme, so the brightness (and
      // therefore the icon colours) follows the live theme.
      builder: (context, child) {
        final isDark = Theme.of(context).brightness == Brightness.dark;

        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle(
            statusBarColor: Colors.transparent,
            statusBarIconBrightness: isDark
                ? Brightness.light
                : Brightness.dark,
            statusBarBrightness: isDark ? Brightness.dark : Brightness.light,
            systemNavigationBarColor: Colors.transparent,
            systemNavigationBarDividerColor: Colors.transparent,
            systemNavigationBarContrastEnforced: false,
            systemNavigationBarIconBrightness: isDark
                ? Brightness.light
                : Brightness.dark,
          ),
          child: JsSolverHost(
            child: TrackMenuScope(
              coordinator: _menus,
              child: child ?? const SizedBox.shrink(),
            ),
          ),
        );
      },
      home: buildHome(),
      // A cold start through a deep link (e.g. the Discord OAuth2
      // callback discord-<appId>://authorize/callback?code=…) arrives
      // from the platform as a pushed route with no generator, which
      // would throw "Could not find a generator for route". Show the
      // normal home instead and hand the URI to the link handler —
      // app_links delivers the same link through its own stream.
      onUnknownRoute: (settings) {
        // Deep-link route pushes are a platform side effect, not real
        // navigation: render home for a frame, then drop the route so
        // the stack (and the back button) stay clean.
        return MaterialPageRoute(
          settings: settings,
          builder: (context) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (context.mounted) Navigator.of(context).pop();
            });

            return buildHome();
          },
        );
      },
    );
  }

  @override
  void dispose() {
    _menus.dispose();
    super.dispose();
  }
}

/// Applies the skeleton shimmer (or a static solid placeholder under
/// reduced motion) around [child].
///
/// The OS "Reduce Motion" flag is OR-ed with the in-app toggle:
/// [MediaQuery.maybeReduceMotionOf] rebuilds this widget when the system
/// setting flips, so the shimmer stops without an app restart. This keeps
/// the skeleton effect consistent with `motionDuration` in `a11y.dart`,
/// which honors the same flag for every other animation.
class _SkeletonConfig extends StatelessWidget {
  const _SkeletonConfig({required this.reducedMotion, required this.child});

  /// The in-app reduced-motion toggle.
  final bool reducedMotion;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final reduced =
        reducedMotion || (MediaQuery.maybeReduceMotionOf(context) ?? false);

    return SkeletonizerConfig(
      // One shimmer for every skeleton in the app (home feed, artwork
      // tiles, …); reduced motion swaps it for a static solid
      // placeholder, so the bones stay and the movement goes.
      data: SkeletonizerConfigData(
        // Resolver form (the plain `effect` is deprecated in
        // skeletonizer 3): brightness is ignored — the app is
        // dark-only, so every skeleton shares the one shimmer.
        effectResolver: (_) => skeletonEffect(reduced: reduced),
      ),
      child: child,
    );
  }
}
