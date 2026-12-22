// Playback queue ownership.
//
// Resolves stream URLs, drives the [PlayerEngine], polls position via a
// ticker, retries dying streams with a bounded budget, and persists/restores
// sessions. Stale async work is fenced by an incrementing play token.
// No Flutter imports: safe to reuse under any frontend.

import 'dart:async';
import 'dart:convert';
import 'dart:io' show Directory, File;
import 'dart:isolate';
import 'dart:math' show Random, log, pow;

import 'package:nixietube/core/innertube/inner_tube.dart';
import 'package:nixietube/core/innertube/stream_resolver.dart';
import 'package:nixietube/core/innertube/track_merge.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/core/models/stream_quality.dart';
import 'package:nixietube/core/player/player_engine.dart';
import 'package:nixietube/core/player/player_state.dart';
import 'package:nixietube/sys/atomic_io.dart';
import 'package:nixietube/sys/paths.dart';

/// Volume the player starts at, as a percentage of the maximum, when the
/// saved record carries none.
const _defaultVolume = 80;

/// The decibel scale's base and the divisor under it: an amplitude change of
/// `db` is `10^(db/20)`.
const _decibelBase = 10;
const _decibelDivisor = 20;

/// The absolute most loudness normalisation may move a track, in dB, in
/// either direction. Past this a cut would bury a very loud master, and a
/// boost would drive a very quiet one into its own peaks — nothing in this
/// stack limits those, so the correction never exceeds this. The effective
/// cap on a given host is usually lower: see `PlayerController._normalizationCapDb`.
const _maxNormalizationGainDb = 12.0;

/// Target headroom below full scale on every normalised track, in dB. All
/// tracks sit at this offset before their own correction is applied, which
/// leaves room above them for boosts to land under the host's ceiling.
/// Six dB is half amplitude: enough headroom to be useful without burying
/// the overall level. The effective reserve on a given host can be lower
/// when the absolute cap limits the total range — see
/// `PlayerController._normalizationReserveDb`.
const _targetReserveDb = 6.0;

/// The furthest [PlayerController.engineVolume] can go: a full slider under
/// the loudest correction the normaliser allows, `100 × 10^(12/20)` ≈ 398.
/// The engine bounds it again to what the host's player takes
/// (`engineVolumeCeiling`), so this is only the request's own ceiling.
const _maxEngineVolume = 399;

/// Shift that puts the clamp ceiling out of reach: 2^62 ms is longer than
/// any track, so only a real catalog duration can win the clamp.
const _unboundedCeilingShift = 62;

/// Mid-stream resume attempts before surfacing the error.
const maxStreamRetries = 2;

/// Back-to-back finish events closer than this belong to the same natural
/// ending (duplicate backend delivery, not a new one). Real songs are
/// orders of magnitude longer; manual seeks bypass the check.
const finishDebounce = Duration(seconds: 3);

/// Upper bound for one engine open attempt. A dead edge can blackhole
/// the TCP connect (no RST), in which case MPV never answers and the
/// track would spin forever with no error and no recovery. Normal
/// opens take seconds; exceeding this means the open is hung.
const playOpenTimeout = Duration(seconds: 20);

/// Position ticker cadence while playing.
const tickerInterval = Duration(milliseconds: 500);

/// How near the previous track's last position a read has to be to count as
/// that track's tail rather than the new one's progress.
///
/// A poll either side, no more: the backend keeps reporting the outgoing
/// position for one read, two at most, and a window wide enough to cover
/// the middle of the new track hides its progress instead of the tail.
const staleTailSlackMs = 1500;

/// How many polls after a track change may be swallowed as the outgoing
/// tail.
///
/// The cap is what keeps the guard from pinning the bar at 0:00: a skip two
/// seconds into a song used to leave a floor low enough that every position
/// the new track could reach counted as "near the tail", and the guard never
/// let go.
const staleTailHideReads = 2;

/// Below this, a read is the new track starting, not the old one's tail: the
/// guard holds until playback has actually got going.
const staleTailArmBelowMs = 2000;

/// Below this position, previous restarts the track instead of going back.
const previousRestartThresholdMs = 3000;

/// How many played positions shuffle previous() can walk back.
const shuffleHistorySize = 200;

/// How long a seek target is held before the engine position wins.
const seekSettleTimeout = Duration(seconds: 6);

/// Engine positions within this window count as arrived after a seek.
const seekArrivalToleranceMs = 1000;

/// How long a seek is given before it is asked for again.
///
/// A seek handed to the backend too early — while it is still opening the
/// stream — is dropped there without a word: the bar showed the position the
/// user picked while the stream kept playing from where it was. Re-asking is
/// a no-op when the first seek is merely slow, so the window is short.
const seekRetryAfter = Duration(milliseconds: 1200);

/// How many times a seek that never arrived is asked for again before the
/// engine position wins.
const maxSeekRetries = 2;

/// Engine positions at or below this count as a restarted track right
/// after a fresh start (the real position is ~0 there).
const freshPositionThresholdMs = 1500;

/// Outer bound for the fresh-start hold: a frozen engine still wins
/// eventually instead of pinning the slider at 0 forever.
const freshPositionTimeout = Duration(seconds: 6);

/// Serializable queue, persisted across restarts.
///
/// The position lives beside it in a [SessionCursor]: the queue is immutable
/// while playback advances, so rewriting it on the save clock was the whole
/// cost of the old single-file save — megabytes encoded inside a worker and
/// copied to it, four times a minute, for a position that had moved.
class SessionData {
  /// Builds a queue record, stamped with `version` so a saved file can be read
  /// back by a later shape.
  const SessionData({this.version = 1, this.queue = const []});

  /// Reads the record back, falling back to an empty queue for anything a
  /// damaged file leaves out.
  factory SessionData.fromJson(Map<String, dynamic> json) => SessionData(
    version: (json['version'] as num?)?.toInt() ?? 1,
    queue: ((json['queue'] as List?) ?? [])
        .whereType<Map<dynamic, dynamic>>()
        .map((e) => Track.fromJson(e.map((k, v) => MapEntry(k.toString(), v))))
        .toList(),
  );

  /// Shape of the saved record: bumped when the fields below change meaning.
  final int version;

  /// The queue in play order, empty when nothing was saved.
  final List<Track> queue;

  /// Encodes the record for the queue file.
  Map<String, dynamic> toJson() => {
    'version': version,
    'queue': queue.map((t) => t.toJson()).toList(),
  };
}

/// Where the saved queue was left: its track, the position in it and the
/// volume. Tens of bytes, so it is rewritten freely.
///
/// The track is named by id, not only by index. The queue file is written on
/// its own schedule, so a crash can leave the two disagreeing, and an id the
/// queue no longer holds is a straight answer — start at the top — where a
/// stale index would silently point at a different record.
class SessionCursor {
  /// Records where playback was left; the defaults describe a session that
  /// never got past the top of the queue.
  const SessionCursor({
    this.version = 2,
    this.videoId = '',
    this.index = -1,
    this.positionMs = 0,
    this.volume = 80,
  });

  /// Reads the record back, defaulting every field a damaged file leaves out.
  factory SessionCursor.fromJson(Map<String, dynamic> json) => SessionCursor(
    version: (json['version'] as num?)?.toInt() ?? 1,
    videoId: (json['videoId'] as String?) ?? '',
    index: (json['index'] as num?)?.toInt() ?? -1,
    positionMs: (json['positionMs'] as num?)?.toInt() ?? 0,
    volume: (json['volume'] as num?)?.toInt() ?? _defaultVolume,
  );

  /// The cursor carried by a pre-split session file, whose record held the
  /// queue and the position together.
  factory SessionCursor.fromLegacy(Map<String, dynamic> json) {
    final queue = SessionData.fromJson(json).queue;
    final index = (json['index'] as num?)?.toInt() ?? -1;

    return SessionCursor(
      videoId: index >= 0 && index < queue.length ? queue[index].videoId : '',
      index: index,
      positionMs: (json['positionMs'] as num?)?.toInt() ?? 0,
      volume: (json['volume'] as num?)?.toInt() ?? _defaultVolume,
    );
  }

  /// Shape of the saved record: bumped when the fields below change meaning.
  final int version;

  /// Id of the track that was playing, empty when none was.
  final String videoId;

  /// Its place in the saved queue, or -1 when it is not there.
  final int index;

  /// How far into the track playback was, in milliseconds.
  final int positionMs;

  /// Player volume as a percentage of the maximum, 0 to 100.
  final int volume;

  /// Encodes the record for the cursor file.
  Map<String, dynamic> toJson() => {
    'version': version,
    'videoId': videoId,
    'index': index,
    'positionMs': positionMs,
    'volume': volume,
  };
}

/// Reads a saved session from disk: the queue, and where it was left.
///
/// Runs on a worker isolate, so it is top-level and takes paths rather than
/// reaching into the controller. A cursor that still carries a `queue` is a
/// pre-split session file, so it is read as both halves; the next save
/// rewrites the pair in the current shape.
({List<Track> queue, SessionCursor cursor})? readSavedSession(
  String queuePath,
  String cursorPath,
) {
  try {
    Map<String, dynamic>? read(String path) {
      final file = File(path);
      if (!file.existsSync()) return null;
      final decoded = jsonDecode(file.readAsStringSync());

      return decoded is Map ? decoded.cast<String, dynamic>() : null;
    }

    final cursorJson = read(cursorPath);
    final legacy = cursorJson != null && cursorJson['queue'] is List;
    final queueJson = legacy ? cursorJson : read(queuePath);
    if (queueJson == null) return null;
    final queue = SessionData.fromJson(queueJson).queue;

    return (
      queue: queue,
      cursor: legacy
          ? SessionCursor.fromLegacy(cursorJson)
          : SessionCursor.fromJson(cursorJson ?? const {}),
    );
  } on Object catch (_) {
    return null;
  }
}

/// Writes a saved session: the queue when it changed, always the cursor.
///
/// Top-level rather than a closure written inside the save chain, because a
/// closure carries its enclosing frame: the chain's frame holds the future it
/// is running for, and an isolate refuses to copy one. From here the message
/// is the queue and nothing else.
Future<void> writeSavedSession({
  required ({String path, List<Track> queue})? queue,
  required String cursorPath,
  required Map<String, dynamic> cursor,
}) async {
  if (queue != null) {
    // Expanding a queue to JSON maps is the expensive half, and it belongs in
    // the worker: a 5000-track playlist is tens of thousands of maps.
    final payload = queue;
    await Isolate.run(
      () => writeAtomicSync(
        payload.path,
        jsonEncode(SessionData(queue: payload.queue).toJson()),
      ),
    );
  }
  // Tens of bytes: cheaper to write here than to hand a worker a closure and
  // wait a millisecond for the spawn.
  writeAtomicSync(cursorPath, jsonEncode(cursor));
}

/// Owns the playback queue and exposes it as a [PlayerState] stream.
class PlayerController implements PlayerEngineListener {
  /// Takes the engine it drives and the catalogue it resolves streams
  /// through; the remaining arguments are the seams a test or the app fills
  /// in, and each falls back to the real thing when left null.
  PlayerController({
    required PlayerEngine engine,
    required InnerTube tube,
    Future<ResolvedStream?> Function(String videoId)? resolveStream,
    Future<void> Function()? refreshStream,
    Future<void> Function()? resetStream,
    Future<ResolvedStream?> Function(String videoId)? resolveHlsStream,
    PlayerEngine Function()? createEngine,
    Future<void> Function(String videoId)? downloadTrack,
    int Function()? downloadAhead,
    Future<String?> Function(String videoId)? cachedUrlFor,
    bool Function(String videoId)? isCached,
    ResolveFailure Function()? resolveFailure,
    bool Function()? seamlessPlayback,
    int Function()? trackGapMs,
    double Function()? attenuationDb,
    bool Function()? normalizeLoudness,
    int Function()? volumeCeilingPercent,
    Random? random,
    String? configDirPath,
    this.playTimeout = playOpenTimeout,
  }) {
    _engine = engine;
    _tube = tube;
    _resetStream = resetStream;
    _createEngine = createEngine;
    _downloadTrack = downloadTrack;
    _downloadAhead = downloadAhead;
    _cachedUrlFor = cachedUrlFor;
    _isCached = isCached;
    _resolveFailure = resolveFailure;
    _resolveHlsStream = resolveHlsStream;
    _seamlessPlayback = seamlessPlayback;
    _trackGapMs = trackGapMs;
    _attenuationDb = attenuationDb;
    _normalizeLoudness = normalizeLoudness;
    _volumeCeilingPercent = volumeCeilingPercent;
    if (resolveStream != null) {
      _resolveStream = resolveStream;
      _refreshStream = refreshStream;
    } else {
      final resolver = StreamResolver();
      _resolveStream = resolver.resolve;
      _refreshStream = refreshStream ?? resolver.refreshVisitor;
      _resetStream ??= resolver.reset;
    }
    _random = random ?? Random();
    _configDirPath = configDirPath;
    _applyGain();
    _engine.addListener(this);
  }

  /// Per-attempt ceiling for engine opens (see [playOpenTimeout]).
  /// Injectable for tests; production always uses the default.
  final Duration playTimeout;

  /// Set by the startup probe when the native audio backend cannot be
  /// used (missing mpv/libmpv). Every start path then fails instantly
  /// with guidance instead of spinning until [playTimeout].
  bool backendUnavailable = false;

