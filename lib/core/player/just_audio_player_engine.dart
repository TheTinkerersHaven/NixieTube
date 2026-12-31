// just_audio playback engine, implementing [PlayerEngine].
//
// Linux/Windows support comes from `just_audio_media_kit` (registered via
// `JustAudioMediaKit.ensureInitialized()` in main), which drives the
// bundled native backend. Control-plane details (retries, prefetch,
// session) live in [PlayerController].
//
// Playback is a rolling two-entry playlist rather than one URL at a time:
// just_audio keeps the playlist itself and hands it to the platform, so
// ExoPlayer gets a native `ConcatenatingMediaSource` and mpv gets a
// playlist it can prefetch. Both keep one audio device open across the
// boundary and strip the container's priming/padding, which is the
// difference between an album that runs continuously and one that dips
// for a few tens of milliseconds between tracks.

import 'dart:async';
import 'dart:math' as math;

import 'package:just_audio/just_audio.dart' as ja;

import 'package:nixietube/core/player/loudness.dart';
import 'package:nixietube/core/player/player_engine.dart';
import 'package:nixietube/sys/platform_features.dart';

/// The fraction [ja.AudioPlayer.setVolume] wants for an amplitude
/// [fraction] between 0 and 1.
///
/// mpv, which carries the desktop backend, reads its `volume` property as
/// the cube of the amplitude, so a linear fraction sent straight through
/// arrived far quieter than asked (50 % left −18 dB, not −6). The inverse
/// cube root puts the requested amplitude back on that curve; a linear
/// backend takes the fraction untouched.
double engineVolumeFraction(double fraction, {required bool cubic}) =>
    cubic ? math.pow(fraction, _cubeRootExponent).toDouble() : fraction;

/// The exponent that inverts mpv's `(volume)³` volume curve.
const _cubeRootExponent = 1 / 3;

/// [PlayerEngine] backed by just_audio.
class JustAudioPlayerEngine implements PlayerEngine {
  /// Creates the engine and attaches it to a fresh just_audio player, which
  /// stays private: every playback call goes through the engine.
  ///
  /// On Android, attaches a native [ja.AndroidLoudnessEnhancer] to the
  /// player's [ja.AudioPipeline] so positive loudness-normalization boosts
  /// can exceed unity with AOSP's built-in peak-protection limiter. Other
  /// hosts do not support Android audio effects and leave the pipeline null.
  JustAudioPlayerEngine() {
    final platform = currentPlatform();
    if (platform == AppPlatform.android) {
      final enhancer = ja.AndroidLoudnessEnhancer();
      _loudnessEnhancer = enhancer;
      _player = ja.AudioPlayer(
        audioPipeline: ja.AudioPipeline(androidAudioEffects: [enhancer]),
      );
    } else {
      _loudnessEnhancer = null;
      _player = ja.AudioPlayer();
    }
    _stateSub = _player.playerStateStream.listen((state) {
      final processing = state.processingState;
      // Edge-trigger: the backend can report the completed state more
      // than once per natural ending; only the transition into it ends
      // the track, otherwise every other song gets skipped.
      final fresh =
          processing == ja.ProcessingState.completed &&
          _lastProcessing != ja.ProcessingState.completed;
      _lastProcessing = processing;
      if (fresh && !_released) {
        for (final l in List.of(_listeners)) {
          l.onFinished();
        }
      }
    });
    _errorSub = _player.errorStream.listen(_onError);
    _lastIndex = _player.currentIndex;
    _indexSub = _player.currentIndexStream.listen(_onIndex);
  }

  late final ja.AudioPlayer _player;
  late final ja.AndroidLoudnessEnhancer? _loudnessEnhancer;
  bool _enhancerEnabled = false;
  int _gainGen = 0;

  /// Boost values smaller than this are treated as unity (0 dB).
  static const double _negligibleBoostDb = 0.01;
  final List<PlayerEngineListener> _listeners = [];
  late final StreamSubscription<ja.PlayerState> _stateSub;
  late final StreamSubscription<ja.PlayerException> _errorSub;
  late final StreamSubscription<int?> _indexSub;
  bool _released = false;

  /// The entry last seen as active in the player's playlist, so a move
  /// forward can be told apart from the shift a promote causes.
  int? _lastIndex;

  /// Index the backend last reported as playing, kept across the window
  /// edits we make ourselves.
  int _playing = 0;

  /// URL of the entry queued behind the playing one, so asking for the
  /// same one again is free and a stale one is replaced.
  String? _queuedUrl;

  /// Pending playlist edits, see [_serial].
  Future<void> _ops = Future.value();

  /// Ceiling for one playlist edit and for waiting on the chain, see
  /// [_serial].
  static const Duration _editTimeout = Duration(seconds: 4);

