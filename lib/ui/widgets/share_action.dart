// The menus' Share entry: the link to the system share panel, and to the
// clipboard on a host that has no panel.
//
// One helper for every menu, so the row, the card, the detail page and the
// Now Playing ⋮ offer the same line and the same fallback. The line itself
// is the user's template (Settings → Connections → Share message) with
// `<keywords>` filled in — see [shareTemplateKeywords].

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/sys/platform_features.dart';
import 'package:nixietube/sys/share.dart';
import 'package:nixietube/sys/sys_config.dart' show defaultShareTemplate;
import 'package:nixietube/ui/format.dart';
import 'package:nixietube/ui/state/app_messages.dart';
import 'package:nixietube/ui/state/app_state_provider.dart';

/// Whether a menu should carry the Share entry at all: a host with no panel
/// keeps Copy link, which is the same thing minus the chooser.
bool shareEntryAvailable() => supportsShareSheet(currentPlatform());

/// The keywords the share template understands, with what each becomes:
/// the editor dialog offers these as insertable chips, and the renderer
/// fills them from the shared item. `<url>` is accepted as a second
/// spelling of `<link>`. A keyword whose value the item does not carry
/// (an album on a song share, artists on a record share) is empty, and
/// the separators around it go with it — see [renderShareTemplate].
const shareTemplateKeywords = <({String name, String description})>[
  (name: 'title', description: 'Song, album or playlist title'),
  (name: 'artists', description: 'Every credited artist (songs)'),
  (name: 'artist', description: 'First credited artist (songs)'),
  (name: 'album', description: 'Album the song belongs to (songs)'),
  (name: 'year', description: 'Release year (songs)'),
  (name: 'duration', description: 'Track length as m:ss (songs)'),
  (name: 'subtitle', description: 'The line under a record’s title'),
  (name: 'kind', description: 'Album, EP, single… (records)'),
  (name: 'link', description: 'The YouTube Music link'),
];

/// The characters a separator between two keywords is made of: spaces and
/// the punctuation a template puts around a value (`Title — Artist`,
/// `Artist, Title`, `(Year)`). When the keyword between two of them is
/// empty, the run goes with it instead of leaving `Title — ` behind.
const _separatorChars = {
  ' ',
  '\t',
  '—',
  '–',
  '-',
  '·',
  '•',
  '|',
  '/',
  ',',
  ';',
  ':',
  '(',
  ')',
  '[',
  ']',
};

/// A `<keyword>` in a template: angle brackets around a bare name.
final _keywordRe = RegExp('<([A-Za-z]+)>');

/// Fills [template]'s `<keywords>` from [fields] and tidies the result.
///
/// A keyword the fields do not name is left as written, so a mistyped
/// one stays visible in the preview instead of vanishing. A keyword
/// whose value is empty takes the separator run before it (and the one
/// after it) with it, so `<title> — <artists>` on a track with no
/// credited artists reads just the title; a line left with nothing in
/// it is dropped entirely. When nothing survives, [fallback] — the bare
/// link — is what the panel gets.
String renderShareTemplate(
  String template,
  Map<String, String> fields, {
  String fallback = '',
}) {
  final lines = <String>[];
  for (final rawLine in template.split('\n')) {
    final line = _renderShareLine(rawLine, fields);
    if (line.isNotEmpty) lines.add(line);
  }
  if (lines.isEmpty) return fallback;

  return lines.join('\n');
}

/// One template line with its keywords filled in (see
/// [renderShareTemplate] for the tidying rules).
String _renderShareLine(String line, Map<String, String> fields) {
  // Alternating literal text and keyword names, in template order.
  final tokens = <(bool, String)>[];
  var last = 0;
  for (final match in _keywordRe.allMatches(line)) {
    if (match.start > last) {
      tokens.add((false, line.substring(last, match.start)));
    }
    tokens.add((true, match[1] ?? ''));
    last = match.end;
  }
  if (last < line.length) tokens.add((false, line.substring(last)));

  final pieces = <String>[];
  // The next literal loses its leading separators, and gains a space
  // first if what came before the empty keyword was a word: both strips
  // removed the gap between two words, which must not fuse them.
  var stripNextLeading = false;
  var gapBetweenWords = false;

  void addPiece(String value) {
    if (value.isEmpty) return;
    if (gapBetweenWords && !_separatorChars.contains(value[0])) {
      // The last piece still holding anything: the one the empty
      // keyword's trailing strip may just have emptied does not count.
      for (final piece in pieces.reversed) {
        if (piece.isEmpty) {
          continue;
        }
        if (!_separatorChars.contains(piece[piece.length - 1])) {
          pieces.add(' ');
        }
        break;
      }
    }
    gapBetweenWords = false;
    pieces.add(value);
  }

  for (final (isKeyword, text) in tokens) {
    if (!isKeyword) {
      var value = text;
      if (stripNextLeading) {
        value = _stripLeadingSeparators(value);
        stripNextLeading = false;
      }
      addPiece(value);
      continue;
    }
    final value = fields[text];
    if (value == null) {
      // Unknown keyword: keep it as written so the mistake is visible.
      stripNextLeading = false;
      addPiece('<$text>');
    } else if (value.isEmpty) {
      if (pieces.isNotEmpty) {
        pieces.add(_stripTrailingSeparators(pieces.removeLast()));
      }
      stripNextLeading = true;
      gapBetweenWords = pieces.any((piece) => piece.isNotEmpty);
    } else {
      stripNextLeading = false;
      addPiece(value);
    }
  }

  return pieces.join().trim();
}

