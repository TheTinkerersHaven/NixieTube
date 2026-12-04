// The desktop's accent colour.
//
// Read from the GTK stylesheet the session is painted with: matugen and the
// Dank shell (and every other theme engine of that kind) publish the accent
// as `@define-color accent_bg_color …` in `~/.config/gtk-3.0/gtk.css`, which
// is where a GTK app looks for it. The XDG portal is the second source —
// GNOME 47 and later serve `org.freedesktop.appearance accent-color` there —
// and it is the only one that answers while the app runs through XWayland,
// because GTK stops reporting a colour then.

import 'dart:io' show File, Platform;

import 'package:dbus/dbus.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:material_ui/material_ui.dart' show Color;

import 'package:nixietube/sys/log.dart';

const _log = TaggedLog('accent');

/// How long the portal gets before the app keeps the theme it has.
const _portalTimeout = Duration(seconds: 3);

/// How deep `@import` and `@colour-name` chains are followed.
const _maxDepth = 8;

/// Radix of the hex digits in a `#rrggbb` value, and where each pair starts:
/// red at 0, green at 2, blue at 4, the alpha pair of `#rrggbbaa` at 6.
const _hexRadix = 16;
const _redHexOffset = 0;
const _greenHexOffset = 2;
const _blueHexOffset = 4;
const _alphaHexOffset = 6;

/// Lengths of the two hex forms a stylesheet may use.
const _hexRgbDigits = 6;
const _hexRgbaDigits = 8;

/// A fully opaque alpha, and the top of the 0..255 channel scale that
/// `rgb()` fractions and the portal's uint32 channels are rescaled from.
const _opaqueAlpha = 255;
const _byteChannelMax = 255;

/// The accent of the desktop session, or null when it publishes none.
Future<Color?> readSystemAccent({Map<String, String>? environment}) async {
  final env = environment ?? Platform.environment;
  // Never from a test: the suites pump the whole app shell and read files
  // and a bus connection would outlive the widget tree.
  if (environment == null && env['FLUTTER_TEST'] == 'true') return null;
  final css = gtkAccents(env);
  if (css.accent != null) {
    _log.d('accent from the GTK stylesheet: ${css.accent}');

    return css.accent;
  }
  // The portal comes before a theme's generic selection colour: GNOME lets
  // the accent be chosen independently of the theme, and a stock Adwaita
  // sheet still names the old blue.
  final portal = await readPortalAccent(environment: env);
  if (portal != null) return portal;
  if (css.selection != null) {
    _log.d('accent from the theme selection: ${css.selection}');

    return css.selection;
  }

  return null;
}

/// The accent defined by the user's GTK stylesheet, if any.
///
/// GTK 3's file wins: this is a GTK 3 app, so `gtk-3.0/gtk.css` is the sheet
/// it is being painted with. GTK 4's is consulted next, for a theme engine
/// that only writes the newer one.
@visibleForTesting
Color? accentFromGtkStyles(Map<String, String> environment) {
  final accents = gtkAccents(environment);

  return accents.accent ?? accents.selection;
}

/// The two colours a GTK stylesheet can name.
typedef GtkAccents = ({Color? accent, Color? selection});

/// The accent and the selection colour the session's stylesheets define.
///
/// The named accent (`accent_bg_color`) is the wallpaper engine's choice;
/// the selection colour is the generic one a theme ships, useful only when
/// nothing better is on offer.
@visibleForTesting
GtkAccents gtkAccents(Map<String, String> environment) {
  final config = environment['XDG_CONFIG_HOME'];
  final home = environment['HOME'];
  final configured = (config != null && config.trim().isNotEmpty)
      ? config.trim()
      : (home == null || home.trim().isEmpty)
      ? null
      : '${home.trim()}/.config';
  if (configured == null) {
    return (accent: null, selection: null);
  }
  final xdgDataHome = environment['XDG_DATA_HOME']?.trim();
  final dataHome = xdgDataHome != null && xdgDataHome.isNotEmpty
      ? xdgDataHome
      : (home == null || home.trim().isEmpty)
      ? null
      : '${home.trim()}/.local/share';
  Color? accent;
  Color? selection;
  void readInto(File sheet) {
    final defines = <String, String>{};
    _readSheet(sheet, defines, 0);
    accent ??= _firstColor(defines, const ['accent_bg_color', 'accent_color']);
    selection ??= _firstColor(defines, const ['theme_selected_bg_color']);
  }

  for (final dir in ['gtk-3.0', 'gtk-4.0']) {
    readInto(File('$configured/$dir/gtk.css'));
    // A distro theme can carry the accent in its own sheet, with no user
    // `gtk.css` at all: follow the theme the session names.
    final theme = _themeName(configured, dir, environment);
    if (theme == null) continue;
    for (final root in [
      if (home != null && home.trim().isNotEmpty) '${home.trim()}/.themes',
      if (dataHome != null) '$dataHome/themes',
    ]) {
      readInto(File('$root/$theme/$dir/gtk.css'));
    }
  }

  return (accent: accent, selection: selection);
}

