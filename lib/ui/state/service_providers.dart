// The app's long-lived services as Riverpod providers.
//
// Each provider builds its service from the providers it depends on (or a
// test overrides it with a fake) and disposes it with `ref.onDispose`. The
// root container in `main` therefore needs no overrides: reading a service
// constructs the real object exactly once.

import 'dart:async' show unawaited;
import 'dart:ui' show Color;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:nixietube/core/artwork/artwork_store.dart';
import 'package:nixietube/core/innertube/inner_tube.dart';
import 'package:nixietube/core/innertube/stream_resolver.dart';
import 'package:nixietube/core/player/audio_cache.dart';
import 'package:nixietube/core/player/downloads.dart';
import 'package:nixietube/core/player/just_audio_player_engine.dart';
import 'package:nixietube/core/player/player_controller.dart';
import 'package:nixietube/core/player/stream_proxy.dart';
import 'package:nixietube/database/local_cache.dart';
import 'package:nixietube/sys/artist_logo.dart';
import 'package:nixietube/sys/discord.dart';
import 'package:nixietube/sys/discord_sdk_mobile.dart';
import 'package:nixietube/sys/facts.dart';
import 'package:nixietube/sys/lastfm.dart';
import 'package:nixietube/sys/listenbrainz.dart';
import 'package:nixietube/sys/mpris.dart';
import 'package:nixietube/sys/musicbrainz.dart';
import 'package:nixietube/sys/paths.dart' show downloadsDirPath;
import 'package:nixietube/sys/platform_features.dart';
import 'package:nixietube/sys/spotify_canvas.dart';
import 'package:nixietube/sys/sys_config.dart';
import 'package:nixietube/sys/theaudiodb.dart';
import 'package:nixietube/sys/updater.dart';
import 'package:nixietube/sys/wikipedia.dart';
import 'package:nixietube/ui/widgets/spotify_login_dialog.dart'
    show fetchSpotifyWebTokenViaWebView;
import 'package:url_launcher/url_launcher.dart' show LaunchMode, launchUrl;

/// The persisted settings and credentials.
final appConfigurationProvider = Provider<SysConfig>((ref) => SysConfig());

/// The Drift-backed local metadata database.
///
/// In the live app `main` opens the on-disk database, migrates any legacy JSON
/// caches into it, and overrides this provider on the root container. Tests
/// that omit an override receive an isolated in-memory database.
final localCacheProvider = Provider<LocalCache>((ref) {
  final cache = LocalCache.inMemory();
  ref.onDispose(() {
    unawaited(cache.close());
  });

  return cache;
});

/// The InnerTube client, sharing one session across the app.
final innerTubeProvider = Provider<InnerTube>((ref) {
  final tube = InnerTube(localCache: ref.watch(localCacheProvider));
  ref.onDispose(tube.close);

  return tube;
});

/// Disk-cached artwork bytes and rendered crops.
final artworkStoreProvider = Provider<ArtworkStore>((ref) {
  final store = ArtworkStore();
  ref.onDispose(store.close);

  return store;
});

/// The updater that checks GitHub releases and installs them.
final appUpdatesProvider = Provider<Updater>((ref) => Updater());

/// Opens an external URL with the platform's browser.
final openUrlProvider = Provider<Future<void> Function(String)>(
  (ref) =>
      (url) => launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication),
);

