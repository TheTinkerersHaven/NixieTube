// The desktop accent.
//
// The app asks GTK first (the `dynamic_color` plugin); GTK stops answering
// once the app runs through XWayland, which is where every Linux session now
// goes because the Wayland surface path freezes on a resize. So the accent
// is read from the stylesheet the session is painted with, the portal after
// it: these cover both, and the theme actually wearing the result.

import 'dart:io' show Directory, File;

import 'package:dbus/dbus.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/main.dart';
import 'package:nixietube/sys/discord.dart';
import 'package:nixietube/sys/lastfm.dart';
import 'package:nixietube/sys/mpris.dart';
import 'package:nixietube/sys/system_accent.dart';

import 'fakes.dart';

// The ARGB each fixture colour has to come back as.

/// `#e7b9da`, the accent the test stylesheets define.
const _stylesheetAccent = 0xFFE7B9DA;

/// `#22cc88`, reached through a colour alias and through an import.
const _referencedAccent = 0xFF22CC88;

/// `#3366FF`, defined only in a GTK 4 stylesheet.
const _gtk4Accent = 0xFF3366FF;

/// `#12ab34`, carried by the theme settings.ini names.
const _namedThemeAccent = 0xFF12AB34;

/// `#445566`, carried by the theme `GTK_THEME` names.
const _envThemeAccent = 0xFF445566;

/// `#778899`, carried by the theme found in the data directory.
const _dataThemeAccent = 0xFF778899;

/// `#3584e4`, Adwaita's selection blue: kept apart from the accent.
const _adwaitaSelection = 0xFF3584E4;