/// [text] without its leading separator run.
String _stripLeadingSeparators(String text) {
  var end = 0;
  while (end < text.length && _separatorChars.contains(text[end])) {
    end++;
  }

  return text.substring(end);
}

/// [text] without its trailing separator run.
String _stripTrailingSeparators(String text) {
  var end = text.length;
  while (end > 0 && _separatorChars.contains(text[end - 1])) {
    end--;
  }

  return text.substring(0, end);
}

/// What a song share can fill in: every keyword [shareTemplateKeywords]
/// names for a track, empty where the track carries nothing.
Map<String, String> trackShareFields(Track track) {
  final link = 'https://youtu.be/${track.videoId}';

  return {
    'title': track.title,
    'artists': track.artistNames(),
    'artist': track.artists.isEmpty ? '' : track.artists.first.name,
    'album': track.album?.name ?? '',
    'year': track.album?.year ?? '',
    'duration': track.durationSec > 0 ? formatDuration(track.durationSec) : '',
    'subtitle': '',
    'kind': track.album?.kind?.label ?? '',
    'link': link,
    'url': link,
  };
}

/// What a record share (album, playlist, artist) can fill in: the song
/// keywords are empty, so the default template leaves just the title
/// over the link, and a custom one reaches for `<subtitle>` instead.
Map<String, String> recordShareFields({
  required String title,
  required String subtitle,
  required String url,
  String? kindLabel,
}) => {
  'title': title,
  'artists': '',
  'artist': '',
  'album': '',
  'year': '',
  'duration': '',
  'subtitle': subtitle,
  'kind': kindLabel ?? '',
  'link': url,
  'url': url,
};

/// The configured share template, or the default where the tree has no
/// app state above it (a menu built in a test, say).
String shareTemplateOf(BuildContext context) {
  try {
    return ProviderScope.containerOf(
      context,
      listen: false,
    ).read(appStateProvider.notifier).config.shareTemplate;
  } on Object {
    return defaultShareTemplate;
  }
}

/// What a share panel gets for [track]: [template] filled in, or the
/// link alone when nothing in it survives.
String shareTextForTrack(Track track, {String? template}) =>
    renderShareTemplate(
      template ?? defaultShareTemplate,
      trackShareFields(track),
      fallback: 'https://youtu.be/${track.videoId}',
    );

/// What a share panel gets for a record (album, playlist, artist).
String shareTextForRecord({
  required String title,
  required String subtitle,
  required String url,
  String? kindLabel,
  String? template,
}) => renderShareTemplate(
  template ?? defaultShareTemplate,
  recordShareFields(
    title: title,
    subtitle: subtitle,
    url: url,
    kindLabel: kindLabel,
  ),
  fallback: url,
);

/// Offers [text] to the system share panel. Where the panel does not open —
/// no chooser on this host, or the platform refused — the text goes to the
/// clipboard with the same notice Copy link shows, so the press is never a
/// silent nothing.
Future<void> shareOrCopy(
  BuildContext context,
  String text, {
  String? subject,
}) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  final messages = _messagesOf(context);
  if (await openSharePanel(text, subject: subject)) return;
  await Clipboard.setData(ClipboardData(text: text));
  const notice = 'Link copied to clipboard.';
  if (messages != null) {
    messages.show(const AppMessage(notice));

    return;
  }
  messenger?.showSnackBar(const SnackBar(content: Text(notice)));
}

/// The shell's message controller, when there is one above [context].
AppMessages? _messagesOf(BuildContext context) {
  try {
    final container = ProviderScope.containerOf(context, listen: false);
    // Read the state first: the default notifier throws when no controller
    // is overridden, which is what sends the message to the fallback
    // SnackBar instead of a detached bar.
    container.read(appMessagesProvider);

    return container.read(appMessagesProvider.notifier);
  } on Object {
    return null;
  }
}
