// The engine's volume contract: the controller hands the engine a linear
// amplitude (0-100 of full scale), and the backend has to receive whatever
// makes that amplitude come out.
//
// mpv, which carries the desktop backend, reads its `volume` property as the
// cube of the amplitude. Those figures are measured from the command line
// (`mpv --ao=pcm`, a full-scale 1 kHz sine, `volumedetect` on the capture):
//
//   volume 100 ->   0.0 dB      volume 40 -> -24.1 dB
//   volume  90 ->  -2.7 dB      volume 30 -> -31.3 dB
//   volume  80 ->  -5.8 dB      volume 20 -> -42.0 dB
//   volume  60 -> -13.3 dB      volume 10 -> -60.0 dB (predicted)
//   volume  50 -> -18.1 dB
//
// i.e. exactly 60·log10(100/volume) — `(volume/100)³`.

import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:nixietube/core/player/just_audio_player_engine.dart';

/// A volume an assertion asks for, as the controller computes it: an
/// amplitude between 0 and 1.
const _halfAmplitude = 0.5;

/// The amplitude a 6 dB cut leaves.
const _sixDbDown = 0.5011872336272722;

/// The amplitude a 12 dB cut leaves.
const _twelveDbDown = 0.251188643150958;

/// The decibel drop mpv's curve leaves for a fraction: `20·log10(f³)`.
double _mpvGainDb(double fraction) =>
    _curveDecibels * math.log(fraction) / math.ln10;

/// Decibels a cubed amplitude is worth: `3 × 20`.
const _curveDecibels = 60;

/// Slack for comparing the decibel round trip.
const _dbTolerance = 0.01;

/// Full scale, the amplitude a volume of 100 asks for.
const _fullAmplitude = 1.0;

/// The divisor that turns decibels into an amplitude ratio.
const _decibelDivisor = 20;

/// The base of the decibel scale.
const _decibelBase = 10;

/// A gap in decibels that means the raw fraction was sent.
const _curveSlackDb = 1.0;

/// Slack for the exact inverse-curve comparison.
const _curveTolerance = 1e-12;

/// Slack for the amplitude a curve round trip has to land on.
const _amplitudeTolerance = 1e-9;

/// The measures taken off the command line, in decibels below full scale.
const _measuredStepsDb = [-2.7, -5.8, -13.3, -24.1, -31.3];

/// The amplitude mpv's own `volume-max` of 130 reaches: `1.3³`.
const _mpvCeilingAmplitude = 2.19;

void main() {
  test('a linear backend takes the fraction untouched', () {
    expect(engineVolumeFraction(_halfAmplitude, cubic: false), _halfAmplitude);
    expect(engineVolumeFraction(_fullAmplitude, cubic: false), _fullAmplitude);
  });

  test('a cubic backend gets the inverse curve', () {
    // The value mpv needs to leave half the amplitude: 0.5^(1/3).
    expect(
      engineVolumeFraction(_halfAmplitude, cubic: true),
      closeTo(math.pow(_halfAmplitude, 1 / 3), _curveTolerance),
    );
  });

  test('the curve delivers the amplitude that was asked for', () {
    for (final amplitude in <double>[
      // A quiet master lifted past unity, up to mpv's own headroom.
      _mpvCeilingAmplitude,
      1.5,
      1,
      0.9,
      0.8,
      _sixDbDown,
      0.4,
      _twelveDbDown,
      0.1,
    ]) {
      final sent = engineVolumeFraction(amplitude, cubic: true);
      // What mpv turns that into.
      final heard = sent * sent * sent;
      expect(
        heard,
        closeTo(amplitude, _amplitudeTolerance),
        reason: 'amplitude $amplitude came out as $heard',
      );
    }
  });

  test('the measured mpv steps line up with the inverse curve', () {
    // Feeding mpv the number the engine sends for these amplitudes has to
    // reproduce the dB it was asked to leave. Sending the raw fraction is
    // what used to turn a 6 dB cut into 18 dB.
    for (final targetDb in _measuredStepsDb) {
      final amplitude = math
          .pow(_decibelBase, targetDb / _decibelDivisor)
          .toDouble();
      final sent = engineVolumeFraction(amplitude, cubic: true);
      expect(_mpvGainDb(sent), closeTo(targetDb, _dbTolerance));
      // And the naive mapping would have been far off, by the whole curve.
      expect(_mpvGainDb(amplitude), lessThan(targetDb - _curveSlackDb));
    }
  });
}
