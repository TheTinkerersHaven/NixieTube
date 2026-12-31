// Pure unit tests for the revised loudness normalization architecture:
// 3-way LUFS presets, asymmetric cut/boost caps, slider/attenuation headroom,
// and two-stage linear + boost dB decomposition.

import 'package:flutter_test/flutter_test.dart';
import 'package:nixietube/core/player/loudness.dart';

const _tolerance = 1e-6;
const _androidMaxBoost = 6.0;
const _desktopMaxBoost = 6.8;
const _unityMaxBoost = 0.0;
const _modernPopLoudnessDb = 5.0; // -9 LUFS
const _loudEdmLoudnessDb = 7.0; // -7 LUFS
const _quietMasterLoudnessDb = -4.0; // -18 LUFS
const _veryLoudLoudnessDb = 25.0;
const _veryQuietLoudnessDb = -25.0;
const _desktopSliderVolume = 80;
const _fullVolume = 100;
const _sixDbAttenuation = 6.0;
const _expectedLoudTargetLufs = -11.0;
const _expectedCappedQuietLufs = -12.0;

void main() {
  group('NormalizationLevel', () {
    test('parses stored keys and defaults unknown keys to loud', () {
      expect(NormalizationLevel.fromKey('loud'), NormalizationLevel.loud);
      expect(NormalizationLevel.fromKey('normal'), NormalizationLevel.normal);
      expect(NormalizationLevel.fromKey('quiet'), NormalizationLevel.quiet);
      expect(NormalizationLevel.fromKey(''), NormalizationLevel.loud);
      expect(NormalizationLevel.fromKey('unknown'), NormalizationLevel.loud);
    });

    test('exposes distinct LUFS targets in descending loudness order', () {
      expect(
        NormalizationLevel.loud.targetLufs,
        greaterThan(NormalizationLevel.normal.targetLufs),
      );
      expect(
        NormalizationLevel.normal.targetLufs,
        greaterThan(NormalizationLevel.quiet.targetLufs),
      );
    });
  });

  group('LoudnessNormalizer.correctionDb', () {
    test('returns null when disabled or loudness is unknown', () {
      expect(
        LoudnessNormalizer.correctionDb(
          enabled: false,
          loudnessDb: _modernPopLoudnessDb,
          level: NormalizationLevel.loud,
          userVolume: _fullVolume,
          attenuationDb: 0,
          hostMaxBoostDb: _androidMaxBoost,
        ),
        isNull,
      );
      expect(
        LoudnessNormalizer.correctionDb(
          enabled: true,
          loudnessDb: null,
          level: NormalizationLevel.loud,
          userVolume: _fullVolume,
          attenuationDb: 0,
          hostMaxBoostDb: _androidMaxBoost,
        ),
        isNull,
      );
    });

    test('Loud (-11 LUFS) trims modern pop gently instead of crushing it', () {
      // -9 LUFS track -> -2.0 dB under Loud vs -5.0 dB under Normal.
      final loudCorr = LoudnessNormalizer.correctionDb(
        enabled: true,
        loudnessDb: _modernPopLoudnessDb,
        level: NormalizationLevel.loud,
        userVolume: _fullVolume,
        attenuationDb: 0,
        hostMaxBoostDb: _androidMaxBoost,
      );
      final normalCorr = LoudnessNormalizer.correctionDb(
        enabled: true,
        loudnessDb: _modernPopLoudnessDb,
        level: NormalizationLevel.normal,
        userVolume: _fullVolume,
        attenuationDb: 0,
        hostMaxBoostDb: _androidMaxBoost,
      );
      final quietCorr = LoudnessNormalizer.correctionDb(
        enabled: true,
        loudnessDb: _modernPopLoudnessDb,
        level: NormalizationLevel.quiet,
        userVolume: _fullVolume,
        attenuationDb: 0,
        hostMaxBoostDb: _androidMaxBoost,
      );

      expect(loudCorr, closeTo(-2.0, _tolerance));
      expect(normalCorr, closeTo(-5.0, _tolerance));
      expect(quietCorr, closeTo(-9.0, _tolerance));
    });

    test('enforces asymmetric caps (-12 dB cut, +6 dB boost)', () {
      final maxCut = LoudnessNormalizer.correctionDb(
        enabled: true,
        loudnessDb: _veryLoudLoudnessDb,
        level: NormalizationLevel.normal,
        userVolume: _fullVolume,
        attenuationDb: 0,
        hostMaxBoostDb: _desktopMaxBoost,
      );
      final maxBoost = LoudnessNormalizer.correctionDb(
        enabled: true,
        loudnessDb: _veryQuietLoudnessDb,
        level: NormalizationLevel.loud,
        userVolume: _fullVolume,
        attenuationDb: 0,
        hostMaxBoostDb: _desktopMaxBoost,
      );

      expect(maxCut, closeTo(-maxNormalizationCutDb, _tolerance));
      expect(maxBoost, closeTo(maxNormalizationBoostDb, _tolerance));
    });

    test('uses slider and attenuation headroom before hitting host cap', () {
      // On a unity-only host (0 dB boost above full scale), 6 dB of output
      // attenuation creates 6 dB of upward room for quiet tracks.
      final withAttenuation = LoudnessNormalizer.correctionDb(
        enabled: true,
        loudnessDb: _quietMasterLoudnessDb,
        level: NormalizationLevel.loud,
        userVolume: _fullVolume,
        attenuationDb: _sixDbAttenuation,
        hostMaxBoostDb: _unityMaxBoost,
      );
      expect(withAttenuation, closeTo(maxNormalizationBoostDb, _tolerance));

      // At 100 % with 0 dB attenuation on a unity host, no positive boost fits.
      final noHeadroom = LoudnessNormalizer.correctionDb(
        enabled: true,
        loudnessDb: _quietMasterLoudnessDb,
        level: NormalizationLevel.loud,
        userVolume: _fullVolume,
        attenuationDb: 0,
        hostMaxBoostDb: _unityMaxBoost,
      );
      expect(noHeadroom, closeTo(0.0, _tolerance));
    });
  });

  group('LoudnessNormalizer.composeOutputGain', () {
    test(
      'routes negative net gain strictly to linear attenuation (boost=0)',
      () {
        // Android (100% volume), loud EDM (-7 LUFS) under Loud (-11 LUFS) -> -4 dB.
        final gain = LoudnessNormalizer.composeOutputGain(
          userVolume: _fullVolume,
          attenuationDb: 0,
          correctionDb: -4.0,
          hostMaxBoostDb: _androidMaxBoost,
        );

        expect(
          gain.linearVolume,
          closeTo(LoudnessNormalizer.amplitudeForDb(-4.0), _tolerance),
        );
        expect(gain.boostDb, 0.0);
      },
    );

    test(
      'routes positive net gain to boostDb with linearVolume pinned at 1.0',
      () {
        // Android (100% volume), quiet master (-18 LUFS) under Loud (-11 LUFS)
        // -> capped +6 dB boost via AndroidLoudnessEnhancer.
        final correction = LoudnessNormalizer.correctionDb(
          enabled: true,
          loudnessDb: _quietMasterLoudnessDb,
          level: NormalizationLevel.loud,
          userVolume: _fullVolume,
          attenuationDb: 0,
          hostMaxBoostDb: _androidMaxBoost,
        );
        final gain = LoudnessNormalizer.composeOutputGain(
          userVolume: _fullVolume,
          attenuationDb: 0,
          correctionDb: correction,
          hostMaxBoostDb: _androidMaxBoost,
        );

        expect(gain.linearVolume, 1.0);
        expect(gain.boostDb, closeTo(_androidMaxBoost, _tolerance));
      },
    );

    test('consumes desktop slider headroom before engaging positive boost', () {
      // Desktop slider at 80% (-1.938 dB) + 3.0 dB boost -> +1.062 dB boost.
      final gain = LoudnessNormalizer.composeOutputGain(
        userVolume: _desktopSliderVolume,
        attenuationDb: 0,
        correctionDb: 3.0,
        hostMaxBoostDb: _desktopMaxBoost,
      );
      final expectedBoost =
          3.0 + LoudnessNormalizer.dbForAmplitude(_desktopSliderVolume / 100);

      expect(gain.linearVolume, 1.0);
      expect(gain.boostDb, closeTo(expectedBoost, _tolerance));
    });

    test('mutes cleanly at userVolume 0 regardless of boost', () {
      final gain = LoudnessNormalizer.composeOutputGain(
        userVolume: 0,
        attenuationDb: 0,
        correctionDb: 6.0,
        hostMaxBoostDb: _androidMaxBoost,
      );

      expect(gain.linearVolume, 0.0);
      expect(gain.boostDb, 0.0);
    });

    test('preserves consistent loudness between loud EDM and quiet master', () {
      final edmCorrection = LoudnessNormalizer.correctionDb(
        enabled: true,
        loudnessDb: _loudEdmLoudnessDb,
        level: NormalizationLevel.loud,
        userVolume: _fullVolume,
        attenuationDb: 0,
        hostMaxBoostDb: _androidMaxBoost,
      );
      final quietCorrection = LoudnessNormalizer.correctionDb(
        enabled: true,
        loudnessDb: _quietMasterLoudnessDb,
        level: NormalizationLevel.loud,
        userVolume: _fullVolume,
        attenuationDb: 0,
        hostMaxBoostDb: _androidMaxBoost,
      );

      expect(edmCorrection, isNotNull);
      expect(quietCorrection, isNotNull);
      // -7 LUFS + (-4 dB) = -11 LUFS; -18 LUFS + (+6 dB) = -12 LUFS (within 1 dB).
      final edmResultLufs =
          LoudnessNormalizer.trackLufs(_loudEdmLoudnessDb) +
          (edmCorrection ?? 0);
      final quietResultLufs =
          LoudnessNormalizer.trackLufs(_quietMasterLoudnessDb) +
          (quietCorrection ?? 0);

      expect(edmResultLufs, closeTo(_expectedLoudTargetLufs, _tolerance));
      expect(quietResultLufs, closeTo(_expectedCappedQuietLufs, _tolerance));
    });
  });
}
