// Audio backend probe tests: the silent WAV must be a well-formed
// stream a backend can open, and the user-facing copy must name the
// fix. The native probe itself is exercised in the app, not here.

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nixietube/core/player/audio_backend.dart';

// The WAV the probe writes: a 44-byte RIFF header, then one 8-bit sample
// per sample period.

/// Bytes in a RIFF chunk tag: four ASCII characters.
const _tagLength = 4;

/// Where each chunk tag sits in the header.
const _waveTagAt = 8;
const _formatTagAt = 12;
const _dataTagAt = 36;

/// Where each header field the test reads sits.
const _riffSizeAt = 4;
const _audioFormatAt = 20;
const _channelCountAt = 22;
const _sampleRateAt = 24;
const _byteRateAt = 28;
const _blockAlignAt = 32;
const _bitsPerSampleAt = 34;
const _dataSizeAt = 40;

/// The header's full length, and the part of it the RIFF size counts:
/// everything after the 8-byte RIFF/WAVE prelude.
const _headerSizeBytes = 44;
const _riffSizeBaseBytes = 36;

/// What the probe writes by default: 8 kHz mono at 8 bits per sample, so
/// the byte rate is the sample rate.
const _sampleRateHz = 8000;
const _byteRateBytesPerSecond = 8000;
const _bitsPerSample = 8;

/// An unsigned 8-bit sample at mid-level: digital silence.
const _silentSampleByte = 0x80;

/// The data bytes the length test's two durations come to: two seconds at
/// the default rate, and one second at a lower one.
const _twoSecondDataBytes = 16000;
const _lowSampleRateHz = 4000;
const _lowRateDataBytes = 4000;

void main() {
  group('silentWavBytes', () {
    test('writes a valid 8-bit mono PCM header', () {
      final bytes = silentWavBytes();
      final view = ByteData.sublistView(bytes);

      String ascii(int at, int len) =>
          String.fromCharCodes(bytes.sublist(at, at + len));

      expect(ascii(0, _tagLength), 'RIFF');
      expect(ascii(_waveTagAt, _tagLength), 'WAVE');
      expect(ascii(_formatTagAt, _tagLength), 'fmt ');
      expect(ascii(_dataTagAt, _tagLength), 'data');

      // fmt fields: PCM, mono, 8kHz, byte rate, block align, 8 bits.
      expect(view.getUint16(_audioFormatAt, Endian.little), 1); // PCM
      expect(view.getUint16(_channelCountAt, Endian.little), 1); // channels
      expect(
        view.getUint32(_sampleRateAt, Endian.little),
        _sampleRateHz,
      ); // sample rate
      expect(
        view.getUint32(_byteRateAt, Endian.little),
        _byteRateBytesPerSecond,
      ); // byte rate
      expect(view.getUint16(_blockAlignAt, Endian.little), 1); // block align
      expect(
        view.getUint16(_bitsPerSampleAt, Endian.little),
        _bitsPerSample,
      ); // bits per sample

      // Sizes agree: 44-byte header plus one byte per sample.
      const dataSize = 8000;
      expect(
        view.getUint32(_riffSizeAt, Endian.little),
        _riffSizeBaseBytes + dataSize,
      );
      expect(view.getUint32(_dataSizeAt, Endian.little), dataSize);
      expect(bytes.length, _headerSizeBytes + dataSize);
    });

    test('payload is digital silence at mid-level', () {
      final bytes = silentWavBytes();
      final payload = bytes.sublist(_headerSizeBytes);
      expect(payload.every((b) => b == _silentSampleByte), isTrue);
    });

    test('length scales with duration', () {
      expect(
        silentWavBytes(seconds: 2).length,
        _headerSizeBytes + _twoSecondDataBytes,
      );
      expect(
        silentWavBytes(sampleRate: _lowSampleRateHz).length,
        _headerSizeBytes + _lowRateDataBytes,
      );
    });
  });

  group('guidance copy', () {
    test('missing-hint names the fix and the package', () {
      expect(audioBackendMissingHint, contains('mpv'));
      // Every major distro family is covered by one of these.
      expect(audioBackendMissingHint, contains('pacman'));
      expect(audioBackendMissingHint, contains('apt'));
      expect(audioBackendMissingHint, contains('dnf'));
    });
  });
}