/// Resolves a fresh progressive URL for the loopback proxy's range splicer.
Future<String?> _freshRawUrlFor(StreamResolver resolver, String videoId) async {
  final stream = await resolver.resolve(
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

/// Attaches the loopback proxy to [cache] and [resolver] during app startup.
void bindStreamProxy({
  required AudioCache cache,
  required StreamResolver resolver,
}) {
  StreamProxy.instance.cache = cache;
  StreamProxy.instance.resolveFresh = (videoId) =>
      _freshRawUrlFor(resolver, videoId);
}

/// Resolves playable streams through the InnerTube player endpoint.
final streamResolverProvider = Provider<StreamResolver>((ref) {
  final config = ref.watch(appConfigurationProvider);
  final tube = ref.watch(innerTubeProvider);
  final resolver = StreamResolver(
    auth: tube.auth,
    authProvider: () => tube.auth,
    quality: () => config.audioQuality,
  );
  ref.onDispose(resolver.close);

  return resolver;
});

/// The disk-backed audio cache and the loopback proxy's fresh-URL resolver.
final audioCacheProvider = Provider<AudioCache>((ref) {
  final config = ref.watch(appConfigurationProvider);
  final resolver = ref.watch(streamResolverProvider);
  final cache = AudioCache(
    resolveUrl: (videoId) => _freshRawUrlFor(resolver, videoId),
    resolveHlsUrl: (videoId) async => (await resolver.resolveHls(videoId))?.url,
    isEnabled: () => config.audioCacheEnabled,
    maxBytes: () => config.audioCacheMb * 1024 * 1024,
    downloadsDirPath: downloadsDirPath(),
  );
  ref.onDispose(cache.close);

  return cache;
});

/// The app's player controller, built once from the app's services.
///
/// `main` and tests override it with the same instance passed to `AppState`.
final playerControllerProvider = Provider<PlayerController>((ref) {
  final config = ref.watch(appConfigurationProvider);
  final cache = ref.watch(audioCacheProvider);
  final resolver = ref.watch(streamResolverProvider);
  final player = PlayerController(
    engine: JustAudioPlayerEngine(),
    tube: ref.watch(innerTubeProvider),
    resolveStream: resolver.resolve,
    refreshStream: resolver.refreshVisitor,
    resetStream: resolver.reset,
    resolveHlsStream: resolver.resolveHls,
    resolveFailure: () => resolver.lastFailure,
    createEngine: JustAudioPlayerEngine.new,
    downloadTrack: cache.download,
    downloadAhead: () => config.audioDownloadAhead,
    cachedUrlFor: (videoId) async => cache.isCached(videoId)
        ? await StreamProxy.instance.cachedUrl(videoId)
        : null,
    isCached: cache.isCached,
    seamlessPlayback: () => config.seamlessPlayback,
    trackGapMs: () => config.trackGapMs,
    attenuationDb: () => config.audioAttenuationDb.toDouble(),
    normalizeLoudness: () => config.loudnessNormalization,
    normalizationLevel: () => config.normalizationLevel,
    maxBoostDb: () => engineMaxBoostDb(currentPlatform()),
    fixedUnityVolume: !supportsVolumeSlider(currentPlatform()),
    cachedLoudnessFor: cache.readLoudness,
    onLoudnessResolved: cache.saveLoudness,
  );
  ref.onDispose(player.dispose);

  return player;
});

/// The downloaded and in-flight songs the menus and settings read.
final downloadsProvider = Provider<Downloads>((ref) {
  final downloads = Downloads(ref.watch(audioCacheProvider));
  ref.onDispose(downloads.dispose);

  return downloads;
});

/// Shared MusicBrainz client so every caller shares the one rate-limit queue.
final musicBrainzServiceProvider = Provider<MusicBrainzService>(
  (ref) => MusicBrainzService(),
);

/// Shared Wikipedia REST client used by the info panels and logo lookups.
final wikipediaServiceProvider = Provider<WikipediaService>(
  (ref) => WikipediaService(),
);

/// The keyless metadata lookup behind the info panels.
final factsServiceProvider = Provider<FactsService>((ref) {
  final localCache = ref.watch(localCacheProvider);
  final musicbrainz = ref.watch(musicBrainzServiceProvider);
  final wikipedia = ref.watch(wikipediaServiceProvider);
  final audioDb = ref.watch(audioDbServiceProvider);

  return FactsService(
    musicbrainz: musicbrainz,
    wikipedia: wikipedia,
    audioDb: audioDb,
    localCache: localCache,
  );
});

/// TheAudioDB lookups: the biography the info panels fall back on and the
/// wordmark an artist page draws.
final audioDbServiceProvider = Provider<TheAudioDbService>(
  (ref) => TheAudioDbService(),
);

/// The Spotify Canvas lookup service backed by the saved `sp_dc` session.
final spotifyCanvasServiceProvider = Provider<SpotifyCanvasService>((ref) {
  final service = SpotifyCanvasService(
    config: ref.watch(appConfigurationProvider),
    fetchWebToken: supportsEmbeddedLogin(currentPlatform())
        ? fetchSpotifyWebTokenViaWebView
        : null,
  );
  ref.onDispose(service.close);

  return service;
});

/// Tracks whether a live Spotify Canvas video is currently displayed in the
/// desktop Now Playing stage so the player bar can show the track identity
/// instead of placing text over the video.
class DesktopCanvasActive extends Notifier<bool> {
  @override
  bool build() => false;

  /// Updates whether a desktop Canvas video is currently visible.
  void setActive(bool value) {
    if (state != value) state = value;
  }
}

/// Whether a live Spotify Canvas video is currently visible in the desktop
/// Now Playing view.
final desktopCanvasActiveProvider = NotifierProvider<DesktopCanvasActive, bool>(
  DesktopCanvasActive.new,
);

/// Tracks the active desktop Spotify Canvas 5x5 palette so the bottom player
/// bar accent follows the live video instead of staying on the cover art.
class DesktopCanvasPalette extends Notifier<List<Color>?> {
  @override
  List<Color>? build() => null;

  /// Updates the active Canvas palette, or clears it to fall back to cover art.
  void setPalette(List<Color>? value) {
    if (state != value) state = value;
  }
}

/// The active desktop Spotify Canvas 5x5 palette, or null when none is shown.
final desktopCanvasPaletteProvider =
    NotifierProvider<DesktopCanvasPalette, List<Color>?>(
      DesktopCanvasPalette.new,
    );

/// Tracks whether the desktop host window is currently visible (not hidden to
/// the tray, minimized, or occluded) so Canvas decoding pauses even on Linux
/// compositors that do not emit Flutter `AppLifecycleState` events.
class DesktopWindowVisible extends Notifier<bool> {
  @override
  bool build() => true;

  /// Updates the tracked desktop window visibility.
  void setVisible(bool value) {
    if (state != value) state = value;
  }
}

/// Whether the desktop host window is currently visible.
final desktopWindowVisibleProvider =
    NotifierProvider<DesktopWindowVisible, bool>(DesktopWindowVisible.new);

/// The artist wordmark resolver an artist page asks for addresses.
final artistLogoServiceProvider = Provider<ArtistLogoService>((ref) {
  final localCache = ref.watch(localCacheProvider);
  final musicbrainz = ref.watch(musicBrainzServiceProvider);
  final wikipedia = ref.watch(wikipediaServiceProvider);
  final audioDb = ref.watch(audioDbServiceProvider);

  return ArtistLogoService(
    musicbrainz: musicbrainz,
    wikipedia: wikipedia,
    audioDb: audioDb,
    localCache: localCache,
  );
});

/// The ListenBrainz scrobbler.
final listenBrainzServiceProvider = Provider<ListenBrainzService>((ref) {
  final service = ListenBrainzService(
    config: ref.watch(appConfigurationProvider),
  );
  final player = ref.watch(playerControllerProvider);
  final subs = player.states.listen(service.update);
  ref.onDispose(() {
    unawaited(subs.cancel());
    service.dispose();
  });

  return service;
});

/// The Last.fm scrobbler, which also publishes what is playing.
final lastfmServiceProvider = Provider<LastFmService>((ref) {
  final service = LastFmService(config: ref.watch(appConfigurationProvider));
  final player = ref.watch(playerControllerProvider);
  final subs = player.states.listen(service.update);
  ref.onDispose(() {
    unawaited(subs.cancel());
    service.dispose();
  });

  return service;
});

/// The MPRIS service as a Riverpod provider.
final mprisServiceProvider = Provider<MprisService>((ref) {
  final mpris = MprisService(
    controller: ref.watch(playerControllerProvider),
    artworkStore: ref.watch(artworkStoreProvider),
  );
  ref.onDispose(mpris.dispose);

  return mpris;
});

/// The Discord Rich Presence client, whichever transport the platform uses.
final discordServiceProvider = Provider<DiscordPresenceBase>((ref) {
  final platform = currentPlatform();
  final config = ref.watch(appConfigurationProvider);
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
  final player = ref.watch(playerControllerProvider);
  final subs = player.states.listen(discord.update);
  ref.onDispose(() {
    unawaited(subs.cancel());
    discord.dispose();
  });

  return discord;
});
