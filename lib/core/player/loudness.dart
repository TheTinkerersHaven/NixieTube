// Loudness normalization math and two-stage output gain decomposition.
//
// Pure Dart — no Flutter or platform imports — so every LUFS target, cap,
// headroom rule, and attenuation/boost split can be unit-tested directly.

import 'dart:math' show ln10, log, max, pow;

/// Reference level YouTube's `audioConfig.loudnessDb` is measured against,
/// in LUFS (integrated loudness units relative to full scale).
///
/// A track mastered at −9 LUFS reports `loudnessDb ≈ +5.0`; a quiet master
/// at −18 LUFS reports `loudnessDb ≈ −4.0`.
const double youtubeReferenceLufs = -14.0;

/// Maximum attenuation the normalizer will apply to a loud master, in dB.
const double maxNormalizationCutDb = 12.0;

/// Maximum positive boost the normalizer will apply to a quiet master, in dB.
///
/// Kept at +6 dB so boosted tracks stay inside mpv's +6.8 dB native ceiling
/// on desktop and inside Android `LoudnessEnhancer`'s transparent zone before
/// audible pumping/compression sets in.
const double maxNormalizationBoostDb = 6.0;

/// Decibel base and amplitude-ratio divisor (`amp = 10^(dB / 20)`).
const int _decibelBase = 10;
const int _decibelDivisor = 20;

/// Full-scale fader value on the app's 0–100 slider scale.
const double _fullScaleVolume = 100.0;

/// Target integrated loudness preset for volume normalization.
///
/// Mirrors the three-tier model proven by Spotify: [loud] keeps playback
/// punchy and close to modern music masters without crushing general volume,
/// [normal] matches YouTube/Spotify's −14 LUFS reference, and [quiet]
/// preserves maximum headroom for low-level listening.
enum NormalizationLevel {
  /// −11 LUFS: daily listening & mobile default; cuts typical modern pop by
  /// only ~2 dB while lifting quiet tracks up to +6 dB.
  loud(
    key: 'loud',
    label: 'Loud',
    targetLufs: -11.0,
    detail: 'Matches modern music loudness (−11 LUFS) with gentler cuts',
  ),

  /// −14 LUFS: YouTube & Spotify standard reference; preserves full dynamic
  /// range with minimal boosting.
  normal(
    key: 'normal',
    label: 'Normal',
    targetLufs: -14.0,
    detail: 'Standard streaming reference (−14 LUFS) for full dynamic range',
  ),

  /// −18 LUFS: conservative reference for quiet rooms and high headroom.
  quiet(
    key: 'quiet',
    label: 'Quiet',
    targetLufs: -18.0,
    detail: 'Lower playback target (−18 LUFS) for quiet listening',
  );

  const NormalizationLevel({
    required this.key,
    required this.label,
    required this.targetLufs,
    required this.detail,
  });

  /// Config persistence key stored under `audio.normalizationLevel`.
  final String key;

  /// Short user-facing name shown in the Settings choice control.
  final String label;

  /// Target integrated loudness in LUFS.
  final double targetLufs;

  /// One-line explanation shown in the Settings subtitle.
  final String detail;

  /// Parses a stored config [key], defaulting to [NormalizationLevel.loud].
  static NormalizationLevel fromKey(String key) {
    for (final level in values) {
      if (level.key == key) return level;
    }

    return NormalizationLevel.loud;
  }
}

/// Output gain decomposed into two stages:
/// - `linearVolume` in `0.0..1.0` for clean attenuation (never amplifies),
/// - `boostDb` `>= 0.0` for positive gain above unity (routed to
///   `AndroidLoudnessEnhancer` on Android or mpv volume above 100 on desktop).
typedef OutputGain = ({double linearVolume, double boostDb});

/// Pure loudness normalization and gain composition helpers.
abstract final class LoudnessNormalizer {
  /// Linear amplitude ratio for a signed gain in decibels.
  static double amplitudeForDb(double gainDb) =>
      pow(_decibelBase, gainDb / _decibelDivisor).toDouble();

  /// Signed gain in decibels for a positive linear amplitude [ratio].
  static double dbForAmplitude(double ratio) =>
      _decibelDivisor * log(ratio) / ln10;

  /// Estimated integrated loudness (LUFS) from YouTube's `loudnessDb`.
  static double trackLufs(double youtubeLoudnessDb) =>
      youtubeReferenceLufs + youtubeLoudnessDb;

  /// Effective normalization correction in dB for a track with
  /// [loudnessDb] (relative to −14 LUFS), or `null` when normalization is
  /// off or the track carries no loudness measurement.
  ///
  /// Cuts are bounded by [maxNormalizationCutDb]. Positive boosts are bounded
  /// by both [maxNormalizationBoostDb] and the total upward room left before
  /// [hostMaxBoostDb], taking any headroom from [userVolume] (< 100%) and
  /// [attenuationDb] (> 0 dB) into account.
  static double? correctionDb({
    required bool enabled,
    required double? loudnessDb,
    required NormalizationLevel level,
    required int userVolume,
    required double attenuationDb,
    required double hostMaxBoostDb,
  }) {
    if (!enabled || loudnessDb == null) return null;

    final wanted = (level.targetLufs - trackLufs(loudnessDb)).clamp(
      -maxNormalizationCutDb,
      maxNormalizationBoostDb,
    );
    if (userVolume <= 0) return wanted;

    final clampedVolume = userVolume.clamp(0, 100);
    final baseDb =
        dbForAmplitude(clampedVolume / _fullScaleVolume) -
        max(0.0, attenuationDb);
    final deliverableBoost = (max(0.0, hostMaxBoostDb) - baseDb).clamp(
      0.0,
      maxNormalizationBoostDb,
    );

    return wanted.clamp(-maxNormalizationCutDb, deliverableBoost);
  }

  /// Composes [userVolume] (0–100), [attenuationDb] (>= 0), and an optional
  /// normalization [correctionDb] in decibel space, then splits the result
  /// cleanly at unity (`0 dB`) into attenuation + positive boost.
  static OutputGain composeOutputGain({
    required int userVolume,
    required double attenuationDb,
    required double? correctionDb,
    required double hostMaxBoostDb,
  }) {
    final clampedVolume = userVolume.clamp(0, 100);
    if (clampedVolume <= 0) {
      return (linearVolume: 0.0, boostDb: 0.0);
    }
    final sliderDb = dbForAmplitude(clampedVolume / _fullScaleVolume);
    final netDb = sliderDb - max(0.0, attenuationDb) + (correctionDb ?? 0.0);
    if (netDb <= 0.0) {
      return (
        linearVolume: amplitudeForDb(netDb).clamp(0.0, 1.0),
        boostDb: 0.0,
      );
    }

    return (
      linearVolume: 1.0,
      boostDb: netDb.clamp(0.0, max(0.0, hostMaxBoostDb)),
    );
  }

  /// Combined amplitude ratio represented by [gain] (`1.0` = unity).
  static double combinedAmplitude(OutputGain gain) =>
      gain.linearVolume * amplitudeForDb(gain.boostDb);

  /// Combined amplitude of [gain] expressed as an integer percentage of full
  /// scale (`100` = unity, `> 100` = boosted).
  static int percentOf(OutputGain gain) =>
      (combinedAmplitude(gain) * _fullScaleVolume).round();
}
