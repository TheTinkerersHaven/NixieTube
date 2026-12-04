// Audio backend probe: detects a missing/unusable native audio
// library (libmpv on Linux) before the user tries to play anything.
//
// Without this, a missing backend only fails on the first play: the
// native layer prints to the console and the open hangs until the
// 20s play timeout — indistinguishable from a freeze. Probing at
// startup lets the app refuse playback instantly with instructions.
//
// The probe plays a locally generated silent WAV through a throwaway
// player: no network, no assets, and it exercises exactly the same
// native initialization path a real stream would.

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:just_audio/just_audio.dart' as ja;

/// Outcome of [probeAudioBackend].
enum AudioBackendStatus {
  /// Native backend opened the silent file: playback can proceed.
  ok,

  /// Backend is present but could not be used (library missing, no
  /// device, refusal to open) — treat as broken for the user.
  unavailable,

  /// Neither ok nor unavailable (probe itself failed, e.g. sandboxed
  /// filesystem). Shown as "could not verify".
  unknown,
}

/// Result of [probeAudioBackend]: the status plus the user-facing
/// explanation to show when playback is refused.
class AudioBackendProbe {
  /// Records one probe's verdict; [message] is the wording to show the
  /// user and is null when the backend is fine.
  const AudioBackendProbe(this.status, this.message);

  /// What the probe found.
  final AudioBackendStatus status;

  /// Null when [status] is ok.
  final String? message;
}

/// Distro-agnostic install hint. Arch names `mpv`, Debian/Ubuntu
/// `libmpv1` + `mpv`, Fedora `mpv-libs`; pointing at the mpv package
/// covers all of them since the native build uses libmpv.
const audioBackendMissingHint =
    'The audio engine (mpv) is missing or could not be loaded. '
    'Install mpv for your distribution — e.g. "sudo pacman -S mpv", '
    '"sudo apt install mpv" or "sudo dnf install mpv" — then restart '
    'NixieTube.';

// Canonical 44-byte PCM WAV header: the RIFF, fmt and data chunk fields,
// then the samples. Offsets are bytes from the start of the file.

/// Byte the RIFF chunk-size field sits at.
const _riffSizeOffset = 4;

/// Bytes the RIFF chunk size adds to the data size: everything past the
/// first 8 header bytes.
const _riffSizeOverhead = 36;

/// Byte the `WAVE` form type sits at.
const _waveFormOffset = 8;

/// Byte the `fmt ` subchunk id sits at.
const _fmtChunkOffset = 12;

/// Byte the fmt subchunk's own size field sits at.
const _fmtChunkSizeOffset = 16;

/// Bytes a PCM fmt subchunk takes.
const _pcmFmtChunkBytes = 16;

/// Byte the audio-format field sits at; 1 is PCM.
const _audioFormatOffset = 20;

/// Byte the channel-count field sits at.
const _channelCountOffset = 22;

/// Byte the sample-rate field sits at.
const _sampleRateOffset = 24;

/// Byte the byte-rate field sits at.
const _byteRateOffset = 28;

/// Byte the block-align field sits at.
const _blockAlignOffset = 32;

/// Byte the bits-per-sample field sits at.
const _bitsPerSampleOffset = 34;

/// Bits in one sample: 8-bit unsigned.
const _bitsPerSample = 8;

/// Byte the `data` subchunk id sits at.
const _dataChunkOffset = 36;

/// Byte the `data` subchunk's size field sits at.
const _dataChunkSizeOffset = 40;

/// Bytes before the first sample: the whole header.
const _wavHeaderBytes = 44;

/// Mid-level 8-bit sample: unsigned silence sits at half scale, not zero.
const _silenceSampleByte = 0x80;

/// Builds a valid PCM WAV of digital silence. 8-bit unsigned samples
/// sit at mid-level (0x80), 8kHz mono keeps it tiny while still being
/// a well-formed stream a backend can open.
Uint8List silentWavBytes({int seconds = 1, int sampleRate = 8000}) {
  final samples = sampleRate * seconds;
  final dataSize = samples; // 1 byte per sample
  final bytes = ByteData(_wavHeaderBytes + dataSize);
  void ascii(int at, String s) {
    for (var i = 0; i < s.length; i++) {
      bytes.setUint8(at + i, s.codeUnitAt(i));
    }
  }

  ascii(0, 'RIFF');
  bytes.setUint32(_riffSizeOffset, _riffSizeOverhead + dataSize, Endian.little);
  ascii(_waveFormOffset, 'WAVE');
  ascii(_fmtChunkOffset, 'fmt ');
  bytes.setUint32(
    _fmtChunkSizeOffset,
    _pcmFmtChunkBytes,
    Endian.little,
  ); // PCM chunk size
  bytes.setUint16(_audioFormatOffset, 1, Endian.little); // format: PCM
  bytes.setUint16(_channelCountOffset, 1, Endian.little); // channels
  bytes.setUint32(_sampleRateOffset, sampleRate, Endian.little);
  bytes.setUint32(_byteRateOffset, sampleRate, Endian.little); // byte rate
  bytes.setUint16(_blockAlignOffset, 1, Endian.little); // block align
  bytes.setUint16(
    _bitsPerSampleOffset,
    _bitsPerSample,
    Endian.little,
  ); // bits per sample
  ascii(_dataChunkOffset, 'data');
  bytes.setUint32(_dataChunkSizeOffset, dataSize, Endian.little);
  for (var i = 0; i < samples; i++) {
    bytes.setUint8(_wavHeaderBytes + i, _silenceSampleByte);
  }

  return bytes.buffer.asUint8List();
}

/// Writes a silent WAV to a temp file and plays it through a
/// throwaway player, never for longer than [timeout]. Any throw or
/// timeout maps to [AudioBackendStatus.unavailable]/`unknown`.
Future<AudioBackendProbe> probeAudioBackend({
  Duration timeout = const Duration(seconds: 8),
}) async {
  final player = ja.AudioPlayer();
  File? wav;
  try {
    final dir = await Directory.systemTemp.createTemp('nixietube-audio-probe');
    wav = File('${dir.path}/silence.wav');
    await wav.writeAsBytes(silentWavBytes(), flush: true);
    await player.setUrl(Uri.file(wav.path).toString()).timeout(timeout);

    return const AudioBackendProbe(AudioBackendStatus.ok, null);
  } on TimeoutException {
    return const AudioBackendProbe(
      AudioBackendStatus.unknown,
      'The audio engine did not respond, so playback could not be '
      'verified. Play something and watch for errors; if it fails, '
      'reinstall mpv and restart.',
    );
  } on Object catch (_) {
    return const AudioBackendProbe(
      AudioBackendStatus.unavailable,
      audioBackendMissingHint,
    );
  } finally {
    try {
      await player.dispose().timeout(const Duration(seconds: 3));
    } on Object catch (_) {}
    try {
      if (wav != null) await wav.parent.delete(recursive: true);
    } on Object catch (_) {}
  }
}