  /// User-facing explanation for [backendUnavailable].
  String backendUnavailableReason = '';

  late PlayerEngine _engine;
  late final InnerTube _tube;
  late final Future<ResolvedStream?> Function(String videoId) _resolveStream;

  /// Forces the stream source to drop cached visitor/session state before
  /// the next resolve. Null for injected test resolvers.
  late final Future<void> Function()? _refreshStream;

  /// Drops all HTTP-side stream state (pooled connections, visitor id),
  /// mirroring an app restart. Null disables that half of last-resort
  /// recovery (e.g. under test doubles).
  Future<void> Function()? _resetStream;

  /// Builds a fresh engine for last-resort recovery, mirroring an app
  /// restart for the native backend (fresh handle: DNS, pooled
  /// connections, demuxer state). Null disables engine recycling.
  PlayerEngine Function()? _createEngine;

  /// Asks the audio cache to download a track, so the queue keeps playing
  /// once the connection stops answering. Null when caching is disabled
  /// (or under test doubles).
  Future<void> Function(String videoId)? _downloadTrack;

  /// How many queue rows past the playing one to download, consulted on
  /// each pass so the Settings slider applies without a restart. Null
  /// falls back to [_prefetchLookahead].
  int Function()? _downloadAhead;

  /// The loopback address that serves a track from disk, or null when it is
  /// not downloaded. A row this answers for is opened without a resolve at
  /// all: a downloaded track has to play with the network down, and
  /// resolving the signed URL is the step that needs it.
  Future<String?> Function(String videoId)? _cachedUrlFor;

  /// Whether a track is on disk. Synchronous, because the queue is walked
  /// with it when a row cannot be opened.
  bool Function(String videoId)? _isCached;

  /// Why the resolver's last attempt came back empty. Null falls back to the
  /// general "no playable stream", which is honest about not knowing.
  ResolveFailure Function()? _resolveFailure;

  /// Resolves a track's HLS manifest, the way past an edge that cuts its
  /// progressive stream mid-track. Null under doubles that do not offer one.
  Future<ResolvedStream?> Function(String videoId)? _resolveHlsStream;

  /// The track whose mid-track HLS recovery was already attempted, so a
  /// wall hit again does not reopen it in a loop. Reset when a row starts.
  String? _hlsTriedFor;

  /// Live reads of the track-boundary settings: the player asks them at each
  /// handoff, so switching them applies to the next boundary, not a restart.
  bool Function()? _seamlessPlayback;
  int Function()? _trackGapMs;

  /// Live reads of the output settings: a global trim in dB, and whether a
  /// track's own loudness is corrected for. Both are applied to the engine
  /// volume rather than to the state's volume, so the slider still shows
  /// what the user set.
  double Function()? _attenuationDb;
  bool Function()? _normalizeLoudness;

  /// The host player's own amplitude ceiling as a percentage (see
  /// `engineVolumeCeiling`): 100 where the player stops at unity, more
  /// where it amplifies. Null leaves the correction unbounded by reserve.
  int Function()? _volumeCeilingPercent;

  /// Most rows [_downloadAhead] may ask for, matching the Settings
  /// slider's top step.
  static const _maxDownloadAhead = 10;

  /// Rows a failed open may move past before the queue stops on the error.
  static const _maxOpenFailures = 3;

  /// How many rows the current open has already moved past after failing,
  /// so a queue that cannot play anything stops instead of walking itself.
  /// A track that opens, or a row the user picks, starts the count over.
  int _openFailures = 0;

  /// The queue row queued behind the playing one inside the player, and
  /// the URL it was queued as. One player holds both entries, so the
  /// backend hands over to the next track without closing the audio
  /// device (and a skip that lands on it is a seek, not an open).
  String? _windowVideoId;
  String? _windowUrl;

  /// The URL the playing entry was opened with, for a repeat that reuses
  /// it instead of resolving the same track again.
  String? _loadedUrl;
  late final Random _random;
  late final String? _configDirPath;

  PlayerState _state = const PlayerState();
  final _states = StreamController<PlayerState>.broadcast(sync: true);

  /// True while `_states.add` is mid-delivery to listeners. A listener
  /// (e.g. `AppState._onPlayerState`) can synchronously call back into
  /// `_update` — via `updateTrackRatings` — while we are firing, which
  // would re-enter the broadcast controller and throw.
  bool _firing = false;

  Timer? _ticker;

  /// How often a playing session is written back to disk, in ms.
  static const _sessionSaveIntervalMs = 15000;

  /// Fencing token: stale resolve/ticker work aborts when it no longer matches.
  int _playToken = 0;

  /// Whether the listener wants audio to continue. Unlike [PlayerState.playing],
  /// this stays true while a stream buffers, and recovery checks it after
  /// every await so an explicit pause is never undone by a retry.
  bool _playbackRequested = false;
  int _lastSessionSaveMs = 0;

  /// Serializes background session saves so they land on disk in order.
  Future<void> _saveChain = Future.value();

  /// The queue list last handed to the queue file. A skip, a tick or a
  /// rating replaces the state *around* the list, so identity is the whole
  /// test for "the queue changed".
  List<Track>? _savedQueue;

  /// The session restore currently reading from disk, if any. Startup
  /// restores unawaited and a media-session resumption request can arrive
  /// while that read is in flight; both join this one flight instead of
  /// racing two reads (or applying the restore twice around a user skip).
  Future<bool>? _restoreFlight;

  // Video id the engine actually has loaded. A restored session sets player
  // state without touching the engine, so resume must detect the mismatch
  // and start fresh instead of resuming an empty engine.
  String? _loadedVideoId;

  /// Where the first open after [restoreSession] must seek: the saved
  /// position of [_resumeVideoId].
  ///
  /// The restored state shows the saved position, but nothing sought after
  /// an open, so pressing play restarted the song at 0:00 and snapped the
  /// bar back — on every launch.
  String? _resumeVideoId;
  int _resumeAtMs = 0;

  /// Consecutive mid-stream retry attempts for the current track (max 2).
  int _streamRetries = 0;

  /// Whether the current failure episode already spent its backend
  /// restart. Reset on every explicit start; a recycled backend that
  /// still fails surfaces the error instead of looping restarts.
  bool _recycledForEpisode = false;

  /// Last consumed natural finish, for duplicate-delivery debouncing.
  DateTime? _lastFinishAt;

  /// Most recent seek target, held until the engine position arrives.
  int? _pendingSeekTargetMs;

  /// Time the pending seek was issued, for the 6s settle timeout and the
  /// re-ask window.
  DateTime? _pendingSeekAt;

  /// How many times the pending seek has been asked for again because the
  /// engine never moved to it.
  int _pendingSeekRetries = 0;

  /// Seek asked for while a stream was still opening.
  ///
  /// The open replaces the player's whole window, so a seek issued while it
  /// is in flight is dropped by the backend. Holding the target here applies
  /// it the moment the open lands, instead of leaving the bar on a position
  /// the engine never took.
  int? _seekDuringOpenMs;

  /// Fresh-start guard: right after a new track opens, the engine
  /// briefly keeps reporting the previous track's position. While set,
  /// the ticker holds 0 instead of publishing those stale reads
  /// (which would teleport the slider to the old spot and sweep back).
  /// Cleared once the engine demonstrably restarts (position back near
  /// zero, or moving) or the timeout elapses.
  bool _awaitingFreshPosition = false;
  DateTime? _freshHoldStart;

  /// Where the outgoing track had got to when the current one took over.
  ///
  /// The backend can keep reporting that position for a poll or two after the
  /// next stream opens — the tail of the song that just ended. A read at or
  /// near it is not the new track's progress, so it is published as 0 until
  /// a position the new track can actually have arrives.
  int _stalePositionFloorMs = 0;

  /// Polls left that may be swallowed as the outgoing track's tail. Armed
  /// with the floor on a track change, spent one read at a time.
  int _staleTailReads = 0;
  int? _lastRawEnginePos;

  /// Recently played queue positions for shuffle previous(). Bounded;
  /// cleared whenever playback starts somewhere explicit.
  final List<int> _shuffleHistory = [];

  /// Prefetched next-track streams keyed by videoId, so transitions skip
  /// the resolve delay. Up to [_prefetchLookahead] tracks ahead are
  /// resolved in the background while the current track plays.
  final _prefetchedStreams = <String, ResolvedStream>{};

  /// How many tracks ahead to pre-resolve beyond the current one.
  static const _prefetchLookahead = 3;

  /// Minimum lead time before track end at which the immediate next
  /// track's stream is resolved, so the signed URL is fresh at handoff.
  static const _prefetchMinLeadTime = Duration(seconds: 10);

  /// Timer that fires [_prefetchMinLeadTime] before the current track
  /// ends, triggering a resolve of the immediate next track's stream.
  Timer? _prefetchTimer;

  int _prefetchGen = 0;

  bool _disposed = false;

  /// One-shot sleep timer future; null unless a duration timer is
  /// armed. End-of-track/queue modes need no timer — they hook the
  /// natural finish path instead, so zero timers tick while armed.
  Timer? _sleepTimer;

  /// Set when the sleep timer fires while a stream is still opening: the
  /// start path pauses as soon as it is up, instead of dropping the
  /// request because there was nothing to pause yet.
  bool _pauseWhenStarted = false;

  /// Current snapshot (mirrors `state.value`).
  PlayerState get state => _state;

  /// Snapshot stream (mirrors the `state` StateFlow).
  Stream<PlayerState> get states => _states.stream;

  /// The volume handed to the engine: the slider, [_attenuationDb] taken off,
  /// and — when normalisation is on — the current track brought to the
  /// normalised reference level.
  ///
  /// The correction runs both ways: a quietly mastered track comes up as
  /// well as a loud one going down. Every track sits [_normalizationReserveDb]
  /// below full scale, and its own correction moves it from there, capped at
  /// [_normalizationCapDb]. The largest boost the cap allows lands exactly at
  /// the host's ceiling (`engineVolumeCeiling`) when the slider is full.
  int get engineVolume {
    var gain = _amplitudeForGain(-(_attenuationDb?.call() ?? 0));
    final correction = normalizationGainDb;
    if (correction != null) gain *= _amplitudeForGain(correction);

    return (_state.volume * gain).round().clamp(0, _maxEngineVolume);
  }

  /// The net gain loudness normalisation applies to the playing track, in
  /// dB: the track's own correction (negative for a master above YouTube's
  /// reference, positive for one below) minus [_normalizationReserveDb].
  /// Null when normalisation is off or no track is loaded.
  ///
  /// This is what the UI reports, so the volume can show what is heard
  /// rather than only the slider's own position. A track whose loudness is
  /// unknown (a downloaded file, an HLS recovery) gets the reserve alone,
  /// sitting on the same baseline as a corrected neighbour.
  double? get normalizationGainDb {
    if (!(_normalizeLoudness?.call() ?? false)) return null;
    // No stream resolved — nothing loaded, or stopped, or still opening.
    final quality = _state.quality;
    if (quality == null) return null;
    final loudness = quality.loudnessDb;
    if (loudness == null) return -_normalizationReserveDb;

    // The response reports how far the master sits *above* the reference,
    // so the correction that brings it back is the negation of that.
    final cap = _normalizationCapDb;
    final correction = (-loudness).clamp(-cap, cap);

    return correction - _normalizationReserveDb;
  }

  /// The effective headroom held below full scale on this host, in dB.
  ///
  /// On a phone (ceiling 100, +0 dB) this equals [_targetReserveDb]: the cap
  /// is the reserve alone. On mpv (ceiling 219, +6.8 dB) the absolute cap
  /// limits the total range, so the effective reserve shrinks to
  /// cap − boostDb (≈5.2 dB) and the widest boost still lands at the ceiling.
  double get _normalizationReserveDb {
    final ceiling = _volumeCeilingPercent?.call() ?? 100;
    if (ceiling <= 0) return _targetReserveDb;
    final boostDb = _dbOfAmplitude(ceiling / 100);
    if (boostDb <= 0) return _targetReserveDb;

    return _normalizationCapDb - boostDb;
  }

  /// The most the normaliser may correct a track on this host, in dB.
  ///
  /// The cap extends from the target reserve below unity up to what the
  /// host's ceiling admits above it, so the largest boost lands exactly at
  /// the ceiling at a full slider. A phone (ceiling 100, +0 dB) gets a cap
  /// equal to the target reserve; mpv on desktop (ceiling 219, +6.8 dB) gets
  /// target + 6.8, clamped to [_maxNormalizationGainDb].
  double get _normalizationCapDb {
    final ceiling = _volumeCeilingPercent?.call() ?? 100;
    if (ceiling <= 0) return _targetReserveDb;
    final boostDb = _dbOfAmplitude(ceiling / 100);
    final cap = _targetReserveDb + (boostDb > 0 ? boostDb : 0);

    return cap > _maxNormalizationGainDb ? _maxNormalizationGainDb : cap;
  }

  /// Waits for pending session saves to land (e.g. before app exit).
  Future<void> flushSession() => _saveChain;