  /// Ceiling for waiting on a source that is still opening before a seek,
  /// see [_awaitOpen].
  static const Duration _seekOpenTimeout = Duration(seconds: 3);

  /// Shift behind the bound a millisecond duration is clamped to before it
  /// becomes a [Duration]: 2^62 µs is inside a signed 64-bit int with room
  /// for the microseconds conversion, so a bogus backend value clamps
  /// instead of overflowing.
  static const int _durationClampShift = 62;

  /// Longest a backend error is shown at: a settings row carries it on one
  /// line, and the tail of an mpv message says nothing the head did not.
  static const int _maxErrorChars = 160;

  /// Counts opens, so an open that a newer one has superseded does not
  /// start playing its stream over the newer one's.
  int _playGen = 0;

  /// Last seen processing state, for completed edge-triggering.
  ja.ProcessingState? _lastProcessing;

  /// Completion for the open currently in flight, when one is.
  ///
  /// The backend reports a refused stream through its error stream while
  /// `setUrl` is still waiting on a load that will never complete, so the
  /// open races the error instead of sitting there until a timeout.
  Completer<String?>? _openFailure;

  /// Last reason handed to the listeners, so one failure that the backend
  /// re-reports on every subsequent event is only recovered from once.
  String? _lastError;

  /// The entry that is playing, as fresh as the reports get: the player's
  /// own index is updated before our listener runs, so taking the later
  /// of the two avoids removing an entry that just started.
  int get _active {
    final reported = _player.currentIndex ?? 0;

    return reported > _playing ? reported : _playing;
  }

  @override
  Future<String?> play(String url, {String? nextUrl}) async {
    if (_released) return 'player released';
    final gen = ++_playGen;
    // Pending window edits land first: they address the playlist this is
    // about to replace. Bounded, because a chain that never comes back is
    // exactly the state this open exists to get out of.
    await _ops.timeout(_editTimeout, onTimeout: () => null);
    // A newer open (the user skipped again while this one resolved) owns
    // the player: replacing the playlist here would play this stream over
    // the one the screen has moved on to.
    if (_released || gen != _playGen) return 'superseded';
    // Silence the outgoing stream *before* opening the next one.
    //
    // The backend decides whether a load starts playing from its own flag,
    // and just_audio skips a play request while that flag already reads
    // "playing". A skip used to leave both racing: the pause for the old
    // stream landed either side of the new load, so the new track could be
    // loaded, never started, and never asked to start again — the queue
    // advanced with no sound. Pausing here makes the order deterministic
    // (the load goes in paused), and the play below is then always real.
    try {
      await _player.pause();
    } on Object catch (_) {}
    if (_released || gen != _playGen) return 'superseded';
    // A new window replaces whatever was queued in the old one.
    _queuedUrl = null;
    final failure = Completer<String?>();
    _openFailure = failure;
    try {
      final opened = _player
          .setAudioSources(
            [
              ja.AudioSource.uri(Uri.parse(url)),
              if (nextUrl != null) ja.AudioSource.uri(Uri.parse(nextUrl)),
            ],
            initialIndex: 0,
          )
          .then<Object?>((_) => null, onError: (Object error) => error);
      // Whichever lands first decides the attempt: the load completing, or
      // the backend refusing the stream.
      final outcome = await Future.any<Object?>([opened, failure.future]);
      if (outcome != null) return '$outcome';
      // Superseded while the load ran: the newer open starts its own
      // stream, so this one must not start playing underneath it.
      if (gen != _playGen) {
        return 'superseded';
      }
      _lastIndex = _player.currentIndex ?? 0;
      _playing = _lastIndex ?? 0;
      _queuedUrl = nextUrl;
      // The load is up, so a play request can no longer be dropped for
      // arriving early. just_audio still ignores play() while its flag
      // reads playing, so clear that first and make the request real.
      if (_player.playing) {
        try {
          await _player.pause();
        } on Object catch (_) {}
      }
      if (gen != _playGen) return 'superseded';
      // just_audio's play() future completes when playback *ends* (paused,
      // stopped or finished), not when audio starts. Awaiting it kept the
      // controller in its loading state for the whole song and let the
      // open timeout fire mid-playback, restarting the track.
      unawaited(_player.play().catchError((Object _) {}));
      _lastError = null;

      return null;
    } on Object catch (error) {
      return _describe(error);
    } finally {
      if (identical(_openFailure, failure)) _openFailure = null;
    }
  }