Color? _firstColor(Map<String, String> defines, List<String> names) {
  for (final name in names) {
    final color = _resolveGtkColor(defines[name], defines, 0);
    if (color != null) return color;
  }

  return null;
}

/// The GTK theme the session names: [gtkThemeVar] wins, else the sheet
/// directory's `settings.ini`.
String? _themeName(String config, String dir, Map<String, String> environment) {
  final override = (environment['GTK_THEME'] ?? '').trim();
  if (override.isNotEmpty) {
    final name = override.split(':').first.trim();
    if (name.isNotEmpty) return name;
  }
  try {
    final ini = File('$config/$dir/settings.ini');
    if (!ini.existsSync()) return null;
    for (final line in ini.readAsLinesSync()) {
      final match = RegExp(r'^\s*gtk-theme-name\s*=\s*(.+)$').firstMatch(line);
      if (match == null) continue;
      final name = match.group(1)?.trim() ?? '';

      return name.isEmpty ? null : name;
    }
  } on Object catch (_) {}

  return null;
}

/// The environment variable naming a GTK theme to override the settings.
@visibleForTesting
const gtkThemeVar = 'GTK_THEME';

/// Collects every `@define-color` in [file], and in the sheets it imports.
void _readSheet(File file, Map<String, String> defines, int depth) {
  if (depth > _maxDepth) return;
  String css;
  try {
    if (!file.existsSync()) return;
    css = file.readAsStringSync();
  } on Object catch (_) {
    return;
  }
  // A light-scheme block describes the other theme: this app is dark, and
  // taking those values would give the light accent to a dark window.
  final dark = _withoutLightBlocks(css);
  for (final match in RegExp(
    r'@define-color\s+([A-Za-z0-9_-]+)\s+([^;]+);',
  ).allMatches(dark)) {
    final name = match.group(1);
    final value = match.group(2);
    if (name == null || value == null) continue;
    // Last definition wins, as it does in GTK's own parser.
    defines[name] = value.trim();
  }
  for (final match in RegExp(
    r'''@import\s+(?:url\()?['"]?([^'")\s]+)''',
  ).allMatches(dark)) {
    final target = match.group(1);
    if (target == null || target.isEmpty) continue;
    if (target.startsWith('http') || target.startsWith('data:')) continue;
    final path = target.startsWith('/')
        ? target
        : '${file.parent.path}/$target';
    _readSheet(File(path), defines, depth + 1);
  }
}

/// [css] with every `@media (prefers-color-scheme: light)` block removed.
String _withoutLightBlocks(String css) {
  final pattern = RegExp(
    r'@media[^{]*prefers-color-scheme\s*:\s*light[^{]*\{',
    caseSensitive: false,
  );
  var out = css;
  for (var match = pattern.firstMatch(out); match != null; match = null) {
    var depth = 1;
    var end = match.end;
    while (end < out.length && depth > 0) {
      final ch = out[end];
      if (ch == '{') depth++;
      if (ch == '}') depth--;
      end++;
    }
    out = out.replaceRange(match.start, end, '');
    match = pattern.firstMatch(out);
  }

  return out;
}

/// [value] as a colour, following `@another-colour` references.
Color? _resolveGtkColor(String? value, Map<String, String> defines, int depth) {
  if (value == null || depth > _maxDepth) return null;
  final text = value.trim();
  if (text.startsWith('@')) {
    return _resolveGtkColor(defines[text.substring(1)], defines, depth + 1);
  }

  return colorFromGtkValue(text);
}

