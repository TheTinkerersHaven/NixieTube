// What the player got for the stream it is actually playing.
//
// The resolver picks one format out of the several a player response
// offers, so the bitrate and codec of a track are only known once that
// pick has been made. This is that pick, kept for the UI (the quality
// pill) and for loudness compensation.

/// The stream behind the track that is playing.
class StreamQuality {
  /// Creates the record of one resolved format.
  ///
  /// `bitrate` is mandatory because every format carries one, even when
  /// it is the 0 that stands for "a manifest, not a stream"; `codec` and
  /// `loudnessDb` stay null when the player response did not name them.
  const StreamQuality({required this.bitrate, this.codec, this.loudnessDb});

  /// Bits per second of the chosen format; 0 when the response carried
  /// none (an HLS manifest, which is a playlist rather than a stream).
  final int bitrate;

  /// Codec id from the format's mime type: `opus`, `mp4a.40.2`, `hls`.
  final String? codec;

  /// How far the track sits above YouTube's loudness reference, in dB.
  ///
  /// Positive means louder than the reference, and is the amount to take
  /// off to reach it. Null when the player response did not say — the
  /// native clients often do not — in which case normalisation leaves the
  /// track alone rather than guessing.
  final double? loudnessDb;

  /// The codec as a person names it, or null when it was not reported.
  String? get codecLabel => switch (codec) {
    null => null,
    'opus' => 'Opus',
    final other when other.startsWith('mp4a') => 'AAC',
    'vorbis' => 'Vorbis',
    'mp3' => 'MP3',
    'hls' => 'HLS',
    final other => other.toUpperCase(),
  };

  /// The bitrate rounded to whole kbps, or null when there is no number
  /// worth showing: a manifest carries none, and anything under a kbit is
  /// a placeholder rather than a stream.
  String? get bitrateLabel =>
      bitrate < 1000 ? null : '${(bitrate / 1000).round()} kbps';

  /// `Opus · 160 kbps`, with either half dropped when it is missing.
  String get label =>
      [codecLabel, bitrateLabel].whereType<String>().join(' · ');

  /// The same, short enough for a phone's Now Playing header: the
  /// trailing "kbps" is spent where the width is shared with the source
  /// label, and the number beside a codec already reads as a bitrate.
  String get compactLabel => [
    codecLabel,
    if (bitrate < 1000) null else '${(bitrate / 1000).round()}k',
  ].whereType<String>().join(' · ');

  /// True when there is nothing worth showing.
  bool get isEmpty => bitrate < 1000 && codecLabel == null;

  @override
  int get hashCode => Object.hash(bitrate, codec, loudnessDb);

  @override
  bool operator ==(Object other) =>
      other is StreamQuality &&
      other.bitrate == bitrate &&
      other.codec == codec &&
      other.loudnessDb == loudnessDb;
}
