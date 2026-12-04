// Discord Rich Presence over the local IPC socket — a pure-Dart client,
// replacing the flutter_rust_bridge-backed `flutter_discord_rpc`.
//
// Protocol reference: https://docs.discord.com/developers/topics/rpc
//   - Transport: a unix socket at `<runtime-dir>/discord-ipc-{0..9}`.
//     The client resolves the directory in this order: `XDG_RUNTIME_DIR`,
//     `TMPDIR`, `TMP`, `TEMP`, then `/tmp`.
//   - Frame: `opcode:uint32LE | length:uint32LE | payload:utf8 JSON`.
//   - Opcodes: 0 HANDSHAKE, 1 FRAME, 2 CLOSE, 3 PING, 4 PONG.
//   - Handshake payload (opcode 0): `{"v":1,"client_id":"<app id>"}`.
//     A READY dispatch answers it; an ERROR event reports rejection.
//   - Commands (opcode 1) look like
//     `{"cmd":"SET_ACTIVITY","nonce":"…","args":{"pid":N,"activity":{…}}}`.
//
// Owning the socket (rather than a native library) means no hidden global
// state: there is no one-shot "already initialized" singleton, changing
// the application id takes effect immediately, and a failed connect can
// never leave a half-built client behind.

import 'dart:async';
import 'dart:convert';
import 'dart:io'
    show InternetAddress, InternetAddressType, Platform, Socket, pid;
import 'dart:typed_data';

/// Trims [text] to [limit] characters; blank becomes null so the field is
/// left out of the payload entirely.
String? _clipText(String? text, int limit) {
  if (text == null) return null;
  final trimmed = text.trim();
  if (trimmed.isEmpty) return null;

  return trimmed.length > limit ? trimmed.substring(0, limit) : trimmed;
}

/// Wire opcodes (RPC over IPC).
const int _opHandshake = 0;
const int _opFrame = 1;
const int _opClose = 2;
const int _opPing = 3;
const int _opPong = 4;

/// How many `discord-ipc-N` sockets to probe (N is 0..9).
const int _maxSocketIndex = 10;

/// Upper bound on one frame's payload, in mebibytes. Discord's frames are
/// small; this only guards a corrupt length field from forcing a huge
/// allocation.
const int _maxFrameMiB = 8;

/// Upper bound on one frame's payload, in bytes.
const int _maxFrameBytes = _maxFrameMiB * 1024 * 1024;

/// Each header field — the opcode, then the payload length — is a
/// little-endian uint32, so four bytes; the header is the two of them.
const int _frameFieldBytes = 4;
const int _frameHeaderBytes = _frameFieldBytes * 2;

/// Bits in a byte: the little-endian decoder shifts each byte up by its own
/// offset in bytes, so 8, 16 and 24.
const int _bitsPerByte = 8;

/// How long the socket open and the handshake may take before the attempt
/// is abandoned (the presence is best-effort; the caller retries).
const Duration _connectTimeout = Duration(seconds: 5);

// ---------- Activity payload ----------

/// Activity types Discord accepts over RPC: playing, listening, watching
/// and competing (streaming and custom are not allowed for `SET_ACTIVITY`).
enum DiscordActivityType {
  /// The client shows this as "Playing" and then the app's name.
  playing(0),

  /// The client shows this as "Listening to" and then the app's name.
  listening(2),

  /// The client shows this as "Watching" and then the app's name.
  watching(3),

  /// The client shows this as "Competing in" and then the app's name.
  competing(5);

  const DiscordActivityType(this.value);

  /// Wire value.
  final int value;
}

/// Unix-second timestamps; both set renders a progress bar.
class DiscordTimestamps {
  /// Places the presence's progress bar between the two instants.
  const DiscordTimestamps({this.start, this.end});

  /// Left end of the bar, in seconds since the Unix epoch; null leaves the
  /// bar open at that end.
  final int? start;

  /// Right end of the bar, in seconds since the Unix epoch; null leaves the
  /// bar open at that end.
  final int? end;

  /// Encodes whichever instants are set, under the keys Discord reads.
  Map<String, dynamic> toJson() => {
    if (start != null) 'start': start,
    if (end != null) 'end': end,
  };
}

/// Activity images and hover text. [largeImage] accepts either an asset
/// key registered in the developer portal or an external image URL.
class DiscordAssets {
  /// Names the artwork Discord shows and the text it shows over it.
  const DiscordAssets({this.largeImage, this.largeText});