/// Parses the colour syntaxes a GTK stylesheet can define an accent with:
/// `#rgb`, `#rrggbb`, `#rrggbbaa`, `rgb()`, `rgba()` and `rgb()` with
/// fractions.
@visibleForTesting
Color? colorFromGtkValue(String value) {
  final text = value.trim().toLowerCase();
  if (text.startsWith('#')) {
    final hex = text.substring(1);
    int? channel(String part) => int.tryParse(part, radix: _hexRadix);
    switch (hex.length) {
      case 3:
        final r = channel('${hex[0]}${hex[0]}');
        final g = channel('${hex[1]}${hex[1]}');
        final b = channel('${hex[2]}${hex[2]}');
        if (r == null || g == null || b == null) return null;
        return Color.fromARGB(_opaqueAlpha, r, g, b);
      case _hexRgbDigits:
      case _hexRgbaDigits:
        final r = channel(hex.substring(_redHexOffset, _greenHexOffset));
        final g = channel(hex.substring(_greenHexOffset, _blueHexOffset));
        final b = channel(hex.substring(_blueHexOffset, _alphaHexOffset));
        if (r == null || g == null || b == null) return null;
        return Color.fromARGB(_opaqueAlpha, r, g, b);
    }

    return null;
  }
  final fn = RegExp(r'^rgba?\(([^)]*)\)$').firstMatch(text);
  if (fn == null) return null;
  final parts = (fn.group(1) ?? '')
      .split(RegExp(r'[,\s/]+'))
      .where((part) => part.isNotEmpty)
      .toList();
  if (parts.length < 3) return null;
  final numbers = <double>[];
  final percents = <bool>[];
  for (final part in parts.take(3)) {
    final percent = part.endsWith('%');
    final number = double.tryParse(
      percent ? part.substring(0, part.length - 1) : part,
    );
    if (number == null) return null;
    numbers.add(number);
    percents.add(percent);
  }
  // CSS allows both scales: `rgb(34, 204, 136)` is bytes, and
  // `rgb(0.13, 0.8, 0.53)` is fractions — the largest channel says which.
  final scaled = percents.contains(true) || numbers.any((n) => n > 1);
  final channels = [
    for (final number in numbers)
      ((scaled ? number / _byteChannelMax : number).clamp(0.0, 1.0) *
              _byteChannelMax)
          .round(),
  ];

  return Color.fromARGB(
    _opaqueAlpha,
    channels[0],
    channels[1],
    channels[2],
  );
}

/// The accent the desktop reports over the XDG portal, or null when there is
/// no portal, no session bus, or no accent set.
Future<Color?> readPortalAccent({
  DBusClient? client,
  Map<String, String>? environment,
}) async {
  final own = client == null;
  if (own) {
    final env = environment ?? Platform.environment;
    // A session with no bus address has no portal to answer.
    if ((env['DBUS_SESSION_BUS_ADDRESS'] ?? '').isEmpty) return null;
  }
  final bus = client ?? DBusClient.session();
  try {
    final settings = DBusRemoteObject(
      bus,
      name: 'org.freedesktop.portal.Desktop',
      path: DBusObjectPath('/org/freedesktop/portal/desktop'),
    );
    final reply = await settings
        .callMethod(
          'org.freedesktop.portal.Settings',
          'Read',
          [
            const DBusString('org.freedesktop.appearance'),
            const DBusString('accent-color'),
          ],
          replySignature: DBusSignature('v'),
        )
        .timeout(_portalTimeout);
    final accent = accentFromPortalValue(reply.returnValues.firstOrNull);
    if (accent != null) _log.d('portal accent $accent');

    return accent;
  } on Object catch (error) {
    // No portal, no bus, or a portal without the setting: the theme keeps
    // whatever it had.
    _log.d('portal accent unavailable: $error');

    return null;
  } finally {
    if (own) {
      try {
        await bus.close();
      } on Object catch (_) {}
    }
  }
}

/// The colour inside a portal `Read` reply, or null when it carries none.
///
/// The value arrives as a variant around `(ddd)` — three components in
/// 0..1 — and an unset accent arrives as an empty struct.
@visibleForTesting
Color? accentFromPortalValue(DBusValue? value) {
  final inner = value is DBusVariant ? value.value : value;
  if (inner is! DBusStruct) return null;
  final parts = inner.children;
  if (parts.length < 3) return null;
  final rgb = <double>[];
  for (final part in parts.take(3)) {
    final number = switch (part) {
      DBusDouble(:final value) => value,
      DBusUint32(:final value) => value / _byteChannelMax,
      _ => null,
    };
    if (number == null) return null;
    rgb.add(number.clamp(0.0, 1.0));
  }

  return Color.from(alpha: 1, red: rgb[0], green: rgb[1], blue: rgb[2]);
}
