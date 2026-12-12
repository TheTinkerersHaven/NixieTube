// Pure metadata helpers shared by the parsers: canonical text keys,
// featured-credit titles, the generic distributor placeholder and the
// system region.
//
// No networking here.

import 'dart:io' show Platform;

import 'package:nixietube/core/models/models.dart';

/// Every run that is not a letter or a digit, in any script.
///
/// ASCII-only narrowing used to erase Japanese, Korean, Cyrillic and Greek
/// credits outright: their canonical form came out empty, which the byline
/// filter then read as noise, so those tracks showed no artist at all.
final RegExp _nonAlnum = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

/// Lowercases, maps every non-alphanumeric run to a single space, trims.
String canonical(String value) =>
    value.toLowerCase().replaceAll(_nonAlnum, ' ').trim();

final _featureCreditRe = RegExp(
  r'(?:\(|\[|\b)(?:feat\.?|ft\.?|featuring|w/)\s+[^)\]]+(?:\)|\])?',
  caseSensitive: false,
);
final _featureSegmentRe = RegExp(
  // The marker has to start a word of its own: an unbounded `ft` matched
  // inside "left", "Soft" and the like, and then stripped the rest of the
  // title along with it.
  r'''\s*[\(\[]?\b(?:feat\.?|ft\.?|featuring|w/)\s+[^)\]]+[\)\]]?''',
  caseSensitive: false,
);

/// True when a title carries a featured-artist credit
/// ("Song (feat. X)"). Used to prefer the credited variant when two
/// sources disagree on a track title.
bool hasFeaturedCredit(String value) => _featureCreditRe.hasMatch(value);

/// Picks the better of two candidate titles for the same track:
/// prefers the variant carrying a featured-artist credit, otherwise
/// keeps the current one. Contributors disagree on "feat." placement,
/// so this settles it in one place instead of per call site.
String preferredTrackTitle(String current, String candidate) {
  final oldTitle = current.trim();
  final newTitle = candidate.trim();
  if (newTitle.isEmpty) return oldTitle;
  if (oldTitle.isEmpty) return newTitle;
  final oldHasFeature = hasFeaturedCredit(oldTitle);
  final newHasFeature = hasFeaturedCredit(newTitle);
  if (newHasFeature && !oldHasFeature) return newTitle;
  if (newHasFeature &&
      oldHasFeature &&
      canonical(oldTitle.replaceAll(_featureSegmentRe, '')) ==
          canonical(newTitle.replaceAll(_featureSegmentRe, ''))) {
    return newTitle;
  }

  return oldTitle;
}

/// True when [track]'s credit is the generic distributor placeholder
/// ("Release") rather than a real artist.
///
/// Distributor uploads ("Release - Topic" channels) often carry no
/// artist in their tags, so the parser falls back to the placeholder and
/// only InnerTube's watch-next panel names the real credit. Such tracks
/// need `InnerTube.enrichTrack` to heal.
bool hasGenericReleaseArtist(Track track) {
  if (track.artists.isEmpty) return true;

  return canonical(track.artistNames()) == 'release';
}

/// System region for region-restriction filtering: the default locale's
/// country, else US.
String systemRegion() {
  final locale = Platform.localeName; // e.g. "it_IT"
  final country = locale.split('_').skip(1).firstOrNull;
  final code = (country ?? '').split(RegExp('[.@]')).first.toUpperCase();
  if (code.length == 2 && RegExp(r'^[A-Z]{2}$').hasMatch(code)) {
    return code;
  }

  return 'US';
}