void main() {
  group('the portal reply', () {
    test('a variant around three fractions is the accent', () {
      final accent = accentFromPortalValue(
        DBusVariant(
          DBusStruct([
            const DBusDouble(1.0),
            const DBusDouble(0.0),
            const DBusDouble(0.5),
          ]),
        ),
      );

      expect(accent, const Color.from(alpha: 1, red: 1, green: 0, blue: 0.5));
    });

    test('integers are bytes, not fractions', () {
      final accent = accentFromPortalValue(
        DBusVariant(
          DBusStruct([
            const DBusUint32(0),
            const DBusUint32(255),
            const DBusUint32(0),
          ]),
        ),
      );

      expect(accent, const Color.from(alpha: 1, red: 0, green: 1, blue: 0));
    });

    test('an unset accent is no accent', () {
      // What a desktop with no accent configured answers: an empty struct.
      expect(accentFromPortalValue(DBusVariant(DBusStruct(const []))), isNull);
      expect(accentFromPortalValue(null), isNull);
      expect(accentFromPortalValue(const DBusBoolean(false)), isNull);
    });
  });

  group('the GTK stylesheet', () {
    /// Writes [files] under a throwaway config home and returns its env.
    Map<String, String> stylesheet(Map<String, String> files) {
      final dir = Directory.systemTemp.createTempSync('nt-accent');
      addTearDown(() => dir.deleteSync(recursive: true));
      for (final entry in files.entries) {
        final file = File('${dir.path}/${entry.key}');
        file.parent.createSync(recursive: true);
        file.writeAsStringSync(entry.value);
      }

      return {'XDG_CONFIG_HOME': dir.path};
    }

    test('the accent is the stylesheet one', () {
      final env = stylesheet({
        'gtk-3.0/gtk.css':
            '@define-color accent_bg_color #e7b9da;\n'
            '@define-color window_bg_color #120d10;\n',
      });

      expect(accentFromGtkStyles(env)?.toARGB32(), _stylesheetAccent);
    });

    test('the dark definition wins over a light-scheme block', () {
      final env = stylesheet({
        'gtk-3.0/gtk.css':
            '@media (prefers-color-scheme: light) {\n'
            '  @define-color accent_bg_color #7e5074;\n'
            '}\n'
            '@define-color accent_bg_color #e7b9da;\n',
      });

      expect(accentFromGtkStyles(env)?.toARGB32(), _stylesheetAccent);
    });

    test('a colour defined as another colour is followed', () {
      final env = stylesheet({
        'gtk-3.0/gtk.css':
            '@define-color accent_brand #22cc88;\n'
            '@define-color accent_bg_color @accent_brand;\n',
      });

      expect(accentFromGtkStyles(env)?.toARGB32(), _referencedAccent);
    });

    test('an imported sheet is read too', () {
      final env = stylesheet({
        'gtk-3.0/gtk.css': '@import url("dank-colors.css");\n',
        'gtk-3.0/dank-colors.css':
            '@define-color accent_bg_color rgb(34, 204, 136);\n',
      });

      expect(accentFromGtkStyles(env)?.toARGB32(), _referencedAccent);
    });

    test('GTK 4 only is still an accent', () {
      final env = stylesheet({
        'gtk-4.0/gtk.css': '@define-color accent_color #3366FF;\n',
      });

      expect(accentFromGtkStyles(env)?.toARGB32(), _gtk4Accent);
    });

    test('no stylesheet at all is no accent', () {
      final env = stylesheet({'other/thing.txt': ''});

      expect(accentFromGtkStyles(env), isNull);
    });

    /// Writes [files] under a fresh directory and returns it.
    Directory tree(Map<String, String> files, String prefix) {
      final dir = Directory.systemTemp.createTempSync(prefix);
      addTearDown(() => dir.deleteSync(recursive: true));
      for (final entry in files.entries) {
        final file = File('${dir.path}/${entry.key}');
        file.parent.createSync(recursive: true);
        file.writeAsStringSync(entry.value);
      }

      return dir;
    }

    test('the theme the session names is read too', () {
      // A distro theme carrying the accent in its own stylesheet, named by
      // settings.ini, with no user gtk.css at all.
      final home = tree(
        {
          '.themes/Matugen-Theme/gtk-3.0/gtk.css':
              '@define-color accent_bg_color #12ab34;',
        },
        'nt-accent-home',
      );
      final config = tree(
        {
          'gtk-3.0/settings.ini': '[Settings]\ngtk-theme-name=Matugen-Theme',
        },
        'nt-accent-cfg',
      );

      expect(
        accentFromGtkStyles({'HOME': home.path, 'XDG_CONFIG_HOME': config.path})
            ?.toARGB32(),
        _namedThemeAccent,
      );
    });

    test('GTK_THEME names the theme from the environment', () {
      final home = tree(
        {
          '.themes/Env-Theme/gtk-3.0/gtk.css':
              '@define-color accent_bg_color #445566;',
        },
        'nt-accent-env',
      );
      final config = tree({}, 'nt-accent-envcfg');

      expect(
        accentFromGtkStyles({
          'HOME': home.path,
          'XDG_CONFIG_HOME': config.path,
          'GTK_THEME': 'Env-Theme:dark',
        })?.toARGB32(),
        _envThemeAccent,
      );
    });

    test('the theme data directory is searched too', () {
      final home = tree({}, 'nt-accent-nohome');
      final data = tree(
        {
          'themes/Data-Theme/gtk-3.0/gtk.css':
              '@define-color accent_bg_color #778899;',
        },
        'nt-accent-data',
      );
      final config = tree(
        {
          'gtk-3.0/settings.ini': '[Settings]\ngtk-theme-name=Data-Theme',
        },
        'nt-accent-datacfg',
      );

      expect(
        accentFromGtkStyles({
          'HOME': home.path,
          'XDG_DATA_HOME': data.path,
          'XDG_CONFIG_HOME': config.path,
        })?.toARGB32(),
        _dataThemeAccent,
      );
    });

    test('a theme selection colour is kept apart from the accent', () {
      // Stock Adwaita names no accent, only its selection blue: the read has
      // to say which is which, or the portal could never win.
      final env = stylesheet({
        'gtk-3.0/gtk.css': '@define-color theme_selected_bg_color #3584e4;',
      });

      final accents = gtkAccents(env);
      expect(accents.accent, isNull);
      expect(accents.selection?.toARGB32(), _adwaitaSelection);
    });
  });

  testWidgets('the theme wears the portal accent when GTK has none', (
    tester,
  ) async {
    final state = await bootAppState(tube: FakeTube());
    // The system source is what follows the desktop; the default is the
    // hand-tuned red.
    state.config.themeSource = 'system';
    state.refreshConfig();
    final mpris = MprisService(
      controller: state.player,
      artworkStore: state.art,
    );
    addTearDown(mpris.dispose);
    final DiscordPresenceBase discord = DiscordPresence();
    addTearDown(discord.dispose);
    final lastfm = LastFmService(config: state.config);
    addTearDown(lastfm.dispose);

    const accent = Color(0xFF00FF7F);
    await tester.pumpWidget(
      playerScope(
        state,
        NixieTubeApp(
          mpris: mpris,
          discord: discord,
          lastfm: lastfm,
          // No session bus in a test: the reader is handed the colour.
          systemAccent: () async => accent,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final expected = ColorScheme.fromSeed(
      seedColor: accent,
      brightness: Brightness.dark,
    );
    final applied = Theme.of(tester.element(find.byType(Scaffold).first))
        .colorScheme;
    expect(applied.primary, expected.primary);
  });
}
