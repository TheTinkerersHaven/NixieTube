// The quality pill's label: what the resolver picked, said in the two
// lengths the Now Playing chrome has room for.

import 'package:flutter_test/flutter_test.dart';

import 'package:nixietube/core/models/stream_quality.dart';

/// The bitrate an AAC profile is reported at.
const _aacBitrate = 128000;

void main() {
  test('an Opus stream names the codec and the rounded bitrate', () {
    const quality = StreamQuality(bitrate: 160000, codec: 'opus');

    expect(quality.codecLabel, 'Opus');
    expect(quality.bitrateLabel, '160 kbps');
    expect(quality.label, 'Opus · 160 kbps');
    // A phone drops the unit: the number next to a codec is a bitrate.
    expect(quality.compactLabel, 'Opus · 160k');
  });

  test('every AAC profile reads as AAC', () {
    for (final codec in ['mp4a.40.2', 'mp4a.40.5', 'mp4a.40.34']) {
      expect(
        StreamQuality(bitrate: _aacBitrate, codec: codec).codecLabel,
        'AAC',
        reason: codec,
      );
    }
  });

  test('an unknown codec is shown as the response named it', () {
    expect(
      const StreamQuality(bitrate: 96000, codec: 'flac').label,
      'FLAC · 96 kbps',
    );
  });

  test('an HLS rendition shows the bitrate it actually fetched', () {
    const quality = StreamQuality(bitrate: 160000, codec: 'hls');

    expect(quality.label, 'HLS · 160 kbps');
    expect(quality.compactLabel, 'HLS · 160k');
  });

  test('a manifest names itself and has no bitrate to show', () {
    const quality = StreamQuality(bitrate: 0, codec: 'hls');

    expect(quality.bitrateLabel, isNull);
    expect(quality.label, 'HLS');
    expect(quality.compactLabel, 'HLS');
    expect(quality.isEmpty, isFalse);
  });

  test('nothing reported is nothing to show', () {
    const quality = StreamQuality(bitrate: 0);

    expect(quality.label, isEmpty);
    expect(quality.isEmpty, isTrue);
  });

  test('a bitrate too small to be a stream is not shown', () {
    // Test doubles and failed reads report 1 bps; printing "0 kbps" for it
    // would be worse than printing nothing.
    expect(const StreamQuality(bitrate: 1).isEmpty, isTrue);
    expect(const StreamQuality(bitrate: 1, codec: 'opus').label, 'Opus');
  });

  test('equal picks compare equal, so the pill does not rebuild', () {
    expect(
      const StreamQuality(bitrate: 160000, codec: 'opus', loudnessDb: 2.29),
      const StreamQuality(bitrate: 160000, codec: 'opus', loudnessDb: 2.29),
    );
    expect(
      const StreamQuality(
        bitrate: 160000,
        codec: 'opus',
        loudnessDb: 2.29,
      ).hashCode,
      const StreamQuality(
        bitrate: 160000,
        codec: 'opus',
        loudnessDb: 2.29,
      ).hashCode,
    );
  });
}
