// Theme resolution tests: the default settings keep the
// hand-tuned built-in scheme exactly (resolveColorScheme
// returns null), while system/seed/override combinations
// build the expected scheme; config keys round-trip on disk.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:nixietube/sys/sys_config.dart';
import 'package:nixietube/ui/theme.dart';

// The colours the tests hand in. None of them is the seed the app ships
// with, which is what makes each resolved scheme differ from the built-in
// one.
const _blue = 0xff2196f3;
const _green = 0xff4caf50;
const _pink = 0xffe91e63;
const _black = 0xff000000;

/// The seed colour `SysConfig` defaults to.
const _defaultSeed = 0xffff0000;

/// A translucent code: the parser keeps the alpha an eight-digit entry
/// carries.
const _translucentBlue = 0x802196f3;

/// The built-in scheme's page and body ink, as `_defaultScheme` paints them.
const _builtInSurface = Color(0xff131314);
const _builtInOnSurface = Color(0xfff5f0ee);

/// What readable body text has to clear (WCAG AA), the luminance above
/// which a colour stops reading as a dark page, and the ends of the
/// contrast scale with the tolerance the formula is compared at.
const _bodyTextContrast = 4.5;
const _darkPageLuminance = 0.05;
const _contrastFloor = 1.0;
const _contrastCeiling = 21.0;
const _contrastTolerance = 0.01;