  @override
  Future<void> setNext(String? url) => _serial(() async {
    if (_released) return;
    // Finished entries go, then whatever is queued behind the playing
    // one: this way the window is repaired even if a promote never ran.
    // [_dropFinished] leaves the playing entry at 0, so the rest of the
    // playlist is exactly what has to go — the playing index the player
    // reports is not consulted here, because a report that still names the
    // entry that was just removed would keep a stale one queued.
    await _dropFinished();
    while (_player.audioSources.length > 1) {
      await _player.removeAudioSourceAt(1);
    }
    // Only a no-op when the entry is demonstrably still there: the removal
    // above may have just dropped the very entry [_queuedUrl] names, and
    // returning then would leave the playlist without it while the caller
    // believes its next track is queued.
    if (url == _queuedUrl && _player.audioSources.length > 1) return;
    _queuedUrl = null;
    if (url == null) return;
    await _player.addAudioSource(ja.AudioSource.uri(Uri.parse(url)));
    _queuedUrl = url;
  });

  @override
  Future<void> promoteNext() => _serial(() async {
    if (_released) return;
    // Only the finished entry goes: the one playing keeps the device.
    await _dropFinished();
    _queuedUrl = null;
  });

  @override
  Future<void> pause() async {
    if (_released) return;
    final gen = _playGen;
    try {
      await _player.pause();
    } on Object catch (_) {}
    // A skip that opened a new stream while this pause was in flight owns
    // the player now. The platform call lands after that open's own play
    // request, which would leave the screen on a song parked silently at
    // its first frames — playing, as far as the state is concerned.
    if (!_released && gen != _playGen) {
      unawaited(_player.play().catchError((Object _) {}));
    }
  }

  @override
  Future<void> resume() async {
    if (_released) return;
    try {
      await _player.play();
    } on Object catch (_) {}
  }

  @override
  Future<void> stop() async {
    if (_released) return;
    // A load can finish after the platform has been stopped. Invalidate its
    // generation and wake the open waiter so that continuation cannot issue
    // a fresh play over the stopped state.
    _playGen++;
    final open = _openFailure;
    if (open != null && !open.isCompleted) {
      open.complete('superseded');
    }
    try {
      await _player.stop();
    } on Object catch (_) {}
  }

  @override
  Future<void> seekTo(int ms) async {
    if (_released) return;
    await _awaitOpen();
    if (_released) return;
    try {
      await _player.seek(
        Duration(milliseconds: ms.clamp(0, 1 << _durationClampShift)),
      );
    } on Object catch (_) {}
  }

  @override
  Future<void> setOutputGain(OutputGain gain) async {
    if (_released) return;
    final gen = ++_gainGen;
    final platform = currentPlatform();
    final maxBoost = engineMaxBoostDb(platform);
    final linear = gain.linearVolume.clamp(0.0, 1.0);
    final boostDb = gain.boostDb.clamp(0.0, maxBoost);

    if (_loudnessEnhancer case final enhancer?) {
      // Android path: ExoPlayer handles clean linear attenuation (0..1), and
      // AndroidLoudnessEnhancer handles positive boost (> 0 dB) with AOSP's
      // built-in peak limiter. Keep the enhancer enabled at 0 dB once
      // activated rather than toggling setEnabled on every track skip (which
      // causes audible HAL pops on some Android devices).
      try {
        await _player.setVolume(linear);
      } on Object catch (_) {}
      if (_released || gen != _gainGen) return;
      try {
        if (boostDb > _negligibleBoostDb) {
          await enhancer.setTargetGain(boostDb);
          if (_released || gen != _gainGen) return;
          if (!_enhancerEnabled) {
            _enhancerEnabled = true;
            await enhancer.setEnabled(true);
          }
        } else if (_enhancerEnabled) {
          await enhancer.setTargetGain(0.0);
        }
      } on Object catch (_) {}

      return;
    }

    // Desktop (mpv) and other linear hosts: fold linear attenuation and
    // positive boost into one amplitude ratio bounded by the host ceiling.
    final ceilingAmp = engineVolumeCeiling(platform) / 100.0;
    final amplitude = (linear * LoudnessNormalizer.amplitudeForDb(boostDb))
        .clamp(0.0, ceilingAmp);
    try {
      await _player.setVolume(
        engineVolumeFraction(
          amplitude,
          cubic: engineVolumeIsCubic(platform),
        ),
      );
    } on Object catch (_) {}
  }

  @override
  int positionMs() {
    if (_released) return 0;
    try {
      return _player.position.inMilliseconds.clamp(0, 1 << _durationClampShift);
    } on Object catch (_) {
      return 0;
    }
  }

  @override
  int durationMs() {
    if (_released) return 0;
    try {
      return _player.duration?.inMilliseconds.clamp(
            0,
            1 << _durationClampShift,
          ) ??
          0;
    } on Object catch (_) {
      return 0;
    }
  }

  @override
  bool isPlaying() {
    if (_released) return false;
    try {
      return _player.playing;
    } on Object catch (_) {
      return false;
    }
  }

