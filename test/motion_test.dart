// M3E motion token tests: m3e_core's motion system pins the
// M3 Expressive spring spec — spatial springs may overshoot,
// effect springs are critically damped. Token values are
// verified through the damping-coefficient identity
// damping = ratio * 2 * sqrt(mass * stiffness), because the
// package stores the ratio while the simulation needs the
// coefficient.

import 'dart:math' as math;

import 'package:flutter/physics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:m3e_core/m3e_core.dart';

// The M3 Expressive spring spec, token by token: the stiffness per unit
// mass and the damping ratio m3e_core stores, so a change in the package
// fails one assertion that names the token.
const _expressiveSpatialFastStiffness = 800.0;
const _expressiveSpatialFastDamping = 0.6;
const _expressiveSpatialDefaultStiffness = 380.0;
const _expressiveSpatialDamping = 0.8;
const _expressiveSpatialSlowStiffness = 200.0;
const _effectsFastStiffness = 3800.0;
const _effectsDefaultStiffness = 1600.0;
const _effectsSlowStiffness = 800.0;
const _standardSpatialFastStiffness = 1400.0;
const _standardSpatialDefaultStiffness = 700.0;
const _standardSpatialSlowStiffness = 300.0;
const _standardSpatialDamping = 0.9;
const _overflowStiffness = 1600.0;
const _overflowDamping = 0.85;
const _popupDamping = 0.6;

/// The identity a spring's damping coefficient has to satisfy, and how near
/// the target a settled spring has to come.
const _identityTolerance = 1e-9;
const _settleTolerance = 0.001;

/// Seconds of simulation a trace walks, at 60 fps.
const _simulationSeconds = 5.0;

void main() {
  group('expressive scheme springs', () {
    test('spatial tokens', () {
      _expectSpring(
        M3EMotion.expressiveSpatialFast,
        stiffness: _expressiveSpatialFastStiffness,
        dampingRatio: _expressiveSpatialFastDamping,
      );
      _expectSpring(
        M3EMotion.expressiveSpatialDefault,
        stiffness: _expressiveSpatialDefaultStiffness,
        dampingRatio: _expressiveSpatialDamping,
      );
      _expectSpring(
        M3EMotion.expressiveSpatialSlow,
        stiffness: _expressiveSpatialSlowStiffness,
        dampingRatio: _expressiveSpatialDamping,
      );
    });

    test('effects tokens are critically damped', () {
      _expectSpring(
        M3EMotion.expressiveEffectsFast,
        stiffness: _effectsFastStiffness,
        dampingRatio: 1.0,
      );
      _expectSpring(
        M3EMotion.expressiveEffectsDefault,
        stiffness: _effectsDefaultStiffness,
        dampingRatio: 1.0,
      );
      _expectSpring(
        M3EMotion.expressiveEffectsSlow,
        stiffness: _effectsSlowStiffness,
        dampingRatio: 1.0,
      );
    });
  });

  group('standard scheme springs', () {
    test('spatial tokens', () {
      _expectSpring(
        M3EMotion.standardSpatialFast,
        stiffness: _standardSpatialFastStiffness,
        dampingRatio: _standardSpatialDamping,
      );
      _expectSpring(
        M3EMotion.standardSpatialDefault,
        stiffness: _standardSpatialDefaultStiffness,
        dampingRatio: _standardSpatialDamping,
      );
      _expectSpring(
        M3EMotion.standardSpatialSlow,
        stiffness: _standardSpatialSlowStiffness,
        dampingRatio: _standardSpatialDamping,
      );
    });

    test('effects tokens match the expressive stiffnesses', () {
      _expectSpring(
        M3EMotion.standardEffectsFast,
        stiffness: _effectsFastStiffness,
        dampingRatio: 1.0,
      );
      _expectSpring(
        M3EMotion.standardEffectsDefault,
        stiffness: _effectsDefaultStiffness,
        dampingRatio: 1.0,
      );
      _expectSpring(
        M3EMotion.standardEffectsSlow,
        stiffness: _effectsSlowStiffness,
        dampingRatio: 1.0,
      );
    });

    test('overflow and popup tokens', () {
      _expectSpring(
        M3EMotion.standardOverflow,
        stiffness: _overflowStiffness,
        dampingRatio: _overflowDamping,
      );
      _expectSpring(
        M3EMotion.standardPopup,
        stiffness: 1000,
        dampingRatio: _popupDamping,
      );
    });
  });

  group('toMotion', () {
    test('maps every token onto a unit-mass spring simulation', () {
      for (final m in const [
        M3EMotion.expressiveSpatialFast,
        M3EMotion.expressiveSpatialDefault,
        M3EMotion.expressiveSpatialSlow,
        M3EMotion.expressiveEffectsFast,
        M3EMotion.expressiveEffectsDefault,
        M3EMotion.expressiveEffectsSlow,
        M3EMotion.standardSpatialFast,
        M3EMotion.standardSpatialDefault,
        M3EMotion.standardSpatialSlow,
        M3EMotion.standardEffectsFast,
        M3EMotion.standardEffectsDefault,
        M3EMotion.standardEffectsSlow,
        M3EMotion.standardOverflow,
        M3EMotion.standardPopup,
      ]) {
        final description = m.toMotion().description;
        expect(description.mass, 1.0);
        expect(description.stiffness, m.stiffness);
        expect(
          description.damping,
          closeTo(
            m.damping * 2.0 * math.sqrt(m.stiffness),
            _identityTolerance,
          ),
        );
      }
    });
  });

  group('equality', () {
    test('tokens are value-equal', () {
      expect(
        M3EMotion.expressiveSpatialDefault,
        M3EMotion.expressiveSpatialDefault,
      );
      expect(
        M3EMotion.expressiveSpatialDefault == M3EMotion.expressiveSpatialFast,
        isFalse,
      );
      expect(
        // Built from its two parameters rather than named: the assertion is
        // that those values are what the default is made of.
        // ignore: use_named_constants
        const M3EMotion.custom(stiffness: 380, damping: 0.8),
        M3EMotion.expressiveSpatialDefault,
      );
    });
  });

  group('spring behavior', () {
    // Steps a 0 -> 1 simulation at 60fps for 5 fake seconds.
    List<double> trace(M3EMotion motion) {
      final sim = SpringSimulation(
        motion.toMotion().description,
        0.0,
        1.0,
        0.0,
      );
      final out = <double>[];
      for (var t = 0.0; t <= _simulationSeconds; t += 1 / 60) {
        out.add(sim.x(t));
      }

      return out;
    }

    test('spatial springs overshoot and settle at the target', () {
      final values = trace(M3EMotion.expressiveSpatialDefault);
      // Underdamped bounce past the target is intended.
      expect(values.reduce((a, b) => a > b ? a : b), greaterThan(1.0));
      expect(values.last, closeTo(1.0, _settleTolerance));
    });

    test('effects springs never overshoot and settle at the target', () {
      final values = trace(M3EMotion.expressiveEffectsDefault);
      for (final v in values) {
        expect(v, lessThanOrEqualTo(1.0 + _identityTolerance));
      }
      expect(values.last, closeTo(1.0, _settleTolerance));
    });
  });
}

void _expectSpring(
  M3EMotion motion, {
  required double stiffness,
  required double dampingRatio,
}) {
  expect(motion.stiffness, stiffness);
  expect(motion.damping, dampingRatio);
  expect(motion.snapToEnd, isFalse);
}
