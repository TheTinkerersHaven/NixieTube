// The audio quality the player asks YouTube for.
//
// YouTube offers one stream per codec/bitrate, so "quality" here is a
// ceiling on the bitrate the resolver picks: the highest stream that fits,
// or the lowest one when everything is above it (a small stream beats a
// stall on a slow connection).

/// A bitrate ceiling for the stream the resolver picks.
enum AudioQuality {
  /// Whatever the track offers: the highest bitrate available.
  auto('Auto', 'Best the track offers', null),

  /// ~256 kbps, the top of YouTube's music catalogue.
  high('High', 'Up to 256 kbps', 256000),

  /// ~160 kbps: the Opus stream most tracks carry.
  balanced('Balanced', 'Up to 160 kbps', 160000),

  /// ~128 kbps: the AAC stream, for a weak or metered connection.
  saver('Data saver', 'Up to 128 kbps', 128000);

  const AudioQuality(this.label, this.detail, this.maxBitrate);

  /// Short name shown in a settings row.
  final String label;

  /// What the ceiling means, shown under the row.
  final String detail;

  /// Highest bitrate a stream may have; null means "no ceiling".
  final int? maxBitrate;

  /// The value stored in the config.
  String get key => switch (this) {
    AudioQuality.auto => 'auto',
    AudioQuality.high => 'high',
    AudioQuality.balanced => 'balanced',
    AudioQuality.saver => 'saver',
  };

  /// The quality stored under [key], falling back to [auto].
  static AudioQuality fromKey(String key) => switch (key) {
    'high' => AudioQuality.high,
    'balanced' => AudioQuality.balanced,
    'saver' => AudioQuality.saver,
    _ => AudioQuality.auto,
  };
}