  @override
  Future<void> release() async {
    if (_released) return;
    _released = true;
    await _stateSub.cancel();
    await _errorSub.cancel();
    await _indexSub.cancel();
    _listeners.clear();
    if (_loudnessEnhancer case final enhancer?) {
      if (_enhancerEnabled) {
        _enhancerEnabled = false;
        try {
          await enhancer.setEnabled(false);
        } on Object catch (_) {}
      }
    }
    try {
      await _player.dispose();
    } on Object catch (_) {}
  }

  @override
  void addListener(PlayerEngineListener listener) {
    _listeners.add(listener);
  }

  @override
  void removeListener(PlayerEngineListener listener) {
    _listeners.remove(listener);
  }

  /// Reports a move *forward* in the playlist: the queued entry took over
  /// because the track in front of it ended. The shift back to index 0
  /// that a promote causes, and the reset a new window causes, are both
  /// silent — they are ours, not a handover.
  void _onIndex(int? index) {
    if (_released || index == null) return;
    final previous = _lastIndex;
    _lastIndex = index;
    _playing = index;
    if (previous == null || index <= previous) return;
    for (final l in List.of(_listeners)) {
      l.onAdvanced();
    }
  }

  /// Runs playlist edits one at a time, in call order: the plugin relays
  /// them to one native playlist, and an insert that lands between a
  /// remove's two steps leaves the window holding the wrong entries.
  ///
  /// Bounded: a just_audio playlist edit can wait forever on the index
  /// event it expects next (its sequence broadcast parks until the playing
  /// index is reported, and a platform that has just gone idle never
  /// reports one). Without the ceiling that stuck edit blocks this chain
  /// for the rest of the session, and every later open — which waits on it
  /// — never reaches the backend: a player that shows a song and no
  /// longer plays anything.
  Future<void> _serial(Future<void> Function() op) {
    final next = _ops.then((_) async {
      try {
        await op().timeout(_editTimeout);
      } on Object catch (_) {
        // Whatever the edit was going to leave queued is unknown now.
        _queuedUrl = null;
      }
    });
    _ops = next;

    return next;
  }

  /// Drops the entries before the playing one, so the window is always
  /// the playing entry followed by the queued one. After a handover —
  /// theirs or ours — the finished entry is still sitting at index 0.
  ///
  /// Which entry plays comes from [_playing], never from the player's own
  /// [ja.AudioPlayer.currentIndex]: that one only catches up when the
  /// backend reports the move, and removing the entry that is still
  /// playing would cut the sound off.
  Future<void> _dropFinished() async {
    var current = _active;
    while (current > 0 && _player.audioSources.isNotEmpty) {
      await _player.removeAudioSourceAt(0);
      current--;
      _playing = current;
      _lastIndex = current;
    }
  }

  /// Turns a backend error into something worth showing.
  ///
  /// A refused CDN stream reads as `Failed to open <very long url>.`; the
  /// URL is noise in a settings row, so it is dropped and what is left is
  /// the part that says what happened.
  static String _describe(Object error) {
    final raw = error is ja.PlayerException
        ? (error.message ?? '')
        : error.toString();
    final text = raw.trim();
    final withoutUrl = text.replaceFirst(
      RegExp(r'\s*Failed to open\b.*$', caseSensitive: false),
      '',
    );
    final cleaned = withoutUrl.trim();
    if (cleaned.isEmpty) return 'the stream was refused';

    return cleaned.length > _maxErrorChars
        ? '${cleaned.substring(0, _maxErrorChars)}…'
        : cleaned;
  }

  /// Routes a backend error to whoever is waiting for it: an open in
  /// flight takes it as its own failure, anything else is a stream dying
  /// under us and goes to the listeners so the controller can recover.
  void _onError(ja.PlayerException error) {
    if (_released) return;
    final message = _describe(error);
    final open = _openFailure;
    if (open != null && !open.isCompleted) {
      // `play` reports this itself; notifying as well would start a second,
      // concurrent recovery for the same failure.
      open.complete(message);

      return;
    }
    if (message == _lastError) return;
    _lastError = message;
    for (final l in List.of(_listeners)) {
      l.onError(message);
    }
  }

  /// Waits for a source that is still opening, where a seek is lost.
  ///
  /// `AudioPlayer.seek` returns without doing anything while the player is in
  /// its loading state, which is exactly the window right after a track is
  /// opened: the bar showed the position that was asked for while the stream
  /// kept playing from where it was. Bounded, so a load that never finishes
  /// still gets the seek (and the controller's own retry behind it).
  Future<void> _awaitOpen() async {
    if (_player.processingState != ja.ProcessingState.loading) return;
    try {
      await _player.playerStateStream
          .firstWhere(
            (state) => state.processingState != ja.ProcessingState.loading,
          )
          .timeout(_seekOpenTimeout);
    } on Object catch (_) {}
  }
}