  /// Releases the ticker and the state stream. Does not release the engine.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _engine.removeListener(this);
    _playToken++;
    _sleepTimer?.cancel();
    _sleepTimer = null;
    _cancelPrefetchTimer();
    _ticker?.cancel();
    _ticker = null;
    _prefetchGen++;
    _windowVideoId = null;
    _windowUrl = null;
    unawaited(_states.close());
  }

  @override
  void onFinished() {
    if (_disposed) return;
    unawaited(_onTrackFinished());
  }

  @override
  void onAdvanced() {
    if (_disposed) return;
    // The queued entry took over inside the player: adopt it here rather
    // than opening the stream again, which would cost the very gap the
    // window exists to avoid.
    _adoptQueued();
  }

  @override
  void onError(String message) {
    if (_disposed) return;
    unawaited(handleEngineError(message));
  }

  /// Retries a dying stream with a fresh URL, else surfaces [message].
  Future<void> handleEngineError(String message) async {
    final token = _playToken;
    final failed = _state;
    final track = failed.current;
    final resumeAt = failed.positionMs;
    // Expiring URLs and flaky streams die mid-playback; mint a fresh URL
    // and resume where we left off. Bounded retries: a permanently
    // unplayable track still surfaces its error.
    final retrySameTrack =
        track != null &&
        !failed.stopped &&
        _streamRetries < maxStreamRetries &&
        _state.current?.videoId == track.videoId;
    if (track != null && retrySameTrack) {
      _streamRetries++;
      final stream = await _resolveFresh(track.videoId);
      // The user may have restarted the same row while the resolve was in
      // flight. The id still matches, but this recovery no longer owns the
      // engine and must not open its URL over the newer episode.
      if (_recoveryCancelled(token, track)) return;
      final now = _state;
      if (stream != null &&
          now.current?.videoId == track.videoId &&
          !now.stopped) {
        _update(now.copyWith(loading: true, error: () => null));
        if (await _playUrl(stream.url) == null) {
          // A skip while the retry was opening belongs to the user, not to
          // this recovery: writing the fields below would claim the
          // reopened URL and clear the newer track's window.
          if (_recoveryCancelled(token, track)) return;
          // The reopen replaced the window with the one entry: queuing the
          // next row again keeps a skip instant, and clears the belief
          // that would otherwise claim an entry that is no longer there.
          _windowVideoId = null;
          _windowUrl = null;
          if (!await _seekAfterReopen(token, resumeAt)) return;
          if (_recoveryCancelled(token, track)) return;
          _loadedVideoId = track.videoId;
          _loadedUrl = stream.url;
          _update(
            _state.copyWith(
              loading: false,
              playing: true,
              quality: () => _qualityOf(stream),
            ),
          );
          _startTicker();
          refreshPrefetch();

          return;
        }
      }
    }
    // A failure that belongs to an older episode must not reset the new
    // episode's retry budget or restart its backend.
    if (_recoveryCancelled(token, track)) return;
    _streamRetries = 0;
    // Last resort before paging the user: restart the backend stack,
    // unless the user already moved on while the retries were in flight.
    if (track != null &&
        !failed.stopped &&
        _state.current?.videoId == track.videoId) {
      if (await _tryBackendRestart(track, token, resumeAt)) return;
    }
    if (_recoveryCancelled(token, track)) return;
    _playbackRequested = false;
    _update(
      _state.copyWith(playing: false, loading: false, error: () => message),
    );
  }

  /// Reopens the playing track over HLS after the edge stopped serving its
  /// progressive stream at [offset].
  ///
  /// Wired to the stream proxy's stall callback. The proxy holds the
  /// refused request open, so the backend stays on this entry while the
  /// source is swapped; the manifest's segments are separate requests, each
  /// with its own budget. One attempt per track: when it fails the track
  /// parks with an error instead of sliding into the next song.
  Future<void> recoverStalledStream(String videoId, int offset) async {
    final s = _state;
    final track = s.current;
    if (_disposed || track == null || track.videoId != videoId) return;
    if (s.stopped || _hlsTriedFor == videoId) return;
    final resolveHls = _resolveHlsStream;
    if (resolveHls == null) return;
    _hlsTriedFor = videoId;
    // [offset] counts bytes in the stream that was cut, not time: the
    // player's own published position is where the listener actually is,
    // and the HLS rendition is a different container to seek in.
    final resumeAt = s.positionMs;
    final token = _playToken;
    final hls = await resolveHls(videoId);
    if (_disposed ||
        _recoveryCancelled(token, track) ||
        _state.current?.videoId != videoId) {
      return;
    }
    if (hls != null) {
      _update(_state.copyWith(loading: true, error: () => null));
      final failure = await _playUrl(hls.url);
      if (_disposed || _recoveryCancelled(token, track)) return;
      if (failure == null) {
        // The reopen replaced the window with one entry: queue the next row
        // again so a skip stays instant.
        _windowVideoId = null;
        _windowUrl = null;
        _loadedVideoId = track.videoId;
        _loadedUrl = hls.url;
        if (!await _seekAfterReopen(token, resumeAt)) return;
        if (_disposed || _recoveryCancelled(token, track)) return;
        _update(
          _state.copyWith(
            loading: false,
            playing: true,
            quality: () => _qualityOf(hls),
          ),
        );
        _startTicker();
        refreshPrefetch();

        return;
      }
    }
    // Nothing left to switch to: park on the track with the reason, and
    // leave no queued entry for the backend's slide to claim.
    _windowVideoId = null;
    _windowUrl = null;
    _loadedVideoId = null;
    // Stops a prefetch still in flight from queueing the next row again,
    // and the ticker from publishing the entry the backend slid into.
    _prefetchGen++;
    _ticker?.cancel();
    _ticker = null;
    unawaited(_engine.setNext(null).catchError((Object _) {}));
    unawaited(_engine.pause());
    _playbackRequested = false;
    _update(
      _state.copyWith(
        playing: false,
        loading: false,
        error: () => 'This track could not be streamed in full',
      ),
    );
  }

  /// Replaces the queue with [tracks] and starts at [startIndex].
  void playTracks(
    List<Track> tracks, [
    int startIndex = 0,
    String? queueSourceName,
  ]) {
    if (tracks.isEmpty) return;
    _shuffleHistory.clear();
    _update(
      _state.copyWith(
        queue: List.of(tracks),
        queueSourceName: queueSourceName ?? 'Your queue',
        index: startIndex.clamp(0, tracks.length - 1),
      ),
    );
    _startCurrent();
  }

  /// Replaces the queue with [tracks] and points at [startIndex] WITHOUT
  /// restarting playback: the current track keeps playing from its live
  /// position. Used when a larger queue (fetched in the background after
  /// an optimistic play) becomes available for the song already playing.
  void replaceQueue(List<Track> tracks, [int startIndex = 0]) {
    if (tracks.isEmpty) return;
    final s = _state;
    final currentId = s.current?.videoId;
    var idx = startIndex.clamp(0, tracks.length - 1);
    if (currentId != null) {
      final pos = tracks.indexWhere((t) => t.videoId == currentId);
      if (pos >= 0) idx = pos;
    }
    _update(s.copyWith(queue: List.of(tracks), index: idx));
    refreshPrefetch();
  }

  /// Inserts [track] immediately after the current index.
  void enqueueNext(Track track) {
    final q = List<Track>.of(_state.queue);
    final at = (_state.index + 1).clamp(0, q.length);
    q.insert(at, track);
    _update(_state.copyWith(queue: q));
    refreshPrefetch();
  }

  /// Appends [tracks] behind everything already queued, keeping playback
  /// untouched: the current song plays on from its live position and the
  /// rows already waiting stay in front of the new ones. Duplicates are
  /// kept — asking for the same record twice is a request, not a slip.
  /// Returns how many rows were added.
  int enqueueTracks(List<Track> tracks) {
    if (tracks.isEmpty) return 0;
    _update(_state.copyWith(queue: [..._state.queue, ...tracks]));
    refreshPrefetch();

    return tracks.length;
  }

  /// Appends unseen radio tracks to the queue without touching playback.
  ///
  /// Unlike [playTracks]/[playAt], this never calls [_startCurrent]: the
  /// engine keeps playing the current track from its live position. Used
  /// when a station is (re)started for the track already playing, and
  /// when a single's radio mix lands after playback began.
  void appendRadio(List<Track> upcoming) {
    if (upcoming.isEmpty) return;
    final known = _state.queue.map((q) => q.videoId).toSet();
    final fresh = upcoming.where((t) => !known.contains(t.videoId)).toList();
    if (fresh.isEmpty) return;
    _update(_state.copyWith(queue: [..._state.queue, ...fresh]));
    refreshPrefetch();
  }

  /// Replaces everything after the current index with [upcoming] (unseen
  /// only), keeping playback untouched: the current track keeps playing
  /// from its live position and the played history stays behind it. Used
  /// when a radio station takes over Up next. Returns how many tracks
  /// were actually swapped in. Falls back to [appendRadio] when there is
  /// no current position; keeps the tail when nothing in the mix is new.
  int replaceUpcoming(List<Track> upcoming) {
    final s = _state;
    if (s.index < 0 || s.index >= s.queue.length) {
      final before = _state.queue.length;
      appendRadio(upcoming);

      return _state.queue.length - before;
    }
    final head = s.queue.sublist(0, s.index + 1);
    final known = head.map((t) => t.videoId).toSet();
    final fresh = upcoming.where((t) => !known.contains(t.videoId)).toList();
    if (fresh.isEmpty) return 0;
    _update(s.copyWith(queue: [...head, ...fresh]));
    refreshPrefetch();

    return fresh.length;
  }

  /// Jumps to the queue entry at [index] and starts it.
  void playAt(int index) {
    final q = _state.queue;
    if (index >= 0 && index < q.length) {
      _shuffleHistory.clear();
      _cancelPrefetchTimer();
      _openFailures = 0;
      _update(_state.copyWith(index: index));
      _startCurrent();
    }
  }

  /// Loads the queue entry at [index] paused, at the position it was left
  /// at — the restored row keeps its resume offset, any other row starts
  /// at zero. What a media-session prepare asks for: the row stands ready
  /// (and its metadata can be published) without a note sounding yet.
  void prepareAt(int index) {
    final q = _state.queue;
    if (index < 0 || index >= q.length) return;
    // Preparing a row is a new playback intention, not a metadata edit. Stop
    // the old row and invalidate every async start/ticker belonging to it;
    // otherwise the old engine can keep sounding or publish its state over
    // the row the system just asked to prepare.
    _playbackRequested = false;
    _playToken++;
    _ticker?.cancel();
    _ticker = null;
    _cancelPrefetchTimer();
    _clearPrefetch();
    _pauseWhenStarted = false;
    _windowVideoId = null;
    _windowUrl = null;
    _loadedVideoId = null;
    _loadedUrl = null;
    _pendingSeekTargetMs = null;
    _pendingSeekAt = null;
    _pendingSeekRetries = 0;
    _seekDuringOpenMs = null;
    _awaitingFreshPosition = false;
    _freshHoldStart = null;
    _lastRawEnginePos = null;
    unawaited(_engine.pause());
    unawaited(_engine.setNext(null).catchError((Object _) {}));
    final track = q[index];
    final keepResume = _resumeVideoId == track.videoId;
    if (!keepResume) {
      _resumeVideoId = null;
      _resumeAtMs = 0;
    }
    _shuffleHistory.clear();
    _update(
      _state.copyWith(
        index: index,
        current: () => track,
        playing: false,
        stopped: false,
        loading: false,
        positionMs: keepResume ? _resumeAtMs : 0,
        durationMs: track.durationSec * 1000,
        error: () => null,
      ),
    );
  }

  /// Moves the queue entry from [oldIndex] to [newIndex], keeping the
  /// current track playing from its live position. [newIndex] is the
  /// final insertion index (the `ReorderableListView.onReorderItem`
  /// convention, already adjusted for the removed item). Positions
  /// shuffle history is keyed on break, so it is forgotten. No-op for
  /// out-of-range or identity moves.
  void moveQueue(int oldIndex, int newIndex) {
    final s = _state;
    final n = s.queue.length;
    if (oldIndex < 0 || oldIndex >= n || newIndex < 0 || newIndex >= n) return;
    if (oldIndex == newIndex) return;
    final q = List<Track>.of(s.queue);
    final moved = q.removeAt(oldIndex);
    q.insert(newIndex, moved);
    var idx = s.index;
    if (oldIndex == s.index) {
      idx = newIndex;
    } else if (oldIndex < s.index && newIndex >= s.index) {
      idx -= 1;
    } else if (oldIndex > s.index && newIndex <= s.index) {
      idx += 1;
    }
    _shuffleHistory.clear();
    _update(s.copyWith(queue: q, index: idx));
    refreshPrefetch();
  }

  /// Removes the queue entry at [index]. Removing the current track
  /// starts whatever lands on its position; removing the last song
  /// stops fully. Anything else keeps playback untouched.
  /// Returns false for out-of-range indices.
  bool removeAt(int index) {
    final s = _state;
    if (index < 0 || index >= s.queue.length) return false;
    _shuffleHistory.clear();
    if (index == s.index) {
      final q = List<Track>.of(s.queue)..removeAt(index);
      if (q.isEmpty) {
        // Explicitly dismissing the playing song stops everything.
        _playbackRequested = false;
        _playToken++;
        _ticker?.cancel();
        _ticker = null;
        _cancelPrefetchTimer();
        unawaited(_engine.stop());
        _clearPrefetch();
        _loadedVideoId = null;
        _pendingSeekTargetMs = null;
        _pendingSeekAt = null;
        _pendingSeekRetries = 0;
        _seekDuringOpenMs = null;
        _awaitingFreshPosition = false;
        _freshHoldStart = null;
        _lastRawEnginePos = null;
        _update(
          s.copyWith(
            current: () => null,
            queue: const [],
            index: -1,
            playing: false,
            stopped: true,
            loading: false,
            positionMs: 0,
            quality: () => null,
            error: () => null,
          ),
        );
        _forgetSavedSession();

        return true;
      }
      final idx = index.clamp(0, q.length - 1);
      _update(s.copyWith(queue: q, index: idx));
      _startCurrent();

      return true;
    }
    final q = List<Track>.of(s.queue)..removeAt(index);
    final idx = index < s.index ? s.index - 1 : s.index;
    _update(s.copyWith(queue: q, index: idx));
    refreshPrefetch();

    return true;
  }

  /// Inserts [track] at [index] (clamped), shifting the current index
  /// when the insert lands at or before it. Powers remove-undo: with
  /// nothing loaded, the restored song starts playing again.
  void insertAt(int index, Track track) {
    final s = _state;
    final at = index.clamp(0, s.queue.length);
    final q = List<Track>.of(s.queue)..insert(at, track);
    if (s.current == null) {
      _shuffleHistory.clear();
      _update(s.copyWith(queue: q, index: 0));
      _startCurrent();

      return;
    }
    final idx = (s.index >= 0 && at <= s.index) ? s.index + 1 : s.index;
    _shuffleHistory.clear();
    _update(s.copyWith(queue: q, index: idx));
    refreshPrefetch();
  }

  /// Discards everything except the current song, which keeps playing
  /// from its live position. With nothing loaded, stops fully and
  /// forgets the session like an explicit stop does.
  void clearQueue() {
    final s = _state;
    final current = s.current;
    if (current == null || s.index < 0 || s.index >= s.queue.length) {
      _playbackRequested = false;
      _playToken++;
      _ticker?.cancel();
      _ticker = null;
      _cancelPrefetchTimer();
      unawaited(_engine.stop());
      _clearPrefetch();
      _loadedVideoId = null;
      _pendingSeekTargetMs = null;
      _pendingSeekAt = null;
      _pendingSeekRetries = 0;
      _seekDuringOpenMs = null;
      _awaitingFreshPosition = false;
      _freshHoldStart = null;
      _lastRawEnginePos = null;
      _shuffleHistory.clear();
      _update(
        _state.copyWith(
          current: () => null,
          queue: const [],
          index: -1,
          playing: false,
          stopped: true,
          loading: false,
          positionMs: 0,
          quality: () => null,
          error: () => null,
        ),
      );
      _forgetSavedSession();

      return;
    }
    _shuffleHistory.clear();
    _update(s.copyWith(queue: [current], index: 0));
    refreshPrefetch();
    saveSession();
  }

  /// Toggles between pause and resume; restarts when stopped or the engine
  /// holds another track.
  void togglePlayPause() {
    final s = _state;
    final current = s.current;
    if (current == null || s.loading) return;
    if (s.stopped || _loadedVideoId != current.videoId) {
      _startCurrent();

      return;
    }
    if (s.playing) {
      _playbackRequested = false;
      unawaited(_engine.pause());
      _update(s.copyWith(playing: false));
      saveSession();
    } else {
      _playbackRequested = true;
      unawaited(_engine.resume());
      _update(s.copyWith(playing: true, stopped: false, error: () => null));
      _startTicker();
    }
  }

  /// Resumes playback; restarts when stopped or not loaded in the engine.
  void play() {
    final s = _state;
    final current = s.current;
    if (current == null || s.playing || s.loading) return;
    if (s.stopped || _loadedVideoId != current.videoId) {
      _startCurrent();

      return;
    }
    _playbackRequested = true;
    unawaited(_engine.resume());
    _update(s.copyWith(playing: true, stopped: false, error: () => null));
    _startTicker();
  }

  /// Pauses playback, keeping the stream loaded. No-op when nothing
  /// is playing.
  void pause() {
    final s = _state;
    _playbackRequested = false;
    if (s.current == null) return;
    if (s.loading) {
      // The open will publish its ready state shortly; hold the pause until
      // then rather than letting the new stream start underneath the tap.
      _pauseWhenStarted = true;
      _update(s.copyWith(playing: false));

      return;
    }
    if (!s.playing) return;
    unawaited(_engine.pause());
    _update(s.copyWith(playing: false));
    saveSession();
  }

  /// Stops playback and invalidates in-flight work.
  ///
  /// [forgetSession] drops the saved queue and position too, which is what
  /// the notification's stop action means. Closing the app on a phone goes
  /// through the media session, which stops playback *and* expects the next
  /// launch to resume where it left off, so it passes false.
  void stop({bool forgetSession = true}) {
    _playbackRequested = false;
    _clearSleepTimer();
    _playToken++;
    _ticker?.cancel();
    _ticker = null;
    unawaited(_engine.stop());
    _cancelPrefetchTimer();
    _clearPrefetch();
    _windowVideoId = null;
    _windowUrl = null;
    _loadedUrl = null;
    _loadedVideoId = null;
    _pendingSeekTargetMs = null;
    _pendingSeekAt = null;
    _pendingSeekRetries = 0;
    _seekDuringOpenMs = null;
    _awaitingFreshPosition = false;
    _freshHoldStart = null;
    _lastRawEnginePos = null;
    // A stop that keeps the session keeps its place with it: the published
    // position is zeroed below, but the next start must seek back to
    // where it was left — an explicit seek earlier in the track has
    // already cleared any restored offset, so this is the only record.
    if (!forgetSession) {
      final current = _state.current;
      if (current != null) {
        _resumeVideoId = current.videoId;
        _resumeAtMs = _state.positionMs < 0 ? 0 : _state.positionMs;
      }
    }
    _update(
      _state.copyWith(
        playing: false,
        stopped: true,
        loading: false,
        positionMs: 0,
        quality: () => null,
      ),
    );
    // Explicit stop forgets the session; quitting any other way resumes it.
    if (!forgetSession) return;
    _forgetSavedSession();
  }

  /// Arms a sleep timer that pauses after [duration]. Replaces any
  /// armed timer. Ignored without a loaded track or for non-positive
  /// durations.
  void setSleepTimerDuration(Duration duration) {
    _clearSleepTimer(notify: false);
    if (duration <= Duration.zero || _state.current == null) return;
    final endsAt =
        DateTime.now().millisecondsSinceEpoch + duration.inMilliseconds;
    _sleepTimer = Timer(duration, _onSleepTimerFired);
    _update(
      _state.copyWith(
        sleepTimerMode: SleepTimerMode.duration,
        sleepTimerEndsAtMs: () => endsAt,
      ),
    );
  }

  /// Arms a sleep timer that pauses at the next natural track finish
  /// instead of advancing. Replaces any armed timer.
  void setSleepTimerEndOfTrack() {
    if (_state.current == null) return;
    _clearSleepTimer(notify: false);
    _update(
      _state.copyWith(
        sleepTimerMode: SleepTimerMode.endOfTrack,
        sleepTimerEndsAtMs: () => null,
      ),
    );
  }

  /// Arms a sleep timer that pauses when the queue ends instead of
  /// looping or continuing radio. In shuffle mode (which has no end)
  /// it pauses at the next finish instead. Replaces any armed timer.
  void setSleepTimerEndOfQueue() {
    if (_state.current == null || _state.queue.isEmpty) return;
    _clearSleepTimer(notify: false);
    _update(
      _state.copyWith(
        sleepTimerMode: SleepTimerMode.endOfQueue,
        sleepTimerEndsAtMs: () => null,
      ),
    );
  }

  /// Disarms any sleep timer.
  void cancelSleepTimer() => _clearSleepTimer();

  /// Persists where the saved queue was left, and the queue itself when it
  /// changed; skipped while stopped.
  ///
  /// Two files on two clocks. The queue is immutable while playback
  /// advances, so only the cursor is rewritten on the save clock: a
  /// 5000-track queue used to be encoded, copied into a worker isolate and
  /// written in full every 15 seconds — 3.8 MB of JSON, four times a
  /// minute, for a position that had moved by 900 ms. The save chain still
  /// serialises the writes, so the pair lands in order.
  void saveSession() {
    try {
      final s = _state;
      final current = s.current;
      if (current == null || s.stopped) return;
      if (s.queue.isEmpty || s.index < 0 || s.index >= s.queue.length) {
        return;
      }
      _lastSessionSaveMs = DateTime.now().millisecondsSinceEpoch;
      final cursorPath = _cursorFile().path;
      final cursor = SessionCursor(
        videoId: current.videoId,
        index: s.index,
        positionMs: s.positionMs < 0 ? 0 : s.positionMs,
        volume: s.volume,
      ).toJson();
      // The queue is written only when the list itself changed: a skip or a
      // tick replaces the state around it, never the list.
      final queue = identical(s.queue, _savedQueue) ? null : s.queue;
      if (queue != null) _savedQueue = queue;
      final queuePath = _queueFile().path;
      _saveChain = _saveChain
          .then(
            (_) => writeSavedSession(
              queue: queue == null ? null : (path: queuePath, queue: queue),
              cursorPath: cursorPath,
              cursor: cursor,
            ),
          )
          .catchError((_) {
            // A failed queue write is retried by the next save rather than
            // being remembered as done.
            if (queue != null && identical(_savedQueue, queue)) {
              _savedQueue = null;
            }
          });
    } on Object catch (_) {}
  }

  /// Restores the persisted session paused at its saved position without
  /// autoplaying. Streams are re-resolved on play, so no stale URLs are kept.
  /// The file read, JSON parse and queue reconstruction run on a worker
  /// isolate — a large saved queue can run to megabytes of JSON, which
  /// must never stall app startup.
  ///
  /// Concurrent callers share one flight (see [_restoreFlight]); a call
  /// made after it lands reads the files again, which is what a stop that
  /// forgot the session relies on not resurrecting it.
  Future<bool> restoreSession() {
    final flight = _restoreFlight;
    if (flight != null) return flight;
    late final Future<bool> run;
    run = _restoreSession().whenComplete(() {
      if (identical(_restoreFlight, run)) _restoreFlight = null;
    });
    _restoreFlight = run;

    return run;
  }

  /// Restores the saved session if nothing is loaded yet, and reports
  /// whether a track stands ready to play.
  ///
  /// This is the resumption door: after the process was killed, the system
  /// media session asks the app to prepare, which can land before (or
  /// instead of) the startup restore finishing. A queue already in hand —
  /// restored, or chosen by the user — is left exactly as it is.
  Future<bool> ensureSessionRestored() {
    if (_state.current != null) return Future.value(true);

    return restoreSession();
  }

  /// Advances to the next track, honoring repeat and radio autoplay.
  void next({bool manual = true}) {
    final s = _state;
    _openFailures = 0;
    if (s.repeat == RepeatMode.one && !manual) {
      _startCurrent();

      return;
    }
    if (s.shuffle && s.queue.length > 1) {
      // Shuffled advance: random next track, never the current one.
      // Repeat ONE is handled above; ALL/OFF both keep shuffling (there
      // is no queue end in shuffle mode).
      _shuffleHistory.add(s.index);
      while (_shuffleHistory.length > shuffleHistorySize) {
        _shuffleHistory.removeAt(0);
      }
      var nextIndex = s.index;
      while (nextIndex == s.index) {
        nextIndex = _random.nextInt(s.queue.length);
      }
      _update(_state.copyWith(index: nextIndex));
      _startCurrent();

      return;
    }
    final nextIndex = s.index + 1;
    if (nextIndex >= 0 && nextIndex < s.queue.length) {
      _update(_state.copyWith(index: nextIndex));
      _startCurrent();
    } else if (s.repeat == RepeatMode.all && s.queue.isNotEmpty) {
      _update(_state.copyWith(index: 0));
      _startCurrent();
    } else if (s.autoplay) {
      // Queue exhausted: continue the station via up-next when possible.
      unawaited(_continueRadio());
    } else {
      // There is no row to hand off to. Pause the engine as well as the
      // published state, and fence any open still in flight so it cannot
      // restart audio after this queue-end request.
      _playbackRequested = false;
      _playToken++;
      _ticker?.cancel();
      _ticker = null;
      _cancelPrefetchTimer();
      _clearPrefetch();
      _pauseWhenStarted = false;
      _windowVideoId = null;
      _windowUrl = null;
      unawaited(_engine.pause());
      unawaited(_engine.setNext(null).catchError((Object _) {}));
      _update(_state.copyWith(playing: false, loading: false));
      saveSession();
    }
  }

  /// Goes to the previous track, or restarts when past 3s or at the head.
  void previous() {
    final s = _state;
    if (s.positionMs > previousRestartThresholdMs) {
      seekTo(0);

      return;
    }
    if (s.shuffle) {
      // Shuffled backtrack follows the play history; empty history
      // restarts the track like the queue head does below.
      int? prev;
      if (_shuffleHistory.isNotEmpty) {
        final candidate = _shuffleHistory.removeLast();
        if (candidate >= 0 && candidate < s.queue.length) prev = candidate;
      }
      if (prev != null) {
        _update(_state.copyWith(index: prev));
        _startCurrent();
      } else {
        seekTo(0);
      }

      return;
    }
    if (s.index <= 0) {
      seekTo(0);
    } else {
      _update(_state.copyWith(index: s.index - 1));
      _startCurrent();
    }
  }

  /// Seeks to [ms], clamped to the known duration, and holds the target
  /// until the engine settles.
  void seekTo(int ms) {
    // An explicit seek is the new track's own position, wherever it lands.
    _disarmStaleTail();
    // The user moved the playhead: the position the session was restored
    // at is no longer the one to open with.
    _resumeVideoId = null;
    _resumeAtMs = 0;
    final duration = _state.durationMs;
    var target = ms < 0 ? 0 : ms;
    if (duration > 0 && target > duration) target = duration;
    if (_state.loading) {
      // Opening a stream replaces the player's window, so a seek now is
      // dropped by the backend. Park it and apply it when the open lands.
      _seekDuringOpenMs = target;
      _pendingSeekTargetMs = null;
      _pendingSeekAt = null;
      _pendingSeekRetries = 0;
      _update(
        _state.copyWith(positionMs: target, seekEpoch: _state.seekEpoch + 1),
      );

      return;
    }
    // A failed open can leave an older parked target behind. This seek goes
    // straight to the engine and supersedes it, so do not let the old target
    // win in the position resolver on the next tick.
    _seekDuringOpenMs = null;
    unawaited(_engine.seekTo(target));
    _pendingSeekTargetMs = target;
    _pendingSeekAt = DateTime.now();
    _pendingSeekRetries = 0;
    _update(
      _state.copyWith(positionMs: target, seekEpoch: _state.seekEpoch + 1),
    );
    _schedulePrefetch();
  }

  /// Sets the user-facing volume, clamped to 0..100.
  ///
  /// The engine hears it through [_applyGain], so the attenuation and the
  /// track's loudness correction stay applied; [_update] notices the change
  /// and pushes it out.
  void setVolume(int v) {
    _update(_state.copyWith(volume: v.clamp(0, 100)));
  }

  /// Re-applies the output gain settings after the user changes them.
  void refreshGain() => _applyGain();

  /// Flips the shuffle flag, forgetting backtrack history.
  void toggleShuffle() {
    _update(_state.copyWith(shuffle: !_state.shuffle));
    _shuffleHistory.clear();
    refreshPrefetch();
  }

  /// Sets the shuffle flag.
  void setShuffle(bool v) {
    _update(_state.copyWith(shuffle: v));
    _shuffleHistory.clear();
    refreshPrefetch();
  }

  /// Merges late-arriving release metadata into the matching queue/current
  /// track (from LRCLIB or InnerTube) so downstream consumers pick it up.
  void updateTrackMetadata(
    String videoId, {
    List<ArtistRef> artists = const [],
    AlbumRef? album,
    List<Thumbnail> thumbnails = const [],
    String? title,
    int durationSec = 0,
    bool explicit = false,
  }) {
    final incomingTitle = title?.trim();
    final hasNoUpdates =
        artists.isEmpty &&
        album == null &&
        thumbnails.isEmpty &&
        durationSec <= 0 &&
        !explicit &&
        (incomingTitle == null || incomingTitle.isEmpty);
    if (hasNoUpdates) return;
    final incoming = Track(
      videoId: videoId,
      title: incomingTitle ?? '',
      artists: artists,
      album: album,
      thumbnails: thumbnails,
      durationSec: durationSec,
      explicit: explicit,
    );
    // Catalog metadata is authoritative for the title; everything else
    // follows the shared panel merge (fuller artists, preferred album,
    // unioned thumbnails, fill-if-missing duration, OR-ed explicit).
    const mergeOptions = TrackMerge(title: TitleMerge.incomingWins);
    _update(
      _mapTracks(
        (t) => t.videoId != videoId ? t : mergeTrack(t, incoming, mergeOptions),
      ).state,
    );
  }

  /// Updates the rating of the track with [videoId] in queue and current.
  void updateTrackRating(String videoId, RatingStatus rating) {
    _update(
      _mapTracks(
        (track) =>
            track.videoId == videoId ? track.copyWith(rating: rating) : track,
      ).state,
    );
  }

  /// Restamps every queued (and current) track found in [ratings] with a
  /// single state emission. Returns how many tracks changed; emits
  /// nothing when everything already matches, so batch stamp passes
  /// never churn the player stream.
  int updateTrackRatings(Map<String, RatingStatus> ratings) {
    if (ratings.isEmpty) return 0;
    final result = _mapTracks((track) {
      final rating = ratings[track.videoId];
      if (rating == null || rating == track.rating) return track;

      return track.copyWith(rating: rating);
    });
    if (result.changed == 0) return 0;
    _update(result.state);

    return result.changed;
  }

  /// Stamps known track lengths (seconds) into current/queue entries that
  /// have none. Most list sources (home shelves, album pages, artist
  /// pages) carry no length at all, so the queue metadata pass fills them
  /// from its per-row reads; known lengths always win, and a short value
  /// never overwrites a catalog one.
  int updateTrackDurations(Map<String, int> durations) {
    if (durations.isEmpty) return 0;
    final result = _mapTracks((track) {
      final secs = durations[track.videoId];
      if (secs == null || secs <= 0 || track.durationSec > 0) return track;

      return track.copyWith(durationSec: secs);
    });
    if (result.changed == 0) return 0;
    _update(result.state);

    return result.changed;
  }

  /// Updates like/dislike counters; -1 values never overwrite known counts.
  void updateTrackStats(String videoId, int likeCount, int dislikeCount) {
    if (likeCount < 0 && dislikeCount < 0) return;
    _update(
      _mapTracks((track) {
        if (track.videoId != videoId) return track;

        return track.copyWith(
          likeCount: likeCount >= 0 ? likeCount : track.likeCount,
          dislikeCount: dislikeCount >= 0 ? dislikeCount : track.dislikeCount,
        );
      }).state,
    );
  }

  /// Sets the album name of the track with [videoId]; blank names ignored.
  void updateTrackAlbum(String videoId, String albumName) {
    if (albumName.trim().isEmpty) return;
    updateTrackMetadata(videoId, album: AlbumRef(albumName));
  }

  /// Cycles repeat mode OFF -> ALL -> ONE -> OFF.
  void cycleRepeat() {
    final next = switch (_state.repeat) {
      RepeatMode.off => RepeatMode.all,
      RepeatMode.all => RepeatMode.one,
      RepeatMode.one => RepeatMode.off,
    };
    _update(_state.copyWith(repeat: next));
    refreshPrefetch();
  }

  /// Sets the repeat [mode].
  void setRepeat(RepeatMode mode) {
    _update(_state.copyWith(repeat: mode));
    refreshPrefetch();
  }

  /// Flips the autoplay flag for radio continuation.
  void toggleAutoplay() => _update(_state.copyWith(autoplay: !_state.autoplay));

  /// Clears the current error message.
  void clearError() => _update(_state.copyWith(error: () => null));

  /// Re-resolves the expected next track for the current queue position
  /// and brings the entry queued in the player in line with it.
  ///
  /// The rows ahead are re-offered to the download cache here too, because
  /// this is what every queue edit calls: a song enqueued into the
  /// download-ahead window is fetched now rather than being missed until
  /// the next track opens.
  void refreshPrefetch() {
    final s = _state;
    if (s.current == null || s.stopped) {
      _clearPrefetch();
      _syncWindow();

      return;
    }
    if (s.queue.isEmpty || s.index < 0 || s.index >= s.queue.length) {
      _clearPrefetch();
      _syncWindow();

      return;
    }
    _schedulePrefetch();
    _syncWindow();
    _cacheUpcoming();
  }

  /// Applies the position a reopened stream should start at. A seek parked
  /// while the open was in flight wins over [resumeAt], and a newer seek
  /// arriving during the engine call is applied before this returns.
  /// Returns false when the playback episode changed underneath the seek.
  Future<bool> _seekAfterReopen(int token, int? resumeAt) async {
    int? target = resumeAt;
    while (token == _playToken) {
      final deferred = _seekDuringOpenMs;
      final epoch = _state.seekEpoch;
      if (deferred != null) {
        target = deferred;
        _seekDuringOpenMs = null;
        _resumeVideoId = null;
        _resumeAtMs = 0;
      }
      final seekTarget = target;
      if (seekTarget == null) return true;
      _pendingSeekTargetMs = seekTarget;
      _pendingSeekAt = DateTime.now();
      _pendingSeekRetries = 0;
      await _engine.seekTo(seekTarget);
      if (token != _playToken) return false;
      if (epoch == _state.seekEpoch && _seekDuringOpenMs == null) {
        return true;
      }
      // A seek made after loading ended went straight to the engine and
      // already owns the pending target. A parked one is consumed by the
      // next iteration instead of being left to pin the position forever.
      if (_seekDuringOpenMs == null) return true;
    }

    return false;
  }

  /// Whether an async recovery no longer owns the player. A newer token
  /// belongs to a newer episode; a pause in the same episode also stops the
  /// engine so a late open cannot make sound after the listener asked for
  /// silence. With no track there is no recovery to cancel, only the token
  /// fence, so ordinary error reporting still reaches the UI.
  bool _recoveryCancelled(int token, Track? track) {
    if (token != _playToken) {
      return true;
    }
    if (track == null || _playbackRequested) {
      return false;
    }
    unawaited(_engine.pause());
    _pauseWhenStarted = false;
    if (_state.loading) {
      _update(_state.copyWith(loading: false, playing: false));
    }

    return true;
  }

  void _update(PlayerState value) {
    // The snapshot that lands is a local, never the parameter: a track
    // change stamps the epoch on its own copy.
    var next = value;
    if (value.current?.videoId != _state.current?.videoId) {
      // Only a move into a real track has a tail to hide. Going through the
      // empty state between two songs would otherwise overwrite the floor
      // with 0.
      if (value.current != null) {
        _stalePositionFloorMs = _state.positionMs;
        _staleTailReads = staleTailHideReads;
      }
      next = value.copyWith(trackEpoch: _state.trackEpoch + 1);
    }
    final previous = _state;
    _state = next;
    if (next.volume != previous.volume ||
        next.quality?.loudnessDb != previous.quality?.loudnessDb ||
        (next.quality == null) != (previous.quality == null)) {
      _applyGain();
    }
    if (_states.isClosed) return;
    if (_firing) {
      // A listener synchronously re-entered _update while we were already
      // delivering an event. Defer the broadcast to a microtask so we never
      // re-enter the controller while it is firing.
      scheduleMicrotask(_flushStates);

      return;
    }
    _firing = true;
    try {
      _states.add(next);
    } finally {
      _firing = false;
    }
  }

  /// Re-broadcasts the latest snapshot after a re-entrant _update.
  void _flushStates() {
    if (!_states.isClosed) _states.add(_state);
  }

  /// What the resolver picked, as the state and the gain settings want it.
  /// What the stream is, for the pill beside the transport controls. A
  /// stream with no bitrate has nothing to say — a downloaded track plays
  /// from the file, and the rendition it was fetched as is not its own.
  static StreamQuality? _qualityOf(ResolvedStream? stream) =>
      stream == null || stream.bitrate <= 0
      ? null
      : StreamQuality(
          bitrate: stream.bitrate,
          codec: stream.codec,
          loudnessDb: stream.loudnessDb,
        );

  /// Resolves [videoId] and folds the track length the player response
  /// carries into its queue row. Most list sources (home shelves, album
  /// and artist pages) ship no length at all, and the signed-in queue
  /// pass only runs the reads it needs for like state — so for anyone
  /// else this is where a row's duration comes from, at no extra
  /// request. Never throws.
  Future<ResolvedStream?> _resolveStreamAndLength(
    String videoId, {
    bool updateDuration = true,
  }) async {
    ResolvedStream? stream;
    try {
      stream = await _resolveStream(videoId);
    } on Object catch (_) {
      return null;
    }
    if (updateDuration &&
        !_disposed &&
        stream != null &&
        stream.durationSec > 0) {
      updateTrackDurations({videoId: stream.durationSec});
    }

    return stream;
  }

  /// Re-resolves [videoId] under fresh visitor/session state, so a retry
  /// mints a new URL family instead of another dead URL from the same
  /// poisoned resolve context. Never throws.
  Future<ResolvedStream?> _resolveFresh(String videoId) async {
    try {
      await _refreshStream?.call();
    } on Object catch (_) {}
    try {
      return await _resolveStreamAndLength(videoId);
    } on Object catch (_) {
      return null;
    }
  }

  /// Last-resort recovery for a dying stream family: drops the HTTP pool
  /// and visitor id plus the native handle (fresh MPV instance: DNS,
  /// pooled connections, demuxer state) — the in-process equivalent of
  /// the app restart that users report as the fix — then plays [track]
  /// once more, resuming at [resumeAt] when given. Returns true when
  /// playback actually started; the caller then skips surfacing an
  /// error. At most once per failure episode; without any recovery
  /// hooks wired it returns false immediately, preserving old behavior.
  Future<bool> _tryBackendRestart(
    Track track,
    int token, [
    int? resumeAt,
  ]) async {
    if (_recycledForEpisode) return false;
    if (_createEngine == null && _resetStream == null) return false;
    if (token != _playToken) return false;
    _recycledForEpisode = true;
    _clearPrefetch();
    try {
      await _resetStream?.call();
    } on Object catch (_) {}
    if (token != _playToken) return false;
    final factory = _createEngine;
    if (factory != null) {
      final old = _engine;
      try {
        await old.release();
      } on Object catch (_) {}
      if (token != _playToken) return false;
      try {
        _engine = factory();
      } on Object catch (_) {
        return false;
      }
      _loadedVideoId = null;
      _engine.addListener(this);
      _applyGain();
    }
    ResolvedStream? stream;
    try {
      stream = await _resolveStreamAndLength(track.videoId);
    } on Object catch (_) {
      stream = null;
    }
    if (token != _playToken || stream == null) return false;
    if (await _playUrl(stream.url) != null) return false;
    if (token != _playToken) return false;
    // The reopen replaced the playlist, so nothing is queued any more: a
    // belief left over from the engine that just died would make the next
    // skip claim a handover that cannot happen.
    _windowVideoId = null;
    _windowUrl = null;
    final resume = resumeAt != null && resumeAt > 0 ? resumeAt : null;
    if (!await _seekAfterReopen(token, resume)) return false;
    _loadedVideoId = track.videoId;
    _update(
      _state.copyWith(
        loading: false,
        playing: true,
        quality: () => _qualityOf(stream),
      ),
    );
    _startTicker();
    // Refills the window the reopen dropped, rather than only timing the
    // prefetch for a playlist that no longer holds a second entry.
    refreshPrefetch();

    return true;
  }

  /// Plays [url] on the engine, returning null once it is up or the reason
  /// it could not be opened.
  ///
  /// A hung open (dead edge blackholing the connect) must become a plain
  /// failure — with the hung command stopped — so retries, backend restart
  /// and error surfacing can take over instead of spinning forever. The
  /// reason travels all the way to the user: a signed CDN URL refused by
  /// the edge is otherwise indistinguishable from a missing stream.
  Future<String?> _playUrl(String url, {String? nextUrl}) async {
    try {
      return await _engine
          .play(url, nextUrl: nextUrl)
          .timeout(
            playTimeout,
            onTimeout: () {
              unawaited(_engine.stop());

              return 'timed out opening the stream';
            },
          );
    } on Object catch (error) {
      try {
        unawaited(_engine.stop());
      } on Object catch (_) {}

      return '$error';
    }
  }

  /// Cancels the timer; emits a state reset unless [notify] is false
  /// (the setters emit their own update right after replacing).
  void _clearSleepTimer({bool notify = true}) {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    if (notify &&
        (_state.sleepTimerMode != SleepTimerMode.off ||
            _state.sleepTimerEndsAtMs != null)) {
      _update(
        _state.copyWith(
          sleepTimerMode: SleepTimerMode.off,
          sleepTimerEndsAtMs: () => null,
        ),
      );
    }
  }

  void _onSleepTimerFired() {
    _sleepTimer = null;
    if (_disposed || _state.sleepTimerMode != SleepTimerMode.duration) return;
    _clearSleepTimer();
    // A stream still opening has no pause to take yet: remember the
    // request so the start path honours it.
    if (_state.loading) {
      _playbackRequested = false;
      _pauseWhenStarted = true;
    } else {
      pause();
    }
  }

  /// Honours a pause the sleep timer asked for while the stream was still
  /// opening, once that stream is up.
  void _pauseIfAsked() {
    if (!_pauseWhenStarted) return;
    _pauseWhenStarted = false;
    pause();
  }

  /// True when the current track is the last one with a definite end
  /// (ordered queue, at its tail). Shuffle never ends; repeat-all
  /// still counts the pass end as the queue end.
  bool _isQueueEnd() {
    final s = _state;
    if (s.shuffle || s.queue.isEmpty || s.index < 0) return false;

    return s.index >= s.queue.length - 1;
  }

  /// The one restore [restoreSession] actually runs; concurrent callers
  /// share its flight there.
  Future<bool> _restoreSession() async {
    // A restore is only valid for the idle state that asked for it. The
    // isolate read can outlast a user tap, a queue edit or an explicit stop;
    // any of those transitions must win over the saved snapshot.
    final initialState = _state;
    final queuePath = _queueFile().path;
    final cursorPath = _cursorFile().path;
    ({List<Track> queue, SessionCursor cursor})? saved;
    try {
      saved = await Isolate.run(() => readSavedSession(queuePath, cursorPath));
    } on Object catch (_) {
      return false;
    }
    if (saved == null || saved.queue.isEmpty) return false;
    if (!identical(_state, initialState)) return false;
    final queue = List.of(saved.queue);
    final cursor = saved.cursor;
    // Which row was playing. The saved row is trusted when it still holds the
    // saved track — a queue may hold the same record twice, and the first
    // match is not always the one that was playing. Otherwise the id decides,
    // and an id the queue no longer holds means the queue was rewritten
    // underneath the cursor: start at the top rather than at a stranger.
    final named =
        cursor.index >= 0 &&
        cursor.index < queue.length &&
        (cursor.videoId.isEmpty ||
            queue[cursor.index].videoId == cursor.videoId);
    final byId = cursor.videoId.isEmpty
        ? -1
        : queue.indexWhere((t) => t.videoId == cursor.videoId);
    final index = named ? cursor.index : (byId >= 0 ? byId : 0);
    final track = queue[index];
    final catalogMs = track.durationSec * 1000;
    final where = named || byId >= 0 ? cursor.positionMs : 0;
    final pos = where.clamp(
      0,
      catalogMs > 0 ? catalogMs : (1 << _unboundedCeilingShift),
    );
    final volume = cursor.volume.clamp(0, 100);
    _playbackRequested = false;
    _resumeVideoId = pos > 0 ? track.videoId : null;
    _resumeAtMs = pos > 0 ? pos : 0;
    _update(
      _state.copyWith(
        queue: queue,
        index: index,
        current: () => track,
        playing: false,
        stopped: false,
        loading: false,
        positionMs: pos,
        durationMs: catalogMs,
        volume: volume,
        error: () => null,
      ),
    );

    return true;
  }

  /// Deletes the saved session through the save chain.
  ///
  /// Deleting off the chain raced a write queued a moment earlier: the
  /// write landed after the delete and recreated the file, so a queue the
  /// user had just stopped came back on the next launch.
  void _forgetSavedSession() {
    // Forgetting the files must also forget the in-memory resume offset;
    // otherwise a restored row can seek back to a position the listener
    // explicitly discarded as soon as they press play again.
    _resumeVideoId = null;
    _resumeAtMs = 0;
    final paths = [_cursorFile().path, _queueFile().path];
    _savedQueue = null;
    _saveChain = _saveChain.then((_) {
      for (final path in paths) {
        try {
          final file = File(path);
          if (file.existsSync()) file.deleteSync();
        } on Object catch (_) {}
      }
    });
  }

  /// The saved position — rewritten on the save clock.
  File _cursorFile() => _sessionPath('playback-session.json');

  /// The saved queue — rewritten only when the queue changed.
  File _queueFile() => _sessionPath('playback-queue.json');

  File _sessionPath(String name) {
    final dir = _configDirPath ?? configDir().path;
    Directory(dir).createSync(recursive: true);

    return File('$dir/$name');
  }

  /// The amplitude a signed gain in dB asks for. Negative dB attenuates.
  static double _amplitudeForGain(double gainDb) =>
      pow(_decibelBase, gainDb / _decibelDivisor).toDouble();

  /// The gain in dB an amplitude ratio asks for: the inverse of
  /// [_amplitudeForGain].
  static double _dbOfAmplitude(double ratio) =>
      _decibelDivisor * log(ratio) / log(_decibelBase);

  /// Pushes [engineVolume] to the backend.
  void _applyGain() {
    if (_disposed) return;
    unawaited(_engine.setVolume(engineVolume));
  }

  /// Applies [update] to the current track and every queue entry,
  /// returning the resulting state and how many tracks changed (by
  /// returning a different instance).
  ({PlayerState state, int changed}) _mapTracks(Track Function(Track) update) {
    var changed = 0;
    Track apply(Track track) {
      final next = update(track);
      if (!identical(next, track)) changed++;

      return next;
    }

    final current = _state.current;
    final fixedCurrent = current == null ? null : apply(current);
    final queue = _state.queue.map(apply).toList();

    return (
      state: _state.copyWith(current: () => fixedCurrent, queue: queue),
      changed: changed,
    );
  }

  /// The loopback stream for a track already on disk, or null when it is not
  /// downloaded (or nothing wired the cache in).
  ///
  /// No resolve and no signed URL: the file is the source, which is what lets
  /// a downloaded queue play with the network down.
  Future<ResolvedStream?> _cachedStream(String videoId) async {
    final cachedUrlFor = _cachedUrlFor;
    if (cachedUrlFor == null) return null;
    try {
      final url = await cachedUrlFor(videoId);
      if (url == null || url.isEmpty) return null;

      return ResolvedStream(url: url, bitrate: 0, cacheable: false);
    } on Object catch (_) {
      return null;
    }
  }

  /// Whether the resolve that just failed never reached YouTube.
  bool _failedOffline() =>
      (_resolveFailure?.call() ?? ResolveFailure.none) ==
      ResolveFailure.offline;

  /// What to say when no resolver offered a stream.
  ///
  /// Only an unreachable network earns "check your connection": a track
  /// YouTube will not serve is the opposite problem, and naming both after
  /// region and age sent people looking in the wrong place.
  String _noStreamMessage() => _failedOffline()
      ? 'No connection — check your network, then try again.'
      : 'No playable stream (region/age restriction?)';

  /// What to say when the engine refused the URL it was given.
  String _playbackFailedMessage(String? failure) => _failedOffline()
      ? 'No connection — check your network, then try again.'
      : 'Playback failed to start: $failure';

  /// Moves past a row that could not be opened: to the nearest row already
  /// downloaded, else the next one, at most [_maxOpenFailures] times.
  ///
  /// Answers false when the queue has nowhere left to go, which is where the
  /// error belongs. The cap matters: with no network and nothing downloaded,
  /// every row fails, and a queue of thousands must not be walked one resolve
  /// at a time.
  bool _skipUnplayable(int token) {
    if (token != _playToken) return false;
    if (_openFailures >= _maxOpenFailures) return false;
    final s = _state;
    final cached = _isCached;
    var target = -1;
    if (cached != null) {
      for (var i = s.index + 1; i < s.queue.length; i++) {
        if (!cached(s.queue[i].videoId)) continue;
        target = i;
        break;
      }
    }
    if (target < 0 && s.index + 1 < s.queue.length) target = s.index + 1;
    if (target <= s.index) return false;
    _openFailures++;
    _update(_state.copyWith(index: target));
    _startCurrent();

    return true;
  }

  /// Resolves the current track's stream URL and starts engine playback
  /// under a fresh token.
  void _startCurrent() {
    final queue = _state.queue;
    final index = _state.index;
    if (index < 0 || index >= queue.length) return;
    if (backendUnavailable) {
      _playbackRequested = false;
      // Never touch the engine: a missing backend hangs the open until
      // the play timeout, which reads as a frozen app.
      _playToken++;
      _ticker?.cancel();
      _ticker = null;
      _update(
        _state.copyWith(
          loading: false,
          playing: false,
          error: () => backendUnavailableReason.isEmpty
              ? 'Audio backend unavailable.'
              : backendUnavailableReason,
        ),
      );

      return;
    }
    final track = queue[index];
    _playbackRequested = true;
    final token = ++_playToken;
    _streamRetries = 0;
    _hlsTriedFor = null;
    _recycledForEpisode = false;
    _loadedVideoId = null;
    // A resume offset belongs to the row the session was left on.
    if (_resumeVideoId != track.videoId) {
      _resumeVideoId = null;
      _resumeAtMs = 0;
    }
    // The entry about to be opened replaces the whole window, so nothing
    // queued in the player survives this start.
    _windowVideoId = null;
    _windowUrl = null;
    _loadedUrl = null;
    // Consume the prefetched stream when it matches; otherwise drop it.
    // Prefetch only ever skips the resolve step — the engine still
    // opens/buffers the URL, so a stale (expired) URL falls back to a
    // fresh resolve below.
    final reused = _prefetchedStreams.remove(track.videoId);
    // A deciphered URL is not reusable: it 403s when played later, so
    // resolve it again at handoff even if a prefetch put one here.
    final usable = (reused != null && reused.cacheable) ? reused : null;
    _prefetchGen++;
    _cancelPrefetchTimer();
    // A previous track's ticker must not publish its old engine position
    // while the next stream is resolving.
    _ticker?.cancel();
    _ticker = null;
    // Silenced, not stopped: stopping releases the backend's player, and
    // the open that follows then has to build a new one — a native player
    // torn down and re-created on every skip that cannot use the queued
    // entry, which is also the moment just_audio's playlist edits start
    // waiting on a platform that is no longer there. The next open
    // replaces the playlist anyway.
    unawaited(_engine.pause());
    _pendingSeekTargetMs = null;
    _pendingSeekAt = null;
    _pendingSeekRetries = 0;
    // A parked seek belonged to the row that is being replaced.
    _seekDuringOpenMs = null;
    _update(
      _state.copyWith(
        current: () => track,
        loading: true,
        playing: false,
        stopped: false,
        positionMs: 0,
        durationMs: track.durationSec * 1000,
        error: () => null,
      ),
    );
    saveSession();
    unawaited(_startCurrentAsync(track, token, usable));
  }

  /// The queue row at [index], or null when it is out of range.
  Track? _queueRowAt(int? index) {
    final queue = _state.queue;
    if (index == null || index < 0 || index >= queue.length) return null;

    return queue[index];
  }

  /// The queue position that plays next when the handoff is already
  /// decided, or null when it is not.
  ///
  /// Only a decided handoff is allowed into the player: the entry sits in
  /// the backend's playlist, so it has to be the track that actually
  /// comes next or the wrong song would play. Shuffle picks its next row
  /// at the handoff from a history, and the end of the queue may turn
  /// into radio, so both stay undecided until the track ends.
  int? _decidedNextIndex() {
    final s = _state;
    if (s.current == null || s.stopped) return null;
    if (s.queue.isEmpty || s.index < 0 || s.index >= s.queue.length) {
      return null;
    }
    if (s.repeat == RepeatMode.one) return s.index;
    if (s.shuffle) return null;
    final next = s.index + 1;
    if (next < s.queue.length) return next;
    if (s.repeat == RepeatMode.all) return 0;

    return null;
  }

  /// The URL [target] will be played from, when it is already known: the
  /// prefetch cache, or — for a repeat — the stream that is playing now.
  String? _windowUrlFor(Track target) {
    // Seamless playback off: the window stays empty so every boundary is a
    // real finish with the gap in it, not a handoff inside the player.
    if (_seamlessPlayback?.call() == false) return null;
    if (target.videoId == _state.current?.videoId) return _loadedUrl;
    final stream = _prefetchedStreams[target.videoId];

    return (stream != null && stream.cacheable) ? stream.url : null;
  }

  /// The URL to queue behind an entry opened with [currentUrl].
  ///
  /// Unlike [_windowUrlFor] this runs before the open, so a repeat has to
  /// be answered with the stream being opened rather than the one still
  /// loaded in the engine.
  String? _nextWindowUrl(String currentUrl) {
    // Seamless playback off: nothing rides behind the playing entry. The
    // backend then reports the finish instead of sliding into the next
    // track, and [_onTrackFinished] inserts the gap before moving on.
    if (_seamlessPlayback?.call() == false) return null;
    final index = _decidedNextIndex();
    if (index == null) return null;
    final target = _state.queue[index];
    if (target.videoId == _state.current?.videoId) return currentUrl;
    final stream = _prefetchedStreams[target.videoId];

    return (stream != null && stream.cacheable) ? stream.url : null;
  }

  /// Keeps the entry queued inside the player in step with the queue.
  ///
  /// Called whenever the queue, the handoff decision or the prefetch
  /// changes. When the next track is not decided, or its URL is not
  /// resolved yet, the queued entry is cleared: the handoff then reopens
  /// the stream the ordinary way instead of playing something stale.
  void _syncWindow() {
    // While a start is in flight the playlist is being replaced; the
    // start path queues the entry itself and syncs once it is up.
    if (_disposed || _state.loading) return;
    final index = _decidedNextIndex();
    final target = index == null ? null : _state.queue[index];
    final url = target == null ? null : _windowUrlFor(target);
    if (target == null || url == null) {
      if (_windowVideoId == null) return;
      _windowVideoId = null;
      _windowUrl = null;
      unawaited(_engine.setNext(null).catchError((Object _) {}));

      return;
    }
    if (target.videoId == _windowVideoId && url == _windowUrl) return;
    _windowVideoId = target.videoId;
    _windowUrl = url;
    unawaited(_engine.setNext(url).catchError((Object _) {}));
  }

  Future<void> _startCurrentAsync(
    Track track,
    int token,
    ResolvedStream? reused,
  ) async {
    ResolvedStream? stream = reused;
    if (stream == null && _cachedUrlFor != null) {
      // Only when a cache is wired in: with none there is nothing to ask, and
      // an await here would move the start of playback by a turn for nothing.
      stream = await _cachedStream(track.videoId);
      if (token != _playToken) return;
    }
    if (stream == null) {
      try {
        stream = await _resolveStreamAndLength(track.videoId);
      } on Object catch (_) {
        stream = null;
      }
    }
    if (token != _playToken) return;
    if (stream == null) {
      // Dead resolve family: restart the backend stack before giving up.
      _seekDuringOpenMs = null;
      if (await _tryBackendRestart(track, token)) return;
      if (token != _playToken) return;
      // A row that cannot be opened must not hold the queue at itself: a
      // downloaded row behind it still plays, and that is the whole point of
      // having downloaded it. Move past it, then report only when there is
      // nothing left to move to.
      if (_skipUnplayable(token)) return;
      _update(
        _state.copyWith(
          loading: false,
          error: _noStreamMessage,
        ),
      );

      return;
    }
    // The decided next track rides along in the same player, so the album
    // runs into it without closing the audio device. The row the URL was
    // decided for is remembered with it: the queue can move while the open
    // is in flight, and pairing the URL with a *later* decision is how a
    // row that is not playing used to be adopted.
    var queuedIndex = _decidedNextIndex();
    var queuedId = _queueRowAt(queuedIndex)?.videoId;
    var queueNext = _nextWindowUrl(stream.url);
    var failure = await _playUrl(stream.url, nextUrl: queueNext);
    // URLs can die server-side before expiry (edge 403 on fresh,
    // IP-correct URLs); retry once under a fresh visitor, whether the
    // dead URL came from prefetch or a direct resolve.
    if (failure != null) {
      final fresh = await _resolveFresh(track.videoId);
      if (token != _playToken) return;
      if (fresh != null) {
        stream = fresh;
        queuedIndex = _decidedNextIndex();
        queuedId = _queueRowAt(queuedIndex)?.videoId;
        queueNext = _nextWindowUrl(fresh.url);
        failure = await _playUrl(fresh.url, nextUrl: queueNext);
      }
    }
    if (token != _playToken) return;
    if (failure != null) {
      // Dead URL family: restart the backend stack before giving up.
      _seekDuringOpenMs = null;
      if (await _tryBackendRestart(track, token)) return;
      if (token != _playToken) return;
      // An open refusal is just as much a dead row as an empty resolve:
      // move to a downloaded row (or the next one) before surfacing it.
      if (_skipUnplayable(token)) return;
      _update(
        _state.copyWith(
          loading: false,
          // The backend's own reason, not a blanket "failed": a refused
          // signed URL reads very differently from a missing stream, and
          // only the backend saw which it was.
          error: () => _playbackFailedMessage(failure),
        ),
      );

      return;
    }
    if (token == _playToken) {
      _loadedVideoId = track.videoId;
      _loadedUrl = stream.url;
      _openFailures = 0;
      final deferredSeek = _seekDuringOpenMs;
      _seekDuringOpenMs = null;
      final resumeAt = _resumeAtMs;
      if (deferredSeek != null) {
        // A seek asked for while this open was in flight: it wins over a
        // restored position, and the open now owns a window to take it.
        _resumeVideoId = null;
        _resumeAtMs = 0;
        _pendingSeekTargetMs = deferredSeek;
        _pendingSeekAt = DateTime.now();
        _pendingSeekRetries = 0;
        await _engine.seekTo(deferredSeek);
        if (token != _playToken) return;
      } else if (resumeAt > 0 && _resumeVideoId == track.videoId) {
        _resumeVideoId = null;
        _resumeAtMs = 0;
        // Booked like a user seek: without a pending target the fresh-start
        // hold publishes 0 until it times out, so the bar, the elapsed label
        // and the media session all read 0:00 while the track plays from
        // the restored position.
        _pendingSeekTargetMs = resumeAt;
        _pendingSeekAt = DateTime.now();
        _pendingSeekRetries = 0;
        await _engine.seekTo(resumeAt);
        if (token != _playToken) return;
      }
      // What the open actually queued, with the row it was decided for.
      // A target whose URL was not resolved yet was not queued at all.
      _windowVideoId = queueNext == null ? null : queuedId;
      _windowUrl = queueNext;
    }
    _update(
      _state.copyWith(
        loading: false,
        playing: true,
        quality: () => _qualityOf(stream),
      ),
    );
    // A queue edit during the open is invisible to _syncWindow (it stays
    // out while loading), so reconcile once the start is up: the entry is
    // replaced or cleared when the next row is no longer the queued one.
    if (token == _playToken) _syncWindow();
    _startTicker(freshStart: true);
    _pauseIfAsked();
    // Schedule the next-track prefetch to fire 10s before this track ends,
    // so the signed URL is fresh at handoff instead of expiring while
    // waiting. If already within the lead window, resolves immediately.
    if (token == _playToken) {
      _schedulePrefetch();
      _cacheUpcoming();
    }
  }

  /// Adopts the entry that took over by itself as the playing track.
  ///
  /// The backend moved inside one audio device, so there is nothing to
  /// open: the state follows the queue, the ticker restarts at zero and
  /// the window is refilled with the track after it.
  void _adoptQueued() {
    final s = _state;
    final index = _decidedNextIndex();
    final queuedId = _windowVideoId;
    final url = _windowUrl;
    // Cleared first: the handover is accounted for, and a second event
    // for the same move must not adopt it twice.
    _windowVideoId = null;
    _windowUrl = null;
    if (queuedId == null) {
      // Nothing is queued, so this is not the queued row taking over: a
      // report that arrives after the window was cleared — a sync that
      // dropped the entry, or an open that replaced the playlist — names
      // no track this queue can adopt. Advancing on it would skip a row,
      // and reopening would cut off the start it might belong to, so it
      // is left alone; the next skip or the end of the track repairs it.
      return;
    }
    if (index == null ||
        index >= s.queue.length ||
        s.queue[index].videoId != queuedId) {
      // The player moved somewhere the queue did not choose — the queue
      // changed under the window. Redo the handoff the ordinary way.
      next(manual: false);

      return;
    }
    final track = s.queue[index];
    // Asked before the state moves: the timer is about the row that just
    // finished, and [_isQueueEnd] reads the index that is still its own.
    // Pausing here would stop the adopted row before it is announced, so
    // the timer is consumed after the adoption instead.
    final stopAfter = _sleepTimerDue();
    final stream = _prefetchedStreams.remove(track.videoId);
    _playbackRequested = true;
    _playToken++;
    _streamRetries = 0;
    _hlsTriedFor = null;
    _recycledForEpisode = false;
    _loadedVideoId = track.videoId;
    _loadedUrl = url;
    _pendingSeekTargetMs = null;
    _pendingSeekAt = null;
    _pendingSeekRetries = 0;
    _update(
      s.copyWith(
        current: () => track,
        index: index,
        loading: false,
        playing: true,
        stopped: false,
        positionMs: 0,
        durationMs: track.durationSec * 1000,
        quality: () => _qualityOf(stream),
        error: () => null,
      ),
    );
    if (stream != null) {
      if (stream.durationSec > 0) {
        updateTrackDurations({track.videoId: stream.durationSec});
      }
    }
    _startTicker(freshStart: true);
    _pauseIfAsked();
    unawaited(_engine.promoteNext().catchError((Object _) {}));
    saveSession();
    if (stopAfter) {
      // The timer's track has ended: the adopted row plays, then stops.
      _clearSleepTimer();
      pause();

      return;
    }
    refreshPrefetch();
  }

  /// Downloads the next few queue rows so a weak or dead connection only
  /// costs the track that is already buffered.
  ///
  /// The current track is not downloaded: the stream proxy captures it as
  /// it plays, which stores the same file without a second copy of the
  /// audio coming down the link. Called when a track opens and from
  /// [refreshPrefetch], so a row enqueued into the window is fetched then
  /// and there rather than on the next change of track.
  void _cacheUpcoming() {
    final download = _downloadTrack;
    if (download == null) return;
    final s = _state;
    if (s.shuffle || s.repeat == RepeatMode.one) return;
    final start = s.index < 0 ? 0 : s.index;
    final ahead = (_downloadAhead?.call() ?? _prefetchLookahead).clamp(
      1,
      _maxDownloadAhead,
    );
    for (var i = start + 1; i < s.queue.length; i++) {
      if (i > start + ahead) break;
      final videoId = s.queue[i].videoId;
      unawaited(download(videoId).catchError((Object _) {}));
    }
  }

  /// Drops any prefetched next-track streams and cancels their resolve.
  void _clearPrefetch() {
    _prefetchGen++;
    _prefetchedStreams.clear();
  }

  /// Cancels the prefetch lead timer. What was already resolved stays: the
  /// queue edit or seek that brought us here did not make those streams
  /// wrong, and re-resolving them on every call defeated the lookahead.
  /// [_clearPrefetch] is the one that drops them.
  void _cancelPrefetchTimer() {
    final timer = _prefetchTimer;
    _prefetchTimer = null;
    timer?.cancel();
    _prefetchGen++;
  }

  /// Returns the lead time before track end at which prefetching should
  /// start. Shorter tracks get a proportionally earlier start since they
  /// end quickly; long tracks are capped at 30s so the signed URL stays
  /// fresh at handoff.
  Duration _prefetchLeadTimeFor(int durationMs) {
    if (durationMs <= 0) return _prefetchMinLeadTime;
    final half = Duration(milliseconds: durationMs ~/ 2);
    const max = Duration(seconds: 30);
    if (half < _prefetchMinLeadTime) return _prefetchMinLeadTime;
    if (half > max) return max;

    return half;
  }

  /// Ensures up to [_prefetchLookahead] tracks ahead are pre-resolved.
  ///
  /// The immediate next track is resolved on a timer so its signed URL
  /// stays fresh at handoff; subsequent tracks are resolved now (their
  /// URLs are cached by the stream resolver and refreshed on consume if
  /// stale). Called on playback start, seek, and queue changes.
  void _schedulePrefetch() {
    _cancelPrefetchTimer();
    final s = _state;
    if (s.current == null || s.stopped || s.loading) return;
    if (s.queue.isEmpty || s.index < 0 || s.index >= s.queue.length) return;
    if (s.shuffle || s.repeat == RepeatMode.one) {
      _clearPrefetch();

      return;
    }

    // Collect queue positions ahead that aren't already prefetched.
    final toPrefetch = <String>[];
    for (
      var i = s.index + 1;
      i < s.queue.length && toPrefetch.length < _prefetchLookahead;
      i++
    ) {
      final vid = s.queue[i].videoId;
      if (!_prefetchedStreams.containsKey(vid)) {
        toPrefetch.add(vid);
      }
    }

    final gen = ++_prefetchGen;
    // The row that will actually take over, prefetched or not: its URL is
    // the one that must be fresh at handoff.
    final immediateNext = s.index + 1 < s.queue.length
        ? s.queue[s.index + 1].videoId
        : null;
    if (toPrefetch.isNotEmpty) {
      // Resolve the lookahead tracks one at a time. A burst of concurrent
      // player/watch requests gets connections dropped by the edge; the
      // first track is resolved first, so pressing next is still instant.
      unawaited(_prefetchSequential(toPrefetch, gen));
    }

    // Schedule the immediate next track close to handoff. This runs even
    // when the lookahead list is already fully resolved: the point of the
    // timer is the pre-handoff refresh.
    final duration = s.durationMs;
    if (duration <= 0 || immediateNext == null) return;
    final remaining = duration - s.positionMs;
    final leadTime = _prefetchLeadTimeFor(duration);
    if (remaining <= leadTime.inMilliseconds) return;
    final delay = Duration(milliseconds: remaining - leadTime.inMilliseconds);
    _prefetchTimer = Timer(delay, () {
      _prefetchTimer = null;
      if (_disposed || gen != _prefetchGen) return;
      // Drop the early resolve and mint a fresh one, so a long track
      // never hands over an expired URL.
      _prefetchedStreams.remove(immediateNext);
      unawaited(_prefetchTrack(immediateNext, gen, force: true));
    });
  }

  /// Resolves a single track's stream in the background and stores it in
  /// the prefetch cache if the generation is still current. [force]
  /// re-resolves even when the track is already cached (the pre-handoff
  /// refresh). Never throws.
  Future<void> _prefetchTrack(
    String videoId,
    int gen, {
    bool force = false,
  }) async {
    if (_disposed || gen != _prefetchGen) return;
    if (!force && _prefetchedStreams.containsKey(videoId)) return;
    ResolvedStream? stream;
    try {
      stream = await _resolveStreamAndLength(videoId, updateDuration: false);
    } on Object catch (_) {
      return;
    }
    if (_disposed || gen != _prefetchGen) return;
    if (stream == null || !stream.cacheable) return;
    _prefetchedStreams[videoId] = stream;
    _syncWindow();
  }

  /// Resolves [videoIds] in order, stopping when the prefetch generation
  /// changes. Sequential on purpose: the edge drops connections when
  /// several player requests are opened at once.
  Future<void> _prefetchSequential(List<String> videoIds, int gen) async {
    for (final videoId in videoIds) {
      if (gen != _prefetchGen || _disposed) return;
      await _prefetchTrack(videoId, gen);
    }
  }

  /// Consumes an armed end-of-X sleep timer when the track that just ran
  /// out was the one it was waiting for, pausing instead of advancing.
  ///
  /// Called from both handoffs: with a next row queued the backend moves
  /// inside its own playlist and [onAdvanced] adopts it, so the check
  /// cannot live in [_onTrackFinished] alone — that only sees the last
  /// entry of the playlist run out, which is the case the timer almost
  /// never gets.
  bool _sleepTimerDue() {
    final s = _state;
    if (s.sleepTimerMode == SleepTimerMode.endOfTrack) return true;

    // Shuffle has no end row (the next one is picked at the handoff), so
    // the promised "pause at the next finish" is every finish.
    return s.sleepTimerMode == SleepTimerMode.endOfQueue &&
        (_isQueueEnd() || s.shuffle);
  }

  bool _sleepTimerStoppedAtFinish() {
    if (!_sleepTimerDue()) return false;
    _clearSleepTimer();
    pause();

    return true;
  }

  /// Advances on natural finish unless explicitly stopped.
  Future<void> _onTrackFinished() async {
    if (_state.stopped) return;
    // Duplicate completed deliveries for one ending arrive back-to-back;
    // without this guard every other song gets skipped. A pending manual
    // seek (e.g. seek-to-end as skip) always counts as a fresh ending.
    final now = DateTime.now();
    final lastFinishAt = _lastFinishAt;
    if (_pendingSeekTargetMs == null &&
        lastFinishAt != null &&
        now.difference(lastFinishAt) < finishDebounce) {
      return;
    }
    _lastFinishAt = now;
    if (_sleepTimerStoppedAtFinish()) return;
    // Seamless playback off: the boundary gets a stretch of silence before
    // the next track opens, so a playlist breathes instead of running the
    // songs together. Anything the listener does during the pause wins.
    final gap = _seamlessPlayback?.call() == false
        ? (_trackGapMs?.call() ?? 0)
        : 0;
    if (gap > 0) {
      final key = _state.current?.videoId;
      final token = _playToken;
      _playbackRequested = false;
      _update(_state.copyWith(playing: false));
      await Future<void>.delayed(Duration(milliseconds: gap));
      if (_disposed || token != _playToken || _state.current?.videoId != key) {
        return;
      }
      // The listener resumed during the pause: their play wins over the
      // advance this gap was about to make.
      if (_state.playing) return;
      // The gap itself cleared the intent while it held the boundary. Restore
      // it before advancing so queue-end radio does not mistake the gap for a
      // listener pause and discard the fetched station.
      _playbackRequested = true;
    }
    next(manual: false);
  }

  /// Appends unseen up-next tracks and starts the first one.
  Future<void> _continueRadio() async {
    final current = _state.current;
    if (current == null) {
      _playbackRequested = false;
      _update(_state.copyWith(playing: false));

      return;
    }
    // The fetch is a network round trip: if the user picked something
    // while it was in flight, their choice wins and this answer is
    // dropped rather than replacing the row they started.
    final token = _playToken;
    List<Track> upcoming;
    try {
      upcoming = await _tube.upNext(
        current.videoId,
        playlistId: current.radioPlaylistId,
      );
    } on Object catch (_) {
      upcoming = [];
    }
    if (token != _playToken ||
        !_playbackRequested ||
        _state.current?.videoId != current.videoId) {
      return;
    }
    final known = _state.queue.map((q) => q.videoId).toSet();
    upcoming = upcoming.where((t) => !known.contains(t.videoId)).toList();
    if (upcoming.isEmpty) {
      _playbackRequested = false;
      _update(_state.copyWith(playing: false));

      return;
    }
    final at = _state.queue.length;
    _update(_state.copyWith(queue: [..._state.queue, ...upcoming], index: at));
    _startCurrent();
  }

  /// Whether a raw engine [pos] read during a fresh-start hold is the
  /// restarted track (clears the hold) rather than the old track's
  /// ghost. True when back near zero, when the position went backwards
  /// between polls, or when the hold times out so a wedged engine never
  /// pins 0 forever.
  ///
  /// A position that merely *moved* proves nothing: the outgoing track's
  /// ghost keeps advancing for a moment after the next one opens, and
  /// letting it through is what made the bar jump forward and then back
  /// to the start on every track change. Only a value at the start of a
  /// track, or one below the last one, is the restart.
  bool _isFreshEnginePosition(int pos) {
    final start = _freshHoldStart;
    final timedOut =
        start != null &&
        DateTime.now().difference(start) >= freshPositionTimeout;
    final lastRawEnginePos = _lastRawEnginePos;
    final restarted =
        pos <= freshPositionThresholdMs ||
        (lastRawEnginePos != null && pos < lastRawEnginePos);
    if (timedOut || restarted) {
      _awaitingFreshPosition = false;

      return true;
    }

    return false;
  }

  /// Polls engine position/duration every 500ms, masking slow seeks and
  /// persisting the session. With [freshStart], the first reads are
  /// held at 0 until the engine demonstrably restarts (see
  /// [_awaitingFreshPosition]): right after a new track opens, the
  /// engine briefly keeps reporting the previous track's position.
  void _startTicker({bool freshStart = false}) {
    _ticker?.cancel();
    if (freshStart) {
      _awaitingFreshPosition = true;
      _freshHoldStart = DateTime.now();
      _lastRawEnginePos = null;
    }
    final token = _playToken;
    _ticker = Timer.periodic(tickerInterval, (_) {
      if (token != _playToken) {
        _ticker?.cancel();
        _ticker = null;

        return;
      }
      _tickOnce(token);
    });
  }

  /// One tick of the playback progress ticker. Resolves position,
  /// duration and playing state, publishes the state, and saves the
  /// session when due.
  void _tickOnce(int token) {
    var rawPos = _engine.positionMs();
    if (rawPos < 0) rawPos = 0;
    final pos = _resolvedPosition(rawPos);
    _lastRawEnginePos = rawPos;
    // A held (likely stale) duration is as wrong as a held position:
    // keep the catalog duration until the engine restarts.
    final len = _awaitingFreshPosition ? 0 : _engine.durationMs();
    final playing = _engine.isPlaying();
    if (token != _playToken) return;
    final cur = _state;
    _update(
      cur.copyWith(
        positionMs: pos,
        durationMs: len > 0 ? len : cur.durationMs,
        playing: playing || cur.loading,
      ),
    );
    if (playing &&
        DateTime.now().millisecondsSinceEpoch - _lastSessionSaveMs >
            _sessionSaveIntervalMs) {
      saveSession();
    }
  }

  /// Resolves the position to publish for this tick: seek target while
  /// pending, 0 for a ghost fresh-engine position, else the raw engine
  /// position.
  int _resolvedPosition(int rawPos) {
    final deferred = _seekDuringOpenMs;
    if (deferred != null) {
      // Still opening: the engine is reading the outgoing track, so publish
      // what the user asked for rather than a position they did not pick.
      return deferred;
    }
    final target = _pendingSeekTargetMs;
    if (target != null) {
      final pendingSeekAt = _pendingSeekAt;
      final age = pendingSeekAt == null
          ? Duration.zero
          : DateTime.now().difference(pendingSeekAt);
      final arrived = (rawPos - target).abs() <= seekArrivalToleranceMs;
      final expired = age >= seekSettleTimeout;
      // Network-stream seeks routinely take seconds (buffer flush +
      // re-request). Report the target until the engine demonstrably
      // arrives (1s window) or a generous timeout elapses.
      if (!expired && !arrived) {
        // A seek handed over while the backend was still opening its stream
        // is dropped there, and the bar then sits on a target the stream
        // never took. Ask again before the target times out: re-asking a
        // seek that is only slow is a no-op, so the worst case costs one
        // extra platform call.
        if (age >= seekRetryAfter && _pendingSeekRetries < maxSeekRetries) {
          _pendingSeekRetries++;
          _pendingSeekAt = DateTime.now();
          unawaited(_engine.seekTo(target));
        }

        return target;
      }
      _pendingSeekTargetMs = null;
      _pendingSeekAt = null;
      _pendingSeekRetries = 0;
      // The engine demonstrably reached the seek target, so the fresh-start
      // hold has nothing left to mask (a deferred or restored seek otherwise
      // made the bar dive to 0 after arriving).
      _awaitingFreshPosition = false;

      return rawPos;
    }
    if (_awaitingFreshPosition) {
      // The new track starts at 0; anything large or frozen here is
      // the old track's ghost. Publish 0 until the engine restarts
      // (back near zero, or moving) or the hold times out.
      return _isFreshEnginePosition(rawPos) ? _staleTail(rawPos) : 0;
    }

    return _staleTail(rawPos);
  }

  /// Hides the previous track's tail.
  ///
  /// A read at, or a poll either side of, where the last song stopped is
  /// that song's tail — the backend's first read after a handover can still
  /// belong to the song that ended. Only the first [staleTailHideReads]
  /// reads are given that reading: past them the guard lets go, so a floor
  /// the new track soon passes can cost a second of 0:00 but never pins the
  /// bar there, and a read far from the floor is never hidden at all.
  int _staleTail(int pos) {
    final floor = _stalePositionFloorMs;
    if (floor <= 0) return pos;
    if (pos < staleTailArmBelowMs) return pos;
    final nearTail = (pos - floor).abs() <= staleTailSlackMs;
    if (_staleTailReads > 0 && nearTail) {
      _staleTailReads--;

      return 0;
    }
    _disarmStaleTail();

    return pos;
  }

  /// Lets the guard go: the next read is published as it is.
  void _disarmStaleTail() {
    _stalePositionFloorMs = 0;
    _staleTailReads = 0;
  }
}