  /// Either an asset key registered in the developer portal or an external
  /// image URL; null shows no artwork.
  final String? largeImage;

  /// Text Discord shows when the pointer rests on the artwork.
  final String? largeText;

  /// Whether neither field is set, so there is no artwork to send.
  bool get isEmpty => largeImage == null && largeText == null;

  /// Encodes the set fields under the keys Discord reads.
  Map<String, dynamic> toJson() => {
    if (largeImage != null) 'large_image': largeImage,
    if (largeText != null) 'large_text': largeText,
  };
}

/// A custom button under the presence (max 2; label 1–32, url 1–512).
class DiscordButton {
  /// Cuts the label and the URL to the lengths Discord accepts.
  DiscordButton({required String label, required String url})
    : label = _clipText(label, _labelLimit) ?? '',
      url = url.length > _urlLimit ? url.substring(0, _urlLimit) : url;

  /// Text on the button, already cut to 32 characters.
  final String label;

  /// Address the button opens, already cut to 512 characters.
  final String url;

  static const _labelLimit = 32;
  static const _urlLimit = 512;

  /// Encodes the pair under the keys Discord reads.
  Map<String, dynamic> toJson() => {'label': label, 'url': url};
}

/// Discord caps these fields at 128 characters.
const int discordTextLimit = 128;

/// The presence we push, mirroring the documented activity object. Only
/// the fields NixieTube uses are modelled.
class DiscordActivity {
  /// Trims the two text lines to what Discord renders and keeps at most two
  /// buttons.
  DiscordActivity({
    this.name,
    String? details,
    String? state,
    this.timestamps,
    this.assets,
    List<DiscordButton>? buttons,
    this.type = DiscordActivityType.listening,
  }) : details = _clipText(details, discordTextLimit),
       state = _clipText(state, discordTextLimit),
       // Discord renders at most two buttons.
       buttons = buttons == null || buttons.isEmpty
           ? const []
           : List<DiscordButton>.unmodifiable(buttons.take(2));

  /// The activity's headline: the text Discord puts on the status line,
  /// above [details].
  ///
  /// When this is absent Discord fills it in with the *application* name
  /// instead — verified on the live client, which answers a `SET_ACTIVITY`
  /// sent without one with `"name":"NixieTube"`. So a client that lets the
  /// user choose that line has to send it; omit it and the app name shows
  /// no matter what the other fields say.
  final String? name;

  /// What the player is doing (second line).
  final String? details;

  /// Party status / custom status (third line).
  final String? state;

  /// Where the progress bar starts and ends; null shows no bar.
  final DiscordTimestamps? timestamps;

  /// The artwork under the presence; null sends no image.
  final DiscordAssets? assets;

  /// Up to two buttons, in the order Discord shows them.
  final List<DiscordButton> buttons;

  /// Whether the presence reads as playing, listening, watching or competing.
  final DiscordActivityType type;

  /// Encodes the activity Discord's `SET_ACTIVITY` takes, leaving out every
  /// unset field.
  Map<String, dynamic> toJson() => {
    'type': type.value,
    if (name != null) 'name': name,
    if (details != null) 'details': details,
    if (state != null) 'state': state,
    if (timestamps case final timestamps?) 'timestamps': timestamps.toJson(),
    if (assets case final assets? when !assets.isEmpty)
      'assets': assets.toJson(),
    if (buttons.isNotEmpty) 'buttons': [for (final b in buttons) b.toJson()],
  };
}

// ---------- Framing ----------

/// Encodes one wire frame: little-endian opcode and payload length,
/// followed by the UTF-8 payload.
Uint8List encodeRpcFrame(int opcode, String payload) {
  final body = utf8.encode(payload);
  final out = Uint8List(_frameHeaderBytes + body.length);
  final header = ByteData.view(out.buffer);
  header.setUint32(0, opcode, Endian.little);
  // The payload length follows the opcode, one field in.
  header.setUint32(_frameFieldBytes, body.length, Endian.little);
  out.setRange(_frameHeaderBytes, out.length, body);

  return out;
}

/// The handshake frame (opcode 0): `{"v":1,"client_id":"…"}`.
Uint8List encodeHandshakeFrame(String clientId) =>
    encodeRpcFrame(_opHandshake, jsonEncode({'v': 1, 'client_id': clientId}));