void main() {
  group('resolveColorScheme', () {
    test('defaults resolve to null (built-in scheme kept)', () {
      expect(
        resolveColorScheme(
          source: ThemeSource.custom,
          seedColor: defaultSeedColor,
        ),
        isNull,
      );
      expect(
        resolveColorScheme(
          source: ThemeSource.system,
          seedColor: defaultSeedColor,
        ),
        isNull,
      );
    });

    test('custom non-default seed builds a dark seed scheme', () {
      final scheme =
          resolveColorScheme(
            source: ThemeSource.custom,
            seedColor: _blue,
          ) ??
          fail('expected a seed scheme');
      expect(scheme.brightness, Brightness.dark);
      expect(scheme.primary, isNot(const Color(0xffffb3b3)));
    });

    test('system source without platform colors keeps built-in', () {
      expect(
        resolveColorScheme(
          source: ThemeSource.system,
          seedColor: _blue,
        ),
        isNull,
      );
    });

    test('remembered system primary seeds a dark scheme', () {
      final scheme =
          resolveColorScheme(
            source: ThemeSource.system,
            seedColor: defaultSeedColor,
            rememberedSystemPrimary: _blue,
          ) ??
          fail('expected a scheme from the remembered primary');
      expect(scheme.brightness, Brightness.dark);
    });

    test('live platform colors win over the remembered primary', () {
      const systemScheme = ColorScheme.dark(primary: Color(0xff9e9e9e));
      final scheme = resolveColorScheme(
        source: ThemeSource.system,
        seedColor: defaultSeedColor,
        systemDark: systemScheme,
        rememberedSystemPrimary: _blue,
      );
      expect(scheme, same(systemScheme));
    });

    test('remembered primary is ignored for the custom source', () {
      expect(
        resolveColorScheme(
          source: ThemeSource.custom,
          seedColor: defaultSeedColor,
          rememberedSystemPrimary: _blue,
        ),
        isNull,
      );
    });

    test('system source with platform colors uses them as-is', () {
      const systemScheme = ColorScheme(
        brightness: Brightness.dark,
        primary: Color(0xff9e9e9e),
        onPrimary: Color(0xff000000),
        primaryContainer: Color(0xff111111),
        onPrimaryContainer: Color(0xffffffff),
        secondary: Color(0xff8e8e8e),
        onSecondary: Color(0xff000000),
        tertiary: Color(0xff7e7e7e),
        onTertiary: Color(0xff000000),
        error: Color(0xffff0000),
        onError: Color(0xff000000),
        surface: Color(0xff101010),
        onSurface: Color(0xffffffff),
        surfaceContainerHighest: Color(0xff202020),
        surfaceContainerHigh: Color(0xff1a1a1a),
        surfaceContainer: Color(0xff141414),
        onSurfaceVariant: Color(0xffeeeeee),
        outline: Color(0xff555555),
        outlineVariant: Color(0xff333333),
      );
      expect(
        resolveColorScheme(
          source: ThemeSource.system,
          seedColor: defaultSeedColor,
          systemDark: systemScheme,
        ),
        same(systemScheme),
      );
    });

    test('overrides apply on top of the built-in base', () {
      final scheme =
          resolveColorScheme(
            source: ThemeSource.custom,
            seedColor: defaultSeedColor,
            primaryOverride: _blue,
          ) ??
          fail('expected a scheme with the primary override');
      expect(scheme.primary, const Color(0xff2196f3));
      // Untouched roles keep the hand-tuned values.
      expect(scheme.surface, const Color(0xff131314));
      expect(scheme.secondary, const Color(0xffe7bdb7));
    });

    test('overrides apply on top of system and seed schemes', () {
      const seededSystem = ColorScheme.dark(primary: Color(0xff9e9e9e));
      final onDynamic =
          resolveColorScheme(
            source: ThemeSource.system,
            seedColor: defaultSeedColor,
            systemDark: seededSystem,
            surfaceOverride: _black,
          ) ??
          fail('expected a scheme with the surface override');
      expect(onDynamic.surface, const Color(0xff000000));
      expect(onDynamic.primary, seededSystem.primary);

      final onSeed =
          resolveColorScheme(
            source: ThemeSource.custom,
            seedColor: _green,
            tertiaryOverride: _pink,
          ) ??
          fail('expected a scheme with the tertiary override');
      expect(onSeed.tertiary, const Color(0xffe91e63));
    });

    test('unknown source keys fall back to custom', () {
      expect(ThemeSource.fromKey('system'), ThemeSource.system);
      expect(ThemeSource.fromKey('custom'), ThemeSource.custom);
      expect(ThemeSource.fromKey('neon'), ThemeSource.custom);
      expect(ThemeSource.fromKey(''), ThemeSource.custom);
    });
  });

  group('buildTheme', () {
    test('default keeps the built-in look exactly', () {
      final theme = buildTheme();
      expect(theme.colorScheme.primary, const Color(0xffffb3b3));
      expect(theme.colorScheme.surface, const Color(0xff131314));
      expect(theme.scaffoldBackgroundColor, const Color(0xff0b0b0c));
    });

    test('custom scheme drives the scheme and the backdrop', () {
      const scheme = ColorScheme.dark(primary: Color(0xff2196f3));
      final theme = buildTheme(scheme: scheme);
      expect(theme.colorScheme.primary, const Color(0xff2196f3));
      expect(theme.scaffoldBackgroundColor, scheme.surface);
    });
  });

  group('theme config', () {
    test('defaults keep the built-in look', () {
      final dir = Directory.systemTemp.createTempSync('nt-theme-config');
      addTearDown(() => dir.deleteSync(recursive: true));
      final config = SysConfig(configPath: '${dir.path}/config.properties');
      expect(config.themeSource, 'custom');
      expect(config.themeSeedColor, _defaultSeed);
      expect(config.themePrimaryOverride, isNull);
      expect(config.themeSecondaryOverride, isNull);
      expect(config.themeTertiaryOverride, isNull);
      expect(config.themeSurfaceOverride, isNull);
    });

    test('source, seed and overrides persist and reload', () {
      final dir = Directory.systemTemp.createTempSync('nt-theme-config');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}/config.properties';
      final config = SysConfig(configPath: path);
      config.themeSource = 'system';
      config.themeSeedColor = _blue;
      config.themePrimaryOverride = _pink;
      config.themeSurfaceOverride = _black;
      final reloaded = SysConfig(configPath: path);
      expect(reloaded.themeSource, 'system');
      expect(reloaded.themeSeedColor, _blue);
      expect(reloaded.themePrimaryOverride, _pink);
      expect(reloaded.themeSecondaryOverride, isNull);
      expect(reloaded.themeSurfaceOverride, _black);
    });

    test('clearing an override removes the key', () {
      final dir = Directory.systemTemp.createTempSync('nt-theme-config');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}/config.properties';
      final config = SysConfig(configPath: path);
      config.themePrimaryOverride = _pink;
      expect(config.themePrimaryOverride, _pink);
      config.themePrimaryOverride = null;
      expect(config.themePrimaryOverride, isNull);
      expect(SysConfig(configPath: path).themePrimaryOverride, isNull);
    });

    test('corrupt values fall back safely', () {
      final dir = Directory.systemTemp.createTempSync('nt-theme-config');
      addTearDown(() => dir.deleteSync(recursive: true));
      final path = '${dir.path}/config.properties';
      final config = SysConfig(configPath: path);
      config.set('theme.seedColor', 'not-a-color');
      config.set('theme.primary', 'xyz');
      expect(config.themeSeedColor, _defaultSeed);
      expect(config.themePrimaryOverride, isNull);
    });
  });

  group('surface presets', () {
    test('are dark neutrals, never one of the accents', () {
      expect(themeSurfacePresets, isNotEmpty);
      for (final preset in themeSurfacePresets) {
        // Dark enough to read as a page, and never a colour the accent
        // strip offers as a control.
        expect(
          Color(preset.argb).computeLuminance(),
          lessThan(_darkPageLuminance),
          reason: preset.name,
        );
        expect(themeColorPresets, isNot(contains(preset.argb)));
      }
    });

    test('carry body text past AA on every one', () {
      for (final preset in themeSurfacePresets) {
        expect(
          contrastRatio(Color(preset.argb), _builtInOnSurface),
          greaterThan(_bodyTextContrast),
          reason: preset.name,
        );
      }
    });
  });

  group('contrastRatio', () {
    test(
      'runs from 1 for a colour against itself to 21 for black on white',
      () {
        expect(
          contrastRatio(_builtInSurface, _builtInSurface),
          closeTo(_contrastFloor, _contrastTolerance),
        );
        expect(
          contrastRatio(const Color(0xff000000), const Color(0xffffffff)),
          closeTo(_contrastCeiling, _contrastTolerance),
        );
      },
    );

    test('the built-in page reads its body text well past AA', () {
      expect(
        contrastRatio(_builtInSurface, _builtInOnSurface),
        greaterThan(_bodyTextContrast),
      );
    });
  });

  group('hex codes', () {
    test('parse with or without the hash, at six or eight digits', () {
      expect(parseHexColor('#2196F3'), _blue);
      expect(parseHexColor('2196f3'), _blue);
      expect(parseHexColor('#802196F3'), _translucentBlue);
    });

    test('anything else is not a colour', () {
      expect(parseHexColor('#12345'), isNull);
      expect(parseHexColor('#1234567'), isNull);
      expect(parseHexColor('#zzzzzz'), isNull);
      expect(parseHexColor(''), isNull);
    });

    test('format prints six uppercase digits and drops the alpha', () {
      expect(formatHexColor(_blue), '#2196F3');
      expect(formatHexColor(0x00000001), '#000001');
    });
  });
}
