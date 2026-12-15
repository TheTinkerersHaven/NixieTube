// The menus' Share entry: the link to the system share panel, and to the
// clipboard on a host that has no panel.
//
// One helper for every menu, so the row, the card, the detail page and the
// Now Playing ⋮ offer the same line and the same fallback.

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/sys/platform_features.dart';
import 'package:nixietube/sys/share.dart';
import 'package:nixietube/ui/state/app_messages.dart';
import 'package:provider/provider.dart';

/// Whether a menu should carry the Share entry at all: a host with no panel
/// keeps Copy link, which is the same thing minus the chooser.
bool shareEntryAvailable() => supportsShareSheet(currentPlatform());

/// What a share panel gets for [track]: the name, its artists and the link,
/// the way a message would read it.
String shareTextForTrack(Track track) {
  final artists = track.artists.map((artist) => artist.name).join(', ');
  final link = 'https://youtu.be/${track.videoId}';

  return artists.isEmpty ? link : '${track.title} — $artists\n$link';
}

/// What a share panel gets for a record: its name and its page's link.
String shareTextFor(String title, String url) => '$title\n$url';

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
    return Provider.of<AppMessages>(context, listen: false);
  } on ProviderNotFoundException {
    return null;
  }
}