/// A `SET_ACTIVITY` frame (opcode 1). A null [activity] clears the
/// presence, which is how Discord expects a teardown to be expressed.
Uint8List encodeSetActivityFrame({
  required int processId,
  required DiscordActivity? activity,
  required String nonce,
}) => encodeRpcFrame(
  _opFrame,
  jsonEncode({
    'cmd': 'SET_ACTIVITY',
    'nonce': nonce,
    'args': {'pid': processId, 'activity': activity?.toJson()},
  }),
);

/// Raised when the peer sends a frame we cannot make sense of.
class RpcProtocolException implements Exception {
  /// Carries the reason a frame was rejected.
  const RpcProtocolException(this.message);

  /// What was wrong with the frame, as a sentence for the log.
  final String message;

  @override
  String toString() => 'RpcProtocolException: $message';
}

/// Reassembles frames from a byte stream: the socket delivers arbitrary
/// chunk boundaries, so frames are buffered until complete.
class RpcFrameReader {
  final List<int> _pending = <int>[];

  /// Appends [chunk] and returns every frame that is now complete.
  ///
  /// Throws [RpcProtocolException] on a frame length that cannot be
  /// legitimate, which means the stream is no longer trustworthy.
  List<({int opcode, String payload})> add(List<int> chunk) {
    _pending.addAll(chunk);
    final frames = <({int opcode, String payload})>[];
    while (_pending.length >= _frameHeaderBytes) {
      final opcode = _u32(_pending, 0);
      final length = _u32(_pending, _frameFieldBytes);
      if (length < 0 || length > _maxFrameBytes) {
        throw RpcProtocolException('implausible frame length $length');
      }
      if (_pending.length < _frameHeaderBytes + length) break;
      final body = _pending.sublist(
        _frameHeaderBytes,
        _frameHeaderBytes + length,
      );
      _pending.removeRange(0, _frameHeaderBytes + length);
      frames.add((
        opcode: opcode,
        payload: utf8.decode(body, allowMalformed: true),
      ));
    }

    return frames;
  }

  static int _u32(List<int> bytes, int at) =>
      bytes[at] |
      (bytes[at + 1] << _bitsPerByte) |
      (bytes[at + 2] << (_bitsPerByte * 2)) |
      (bytes[at + 3] << (_bitsPerByte * 3));
}

// ---------- Client ----------

/// The RPC operations the presence drives. Injectable so tests exercise
/// the retry loop without a live Discord client.
abstract interface class DiscordRpc {
  /// Whether the IPC link is up. Only meaningful once [initialize] has
  /// succeeded.
  bool get isConnected;

  /// Records the application id the handshake presents; nothing is sent until
  /// `connect` runs.
  Future<void> initialize(String appId);

  /// Opens a socket and handshakes on it, throwing when Discord is absent or
  /// refuses the application id.
  Future<void> connect();

  /// Publishes the presence, replacing whatever Discord shows for this
  /// application.
  Future<void> setActivity(DiscordActivity activity);

  /// Removes the presence this application published.
  Future<void> clearActivity();

  /// Ends the session, telling Discord first where the link is up.
  Future<void> disconnect();
}

/// One IPC session, holding the state that belongs to that socket alone:
/// the frame reassembler, the handshake completer and the subscription
/// that feeds them.
///
/// Scoping that state per connection is what makes a teardown safe.
/// Discord answers a CLOSE with a CLOSE frame of its own, so a retiring
/// socket keeps talking for a moment after we stop listening to it, while
/// the next session has already started. With one shared reader and
/// completer those trailing frames complete — or fail — the *new*
/// handshake, which is how a dead session's error gets reported as a fresh
/// connect failure. A session only ever touches the client while it is
/// still the current one.
class _IpcSession {
  _IpcSession(this.socket);

  final Socket socket;
  final RpcFrameReader reader = RpcFrameReader();
  final Completer<void> handshake = Completer<void>();
  // Cancelled by _retire() when the session is torn down, not in the
  // function that creates it — so the rule stays off by design here.
  // ignore: cancel_subscriptions
  StreamSubscription<List<int>>? subscription;
}

/// Pure-Dart Discord IPC client.
///
/// The lifecycle mirrors what a presence needs and nothing more: the
/// socket is opened and handshaked in [connect], and [disconnect] closes
/// it. Reconnection is the caller's business (NixieTube runs a periodic
/// retry), so this class never retries on its own.
class DiscordIpcClient implements DiscordRpc {
  /// Probes the given socket paths, or the protocol's own list when
  /// `socketPaths` is null.
  DiscordIpcClient({List<String>? socketPaths})
    : _socketPaths = socketPaths ?? defaultSocketPaths();

  /// Candidate socket paths, in the order the protocol defines.
  final List<String> _socketPaths;

  _IpcSession? _session;
  bool _connected = false;
  Future<void>? _connectInFlight;
  String? _clientId;
  int _nonce = 0;

  @override
  bool get isConnected => _connected && (_session != null);

  /// Records the application id. Nothing else happens here: unlike the
  /// native client there is no global to stand up, so a bad id surfaces
  /// as an ERROR on the handshake instead.
  @override
  Future<void> initialize(String appId) async {
    _clientId = appId.trim();
  }

  /// Opens the first reachable socket and handshakes on it.
  ///
  /// Throws when no socket is reachable (Discord not running) or the
  /// handshake is rejected (unknown application id), so the caller can
  /// report the real cause.
  @override
  Future<void> connect() async {
    final clientId = _clientId;
    if (clientId == null || clientId.isEmpty) {
      throw StateError('no Discord application id configured');
    }
    // Serialize: a second caller while one is in flight awaits the
    // same attempt instead of opening a parallel socket (the
    // superseded session would otherwise leave its handshake
    // completer dangling for the full timeout).
    final inFlight = _connectInFlight;
    if (inFlight != null) return inFlight;
    final future = _doConnect(clientId);
    _connectInFlight = future;
    try {
      await future;
    } finally {
      _connectInFlight = null;
    }
  }

  @override
  Future<void> setActivity(DiscordActivity activity) async {
    if (!isConnected) throw StateError('Discord IPC link is not up');
    await _send(
      encodeSetActivityFrame(
        processId: pid,
        activity: activity,
        nonce: _nextNonce(),
      ),
    );
  }

  /// Clears the presence (`SET_ACTIVITY` with a null activity).
  @override
  Future<void> clearActivity() async {
    if (!isConnected) return;
    await _send(
      encodeSetActivityFrame(
        processId: pid,
        activity: null,
        nonce: _nextNonce(),
      ),
    );
  }

  /// Closes the session, telling Discord first when the link is up.
  ///
  /// The teardown is the CLOSE *opcode*, which the RPC docs define as the
  /// way either side ends a session; it answers with a clean
  /// `1000 client disconnect`. A `{"cmd":"CLOSE"}` command frame is not a
  /// substitute: every command frame must carry a nonce, so Discord
  /// rejects that one with `4000 Payload requires a nonce`.
  @override
  Future<void> disconnect() async {
    if (_connected) {
      try {
        await _write(_opClose, '{}');
      } on Object catch (_) {}
    }
    _connected = false;
    final session = _session;
    _session = null;
    if (session != null) await _retire(session);
  }

  /// The `discord-ipc-{0..9}` paths in the order the protocol documents:
  /// `XDG_RUNTIME_DIR`, `TMPDIR`, `TMP`, `TEMP`, then `/tmp`, each probed
  /// for every index before moving on to the next directory.
  static List<String> defaultSocketPaths([Map<String, String>? env]) {
    final environment = env ?? Platform.environment;
    final dirs = <String>[
      for (final key in const ['XDG_RUNTIME_DIR', 'TMPDIR', 'TMP', 'TEMP'])
        if (environment[key] case final dir? when dir.isNotEmpty) dir,
      '/tmp',
    ];

    return [
      for (final dir in dirs)
        for (var i = 0; i < _maxSocketIndex; i++) '$dir/discord-ipc-$i',
    ];
  }

  Future<void> _doConnect(String clientId) async {
    await disconnect();
    final session = _IpcSession(await _openSocket());
    _session = session;
    session.subscription = session.socket.listen(
      (chunk) => _onData(session, chunk),
      onDone: () => _onClosed(session),
      onError: (Object _) => _onClosed(session),
      cancelOnError: true,
    );
    try {
      session.socket.add(encodeHandshakeFrame(clientId));
      await session.handshake.future.timeout(
        _connectTimeout,
        onTimeout: () => throw TimeoutException('no READY from Discord'),
      );
      _connected = true;
    } catch (_) {
      await _retire(session);
      rethrow;
    }
  }

  String _nextNonce() => '$pid-${_nonce++}';

  Future<void> _send(Uint8List frame) async {
    final session = _session;
    if (session == null) throw StateError('Discord IPC link is not up');
    session.socket.add(frame);
    await session.socket.flush();
  }

  Future<void> _write(int opcode, String payload) =>
      _send(encodeRpcFrame(opcode, payload));

  void _onData(_IpcSession session, List<int> chunk) {
    // A socket that has been superseded must not touch live state, even
    // if the OS still has bytes queued for it.
    if (!identical(_session, session)) return;
    List<({int opcode, String payload})> frames;
    try {
      frames = session.reader.add(chunk);
    } on RpcProtocolException {
      _onClosed(session);

      return;
    }
    for (final frame in frames) {
      switch (frame.opcode) {
        case _opFrame:
          _onPayload(session, frame.payload);
        case _opPing:
          // The server checks we are alive; echo the nonce back.
          unawaited(_write(_opPong, frame.payload).catchError((_) {}));
        case _opClose:
          _onRemoteClose(session, frame.payload);
        default:
          break;
      }
    }
  }

  /// Handles the server closing the link. Discord answers a *rejected*
  /// handshake this way — the reason arrives in the CLOSE payload as
  /// `{"code":4000,"message":"…"}` (verified against the live client),
  /// so it is read from here rather than letting the attempt run out its
  /// connect timeout with no explanation.
  void _onRemoteClose(_IpcSession session, String payload) {
    if (!identical(_session, session)) return;
    final handshake = session.handshake;
    if (!handshake.isCompleted) {
      String? reason;
      try {
        final json = jsonDecode(payload);
        if (json is Map) reason = json['message']?.toString();
      } on Object catch (_) {}
      handshake.completeError(
        StateError(reason ?? 'Discord closed the IPC connection'),
      );
    }
    _onClosed(session);
  }

  /// Handles one FRAME payload: READY completes the handshake, ERROR
  /// fails it (and is otherwise ignored — we subscribe to no events).
  void _onPayload(_IpcSession session, String payload) {
    Map<String, dynamic> json;
    try {
      final decoded = jsonDecode(payload);
      if (decoded is! Map) return;
      json = decoded.cast<String, dynamic>();
    } on Object catch (_) {
      return;
    }
    final evt = json['evt'];
    final handshake = session.handshake;
    if (evt == 'READY') {
      if (!handshake.isCompleted) handshake.complete();

      return;
    }
    if (evt == 'ERROR') {
      final data = json['data'];
      final message = data is Map
          ? (data['message'] ?? 'error ${data['code']}')
          : 'handshake rejected';
      if (!handshake.isCompleted) {
        handshake.completeError(StateError('$message'));
      }
    }
  }

  void _onClosed(_IpcSession session) {
    if (!identical(_session, session)) return;
    final wasConnected = _connected;
    _connected = false;
    _session = null;
    if (!wasConnected) {
      // The socket died before READY: fail whoever is waiting so the
      // connect attempt ends instead of hitting its timeout.
      final handshake = session.handshake;
      if (!handshake.isCompleted) {
        handshake.completeError(
          StateError('Discord closed the IPC connection'),
        );
      }
    }
    unawaited(_retire(session));
  }

  /// Tears a session down for good: stop listening first, so nothing it
  /// still has queued can be mistaken for the next session's traffic.
  Future<void> _retire(_IpcSession session) async {
    final handshake = session.handshake;
    if (!handshake.isCompleted) {
      handshake.completeError(StateError('Discord IPC link closed'));
    }
    try {
      await session.subscription?.cancel();
    } on Object catch (_) {}
    session.subscription = null;
    try {
      await session.socket.close();
    } on Object catch (_) {}
    try {
      await session.socket.done;
    } on Object catch (_) {}
  }

  /// Connects to the first socket that accepts us.
  Future<Socket> _openSocket() async {
    Object? last;
    for (final path in _socketPaths) {
      try {
        return await Socket.connect(
          InternetAddress(path, type: InternetAddressType.unix),
          0,
          timeout: _connectTimeout,
        );
      } on Object catch (e) {
        last = e;
      }
    }
    throw StateError(
      last == null
          ? 'no Discord IPC socket found (is Discord running?)'
          : 'no Discord IPC socket reachable: $last',
    );
  }
}
