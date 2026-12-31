// InnerTube response parsers.
//
// Pure functions over decoded JSON (`json.dart` navigation). Network calls
// stay in `inner_tube.dart`; search ranking that needs extra fetches calls
// back through helpers here.

import 'dart:math' show log;

import 'package:nixietube/core/innertube/json.dart';
import 'package:nixietube/core/innertube/metadata.dart' show canonical;
import 'package:nixietube/core/innertube/track_merge.dart';
import 'package:nixietube/core/models/models.dart';

/// Lowercases, maps every non-alphanumeric run to a space, trims.
String canonicalMetadata(String value) => canonical(value);

/// The node as an int, or null when the JSON held anything else.
int? intOrNull(dynamic node) => node is int ? node : null;

/// "m:ss" (or "h:mm:ss") to seconds; 0 when unparseable.
int toDurationSec(String s) {
  final parts = <int>[];
  for (final p in s.split(':')) {
    final v = int.tryParse(p);
    if (v == null) return 0;
    parts.add(v);
  }
  if (parts.isEmpty) return 0;
  var acc = 0;
  for (final p in parts) {
    acc = acc * 60 + p;
  }

  return acc;
}

/// The running time of a list row when it sits in the fixed columns.
///
/// Playlist and liked-songs rows keep the duration beside the title
/// (in `fixedColumns`) instead of inside the text columns, so
/// [parseListItem] cannot see it. Returns 0 when the row carries no
/// duration.
int parseRowDuration(dynamic li) {
  final fixed = nav(li, const ['fixedColumns']);
  if (fixed is! List) return 0;
  for (final col in fixed) {
    final runs = nav(col, const [
      'musicResponsiveListItemFixedColumnRenderer',
      'text',
      'runs',
    ]);
    if (runs is! List) continue;
    for (final run in runs) {
      final value = str(nav(run, const ['text']));
      if (value == null || !_durationRe.hasMatch(value)) continue;

      return toDurationSec(value);
    }
  }

  return 0;
}

/// Thumbnails from a raw `thumbnails` array; entries without a URL are skipped.
List<Thumbnail> parseThumbnailList(dynamic arr) {
  if (arr is! List) return [];
  final out = <Thumbnail>[];
  for (final it in arr) {
    final url = str(nav(it, const ['url']));
    if (url == null) continue;
    out.add(
      Thumbnail(
        url,
        width: intOrNull(nav(it, const ['width'])) ?? 0,
        height: intOrNull(nav(it, const ['height'])) ?? 0,
      ),
    );
  }

  return out;
}

/// First `thumbnails` array found anywhere under [node], plus the
/// API's own square crops (`croppedSquareThumbnailRenderer`, the same
/// fallback Metrolist reads) appended as extra candidates. Square
/// tiles then prefer an API-authored square over center-cropping a
/// wide frame, while largest-by-width selection (banners, MPRIS)
/// keeps the wide originals. Each call site passes a single item or
/// header node, so at most one crop array ever applies.
List<Thumbnail> parseThumbnails(dynamic node) {
  final arr = findFirst(node, 'thumbnails');
  if (arr is! List) return [];
  final out = parseThumbnailList(arr);
  final seen = out.map((t) => t.url).toSet();
  for (final r in findAll(node, 'croppedSquareThumbnailRenderer')) {
    final thumbs = nav(r, const ['thumbnail', 'thumbnails']);
    if (thumbs is! List) continue;
    for (final t in parseThumbnailList(thumbs)) {
      if (seen.add(t.url)) out.add(t);
    }
  }

  return out;
}

/// Current like state of a menu item. The *toggled* endpoint names
/// the state the toggle sits in; the *default* endpoint is the
/// transition away from it, so reading the default reports likes
/// for unliked songs and vice versa.
RatingStatus parseLikeRating(dynamic item) {
  final overlay = str(
    nav(item, const [
      'menu',
      'menuRenderer',
      'topLevelButtons',
      0,
      'likeButtonRenderer',
      'likeStatus',
    ]),
  );
  if (overlay != null) return RatingStatus.fromValue(overlay);
  final menuItems = nav(item, const ['menu', 'menuRenderer', 'items']);
  if (menuItems is! List) return RatingStatus.unknown;
  // Toggle entries name the current state in `toggledServiceEndpoint`;
  // `defaultServiceEndpoint` is the transition away from it (reading the
  // default reports likes for unliked songs and vice versa). Like and
  // dislike live in separate toggles, so an INDIFFERENT like-toggle must
  // not shadow a DISLIKE elsewhere: prefer LIKE, then DISLIKE.
  var sawDislike = false;
  var sawIndifferent = false;
  RatingStatus? plainStatus;
  for (final entry in menuItems) {
    final toggle = nav(entry, const ['toggleMenuServiceItemRenderer']);
    if (toggle != null) {
      final toggled = str(
        nav(toggle, const ['toggledServiceEndpoint', 'likeEndpoint', 'status']),
      );
      if (toggled == null || toggled.trim().isEmpty) {
        // No toggled endpoint (e.g. library/pin toggles): skip rather
        // than report the default inverted.
        continue;
      }
      final current = RatingStatus.fromValue(toggled);
      if (current == RatingStatus.like) return current;
      if (current == RatingStatus.dislike) {
        sawDislike = true;
      } else if (current == RatingStatus.indifferent) {
        sawIndifferent = true;
      }
      // Unknown toggled values fall through to the priority below.
      continue;
    }
    final status = str(
      nav(entry, const [
        'menuServiceItemRenderer',
        'serviceEndpoint',
        'likeEndpoint',
        'status',
      ]),
    );
    if (status != null && status.trim().isNotEmpty && plainStatus == null) {
      plainStatus = RatingStatus.fromValue(status);
    }
  }
  if (sawDislike) return RatingStatus.dislike;
  if (sawIndifferent) return RatingStatus.indifferent;
  if (plainStatus != null) return plainStatus;

  return RatingStatus.unknown;
}

final _durationRe = RegExp(r'\d{1,3}:\d{2}(:\d{2})?');

final _viewsRe = RegExp(
  r'\d[\d.,\s]*(mila|mln|k|m|b)?\s*(views|riproduzioni|'
  'visualizzazioni|vues|vistas|aufrufe|weergaven|reproducciones|visualiza|'
  'visualizações|streams?|plays|再生|조회수|просмотров)',
  caseSensitive: false,
);

const _typeLabels = {
  'Song',
  'Video',
  'Album',
  'Single',
  'EP',
  'Release',
  'Artist',
  'Playlist',
  'Podcast',
  'Episode',
  'Profile',
  'Channel',
};

/// [_typeLabels] already canonicalised, so the byline filter compares a
/// string instead of re-normalising twelve labels for every run.
final _canonicalTypeLabels = {
  for (final label in _typeLabels) canonicalMetadata(label),
};

/// Patterns the row parsers reuse: the VM does not intern RegExp, so
/// building one per run is per-row work on a 5000-row playlist.
final _yearRe = RegExp(r'(19|20)\d{2}');
final _exactDurationRe = RegExp(r'^\d{1,3}:\d{2}(:\d{2})?$');
final _countNounRe = RegExp(
  r'\b(views|plays|likes|subscribers|followers|listeners|streams)\b',
  caseSensitive: false,
);
final _viewsCountRe = RegExp(r'([\d.,]+)\s*([KMBkmb]?)');
final _groupingSeparatorRe = RegExp('[.,]');
final _trailingPunctuationRe = RegExp(r'[,;:]+$');

final _skipWordsRe = RegExp(
  r'\b(views|plays|subscribers|followers|listeners)\b',
  caseSensitive: false,
);

final _creditStripRe = RegExp(
  r'^(feat\.?|ft\.?|featuring)\s+',
  caseSensitive: false,
);

/// Characters a year is written in: what tells a bare year in a byline
/// apart from any other number.
const _yearLength = 4;

/// True when a byline run is metadata, not a credit: bare joiners
/// ("and", "feat"), type labels ("official", "lyric video"), years,
/// durations and count strings ("1.2M views"). Byline runs mix real
/// artist names with this noise, so every consumer filters first.
bool isBylineNoise(String value) {
  final v = canonicalMetadata(value);
  const plain = {
    '',
    'and',
    'feat',
    'ft',
    'with',
    'music',
    'audio',
    'official',
    'lyrics',
    'lyric video',
  };
  if (plain.contains(v)) return true;
  if (v == 'public' ||
      v == 'unlisted' ||
      v == 'public playlist' ||
      v == 'unlisted playlist') {
    return true;
  }
  if (_canonicalTypeLabels.contains(v)) return true;
  if (_yearRe.hasMatch(v) && v.length == _yearLength) {
    return true;
  }
  if (_exactDurationRe.hasMatch(v)) return true;

  return _countNounRe.hasMatch(value);
}

/// Single-token joiners between linked artists ("A x B"): never an artist
/// credit on their own. Multi-word credits ("Camo & Krooked") pass through.
bool isCreditConjunction(String value) {
  if (value.contains(RegExp(r'\s'))) return false;
  const joins = {
    'x',
    'e',
    'y',
    'et',
    'vs',
    'versus',
    'meets',
    'pres',
    'presents',
  };

  return joins.contains(canonicalMetadata(value));
}

/// First linked channel (artist/owner) across header run lists.
ArtistRef? channelRefFromRuns(List<dynamic> runLists) {
  for (final runs in runLists) {
    if (runs is! List) continue;
    for (final run in runs) {
      final id = str(
        nav(run, const ['navigationEndpoint', 'browseEndpoint', 'browseId']),
      );
      if (id != null && id.startsWith('UC')) {
        final name = (str(nav(run, const ['text'])) ?? '').trim();
        final lower = name.toLowerCase();
        if (name.isNotEmpty &&
            lower != 'public' &&
            lower != 'unlisted' &&
            lower != 'public playlist' &&
            lower != 'unlisted playlist') {
          return ArtistRef(name, browseId: id);
        }
      }
    }
  }

  return null;
}

/// Plain-text fallback for headers with no linked channel. Composite runs
/// carrying bullets are skipped, as are digit-leading runs (counts, years).
ArtistRef? plainRefFromRuns(List<dynamic> runLists) {
  for (final runs in runLists) {
    if (runs is! List) continue;
    for (final run in runs) {
      final text = (str(nav(run, const ['text'])) ?? '').trim();
      if (text.isEmpty) continue;
      if (text.contains('•') || text.contains('·')) continue;
      if ('0123456789'.contains(text[0])) continue;
      if (isBylineNoise(text)) continue;

      return ArtistRef(text);
    }
  }

  return null;
}

final _releaseYearRe = RegExp(r'(?<!\d)(?:19|20)\d{2}(?!\d)');

/// First release year in an album header subtitle ("Album • 2015").
String detectReleaseYear(String text) =>
    _releaseYearRe.firstMatch(text)?.group(0) ?? '';

/// Release kind from subtitle tokens ("Album • 2015", "Single").
/// Token order matters: 'ep' beats 'album' so "EP • Album" reads as an
/// EP. Null when no token matches — most artist bylines have none.
ReleaseKind? detectReleaseKind(String text) {
  final tokens = text
      .toLowerCase()
      .replaceAll(RegExp('[^a-z0-9]+'), ' ')
      .split(' ')
      .where((t) => t.isNotEmpty)
      .toSet();
  if (tokens.contains('ep')) return ReleaseKind.ep;
  if (tokens.contains('single')) return ReleaseKind.single;
  if (tokens.contains('compilation')) return ReleaseKind.compilation;
  if (tokens.contains('mixed')) return ReleaseKind.mixed;
  if (tokens.contains('album')) return ReleaseKind.album;

  return null;
}

/// First watch video id linked from title runs, or null. Title and
/// artist runs share one array, so this scans for the first run that
/// actually carries a watch endpoint.
String? firstVideoId(dynamic runs) {
  if (runs is! List) return null;
  for (final run in runs) {
    final id = str(
      nav(run, const ['navigationEndpoint', 'watchEndpoint', 'videoId']),
    );
    if (id != null) return id;
  }

  return null;
}

/// Builds a track from the fields a row renderer extracted.
///
/// The three row shapes (`musicResponsiveListItemRenderer`,
/// `playlistPanelVideoRenderer`, `musicTwoRowItemRenderer`) keep the
/// title, credits, duration and badges in different places, but the
/// track they describe is the same. Each parser extracts its own fields
/// and calls this, so artist dedup, the radio playlist id, the artist
/// channel id and credit/album interpretation live in one place.
Track? trackFromRow({
  required String? videoId,
  required String title,
  required List<List<dynamic>> creditColumns,
  List<Thumbnail> thumbnails = const [],
  String? playlistId,
  String? views,
  int? duration,
  RatingStatus rating = RatingStatus.unknown,
  bool explicit = false,
  bool detectViews = true,
  bool detectDuration = true,
  bool inferAlbumFromPlain = true,
  bool firstAlbumWins = false,
  bool fillArtistId = true,
}) {
  if (videoId == null || videoId.isEmpty) return null;
  final credits = _readRowCredits(
    creditColumns,
    title,
    detectViews: detectViews,
    detectDuration: detectDuration,
    inferAlbumFromPlain: inferAlbumFromPlain,
    firstAlbumWins: firstAlbumWins,
  );
  final artists = _distinctArtists(credits.artists);

  return Track(
    videoId: videoId,
    title: title,
    artists: artists,
    album: credits.album,
    durationSec: duration ?? credits.duration,
    thumbnails: thumbnails,
    playlistId: playlistId,
    radioPlaylistId: 'RDAMVM$videoId',
    artistId: fillArtistId ? _firstChannelId(artists) : null,
    views: views ?? credits.views,
    rating: rating,
    explicit: explicit,
  );
}

/// Parses a `musicResponsiveListItemRenderer` row into a track.
Track? parseListItem(dynamic li) {
  final cols = _listItemColumns(li);
  if (cols.isEmpty) return null;
  final titleRuns = cols[0];
  final identity = _listItemIdentity(li, titleRuns);
  if (identity == null) return null;

  return trackFromRow(
    videoId: identity.videoId,
    title: runsText(titleRuns),
    creditColumns: cols.skip(1).toList(),
    thumbnails: parseThumbnails(li),
    playlistId: identity.playlistId,
    rating: parseLikeRating(li),
    explicit: parseExplicit(li),
  );
}

/// The text runs of every flex column of a list row.
List<List<dynamic>> _listItemColumns(dynamic li) {
  final flex = nav(li, const ['flexColumns']);
  if (flex is! List) return const [];
  final cols = <List<dynamic>>[];
  for (final col in flex) {
    final runs = nav(col, const [
      'musicResponsiveListItemFlexColumnRenderer',
      'text',
      'runs',
    ]);
    if (runs is List) cols.add(runs);
  }

  return cols;
}

/// Adds the artist channels in [items] to [out]'s "Artists" section,
/// skipping ids that are already listed.
void _surfaceArtists(Map<String, List<ShelfItem>> out, List<ShelfItem> items) {
  for (final it in items) {
    if (it is! BrowseItem || !it.browseId.startsWith('UC')) continue;
    final artists = out.putIfAbsent('Artists', () => []);
    if (artists.any((a) => a is BrowseItem && a.browseId == it.browseId)) {
      continue;
    }
    artists.add(it);
  }
}

/// The video id of a list row, and the playlist it belongs to.
({String videoId, String? playlistId})? _listItemIdentity(
  dynamic li,
  List<dynamic> titleRuns,
) {
  final fromTitle = firstVideoId(titleRuns);
  if (fromTitle != null) return (videoId: fromTitle, playlistId: null);
  final watch = nav(li, const ['navigationEndpoint', 'watchEndpoint']);
  final videoId = str(nav(watch, const ['videoId']));
  if (videoId == null) return null;

  return (videoId: videoId, playlistId: str(nav(watch, const ['playlistId'])));
}

/// One text/bullet segment of a byline, after splitting runs that pack
/// several segments into one string ("Artist • Album"). A bullet carries
/// no text and only separates segments.
class _CreditRun {
  const _CreditRun(this.text, {this.browseId, this.bullet = false});

  final String text;
  final String? browseId;
  final bool bullet;
}

/// Flattens row text columns into credit segments, splitting bullets
/// embedded inside a run. List rows already use separate bullet runs;
/// two-row subtitles often pack "Artist • Album" into one run. Linked
/// runs (a browse id) stay whole, since the link applies to the run.
List<_CreditRun> _creditRuns(List<List<dynamic>> columns) {
  final out = <_CreditRun>[];
  for (final col in columns) {
    for (final run in col) {
      final raw = (str(nav(run, const ['text'])) ?? '').trim();
      if (raw.isEmpty) continue;
      if (raw == '•' || raw == '·') {
        out.add(const _CreditRun('', bullet: true));
        continue;
      }
      final browseId = str(
        nav(run, const ['navigationEndpoint', 'browseEndpoint', 'browseId']),
      );
      if (browseId != null) {
        out.add(_CreditRun(raw, browseId: browseId));
        continue;
      }
      final pieces = raw.split(RegExp(r'\s*[•·]\s*'));
      for (var i = 0; i < pieces.length; i++) {
        if (i > 0) out.add(const _CreditRun('', bullet: true));
        final text = pieces[i].trim();
        if (text.isNotEmpty) out.add(_CreditRun(text));
      }
    }
  }

  return out;
}

/// The credits, duration and views carried by a row's text columns
/// (the title column excluded). [detectViews] and [detectDuration]
/// skip the text scans for renderers that carry those elsewhere (panel
/// bylines, two-row subtitles); [inferAlbumFromPlain] controls the
/// plain-text album fallback; [firstAlbumWins] keeps the first linked
/// album instead of the last.
({List<ArtistRef> artists, AlbumRef? album, int duration, String views})
_readRowCredits(
  List<List<dynamic>> columns,
  String title, {
  bool detectViews = true,
  bool detectDuration = true,
  bool inferAlbumFromPlain = true,
  bool firstAlbumWins = false,
}) {
  final artists = <ArtistRef>[];
  final plainGroups = <String>[];
  final plainGroup = StringBuffer();
  AlbumRef? album;
  var duration = 0;
  var views = '';

  void flushPlainGroup() {
    final value = plainGroup.toString().trim();
    if (value.isNotEmpty) plainGroups.add(value);
    plainGroup.clear();
  }

  void setAlbum(AlbumRef candidate) {
    if (firstAlbumWins && album != null) return;
    album = candidate;
  }

  // The runs are a pure function of the columns, and the flags are a
  // function of the runs: compute them once and walk both.
  final runs = _creditRuns(columns);
  final segments = _creditSegmentFlags(runs);
  var segmentIdx = 0;

  for (final run in runs) {
    if (run.bullet) {
      flushPlainGroup();
      segmentIdx++;
      continue;
    }
    final text = run.text;
    if (text.isEmpty) continue;
    if (detectViews && views.isEmpty && _viewsRe.hasMatch(text)) {
      views = text;
      continue;
    }
    if (detectDuration && _durationRe.hasMatch(text)) {
      duration = toDurationSec(text);
      continue;
    }
    final browseId = run.browseId;
    if (browseId != null && browseId.startsWith('UC')) {
      flushPlainGroup();
      artists.add(ArtistRef(text, browseId: browseId));
    } else if (browseId != null && browseId.startsWith('MPRE')) {
      flushPlainGroup();
      setAlbum(
        AlbumRef(text, browseId: browseId, kind: detectReleaseKind(text)),
      );
    } else if (browseId == null &&
        !isBylineNoise(text) &&
        !_skipWordsRe.hasMatch(text)) {
      final credit = text
          .replaceAll(_creditStripRe, '')
          .trim()
          .replaceAll(_trailingPunctuationRe, '');
      if (_isArtistCredit(credit, segmentIdx, segments)) {
        artists.add(ArtistRef(credit));
      } else {
        // Runs before the first bullet form one artist credit; runs after
        // a bullet are a separate release field.
        if (plainGroup.isNotEmpty) plainGroup.write(' ');
        plainGroup.write(text);
      }
    }
  }
  flushPlainGroup();
  if (artists.isEmpty) {
    if (plainGroups.isNotEmpty) artists.add(ArtistRef(plainGroups.first));
    if (album == null && inferAlbumFromPlain) {
      for (final group in plainGroups.skip(1)) {
        if (canonicalMetadata(group) != canonicalMetadata(title)) {
          setAlbum(AlbumRef(group, kind: detectReleaseKind(group)));
          break;
        }
      }
    }
  }

  return (artists: artists, album: album, duration: duration, views: views);
}

/// Which bullet-separated credit segments carry artist or album links.
({List<bool> hasArtist, List<bool> hasRelease}) _creditSegmentFlags(
  List<_CreditRun> runs,
) {
  final hasArtist = <bool>[false];
  final hasRelease = <bool>[false];
  for (final run in runs) {
    if (run.bullet) {
      hasArtist.add(false);
      hasRelease.add(false);
      continue;
    }
    final browseId = run.browseId;
    if (browseId != null && browseId.startsWith('UC')) {
      hasArtist.last = true;
    }
    if (browseId != null && browseId.startsWith('MPRE')) {
      hasRelease.last = true;
    }
  }

  return (hasArtist: hasArtist, hasRelease: hasRelease);
}

/// Whether [credit] in segment [segmentIdx] names an artist.
bool _isArtistCredit(
  String credit,
  int segmentIdx,
  ({List<bool> hasArtist, List<bool> hasRelease}) segments,
) {
  final inArtistZone =
      segmentIdx < segments.hasArtist.length &&
      segments.hasArtist[segmentIdx] &&
      !(segmentIdx < segments.hasRelease.length &&
          segments.hasRelease[segmentIdx]);

  return inArtistZone &&
      credit.isNotEmpty &&
      !isBylineNoise(credit) &&
      !isCreditConjunction(credit);
}

/// The artists of a row, without repeated names.
List<ArtistRef> _distinctArtists(List<ArtistRef> artists) {
  final seen = <String>{};
  final distinct = <ArtistRef>[];
  for (final artist in artists) {
    if (seen.add(artist.name)) distinct.add(artist);
  }

  return distinct;
}

/// The channel id of the first linked artist.
String? _firstChannelId(List<ArtistRef> artists) {
  for (final artist in artists) {
    final browseId = artist.browseId;
    if (browseId != null && browseId.startsWith('UC')) return browseId;
  }

  return null;
}

/// True when an item renderer carries the explicit badge: a `badges`
/// array holding a `musicInlineBadgeRenderer` whose icon is
/// `MUSIC_EXPLICIT_BADGE`. Only a UI badge — there is no dedicated
/// boolean field, and `videoDetails` never includes it, so tracks
/// fetched by id alone always read false. Missing `badges` means not
/// marked, not unknown.
bool parseExplicit(dynamic node) {
  final badges = nav(node, const ['badges']);
  if (badges is! List) return false;
  for (final b in badges) {
    final iconType = str(
      nav(b, const ['musicInlineBadgeRenderer', 'icon', 'iconType']),
    );
    if (iconType == 'MUSIC_EXPLICIT_BADGE') return true;
  }

  return false;
}

/// Parses a watch-next `playlistPanelVideoRenderer` row into a track.
Track? parsePanelVideo(dynamic item) {
  final title = runsText(nav(item, const ['title', 'runs']));
  final videoId = str(
    nav(item, const ['navigationEndpoint', 'watchEndpoint', 'videoId']),
  );
  if (videoId == null) return null;
  final byline =
      nav(item, const ['longBylineText', 'runs']) ??
      nav(item, const ['shortBylineText', 'runs']);
  final runs = byline is List ? byline : const [];
  var duration = toDurationSec(
    runsText(nav(item, const ['lengthText', 'runs'])),
  );
  if (duration <= 0) {
    duration = toDurationSec(
      str(nav(item, const ['lengthText', 'simpleText'])) ?? '',
    );
  }

  return trackFromRow(
    videoId: videoId,
    title: title,
    // A byline is one runs array; views and duration live elsewhere on
    // the panel (`lengthText`), so the credit scan must not treat them
    // as text columns.
    creditColumns: [runs],
    thumbnails: parseThumbnails(item),
    duration: duration,
    rating: parseLikeRating(item),
    explicit: parseExplicit(item),
    detectViews: false,
    detectDuration: false,
  );
}

/// Parses a home-feed element into a shelf, or null when unsupported/empty.
Shelf? parseShelf(dynamic el) {
  if (el is! Map) return null;
  final carousel = el['musicCarouselShelfRenderer'];
  if (carousel is Map) {
    final title = runsText(
      nav(carousel, const [
        'header',
        'musicCarouselShelfBasicHeaderRenderer',
        'title',
        'runs',
      ]),
    );
    if (title.isEmpty) return null;
    final contents = nav(carousel, const ['contents']);
    final items = <ShelfItem>[];
    if (contents is List) {
      for (final it in contents) {
        final item = parseShelfItem(it);
        if (item != null) items.add(item);
      }
    }
    if (items.isEmpty) return null;

    return Shelf(title, items, continuation: _shelfContinuation(el, carousel));
  }
  final musicShelf = el['musicShelfRenderer'];
  if (musicShelf is Map) {
    var title = runsText(nav(musicShelf, const ['title', 'runs']));
    final contents = nav(musicShelf, const ['contents']);
    final items = <ShelfItem>[];
    if (contents is List) {
      for (final it in contents) {
        final li = nav(it, const ['musicResponsiveListItemRenderer']);
        if (li == null) continue;
        final t = parseListItem(li);
        if (t != null) items.add(ShelfItem.song(t));
      }
    }
    if (items.isEmpty) return null;
    if (title.isEmpty) title = 'Songs';

    return Shelf(
      title,
      items,
      continuation: _shelfContinuation(el, musicShelf),
    );
  }

  return null;
}

/// Best-effort continuation token for [Shelf.continuation].
///
/// YouTube carries more-items tokens in different places depending on the
/// shelf renderer version: sometimes at the shelf element itself, sometimes
/// inside the renderer, and sometimes as the trailing
/// `continuationItemRenderer` of `contents`. Every path is tried and `null`
/// is returned when none is present, so a shelf without a token simply
/// never offers a load-more action.
String? _shelfContinuation(dynamic el, dynamic renderer) {
  /// The token carried by [node], in any of the shapes YouTube uses: a
  /// bare `continuation`, a `continuationCommand`, or the older
  /// `continuations[].nextContinuationData`.
  String? token(dynamic node) {
    if (node is! Map) return null;
    final cont = nav(node, const ['continuation']);
    if (cont is String) return cont.isEmpty ? null : cont;
    if (cont is Map) {
      final t = str(nav(cont, const ['token']));
      if (t?.isNotEmpty == true) return t;
    }
    final command = str(
      nav(node, const ['continuationEndpoint', 'continuationCommand', 'token']),
    );
    if (command?.isNotEmpty == true) return command;
    final continuations = nav(node, const ['continuations']);
    if (continuations is List) {
      for (final entry in continuations) {
        final next = str(
          nav(entry, const ['nextContinuationData', 'continuation']),
        );
        if (next?.isNotEmpty == true) return next;
      }
    }

    return null;
  }

  final t = token(el);
  if (t != null) return t;
  final r = token(renderer);
  if (r != null) return r;

  // A trailing continuationItemRenderer among the shelf's own contents
  // (the element's `contents` is the renderer wrapper, not a list).
  final contents = renderer is Map ? renderer['contents'] : null;
  if (contents is List) {
    for (final item in contents) {
      final ci = nav(item, const ['continuationItemRenderer']);
      final ct = token(ci);
      if (ct != null) return ct;
    }
  }

  return null;
}

/// Mood filter titles from a home response's chip cloud
/// (`chipCloudChipRenderer` nodes, e.g. Relax/Workout/Party), deduped
/// case-insensitively in feed order. Empty when the response carries
/// no chips. Tapping a chip runs a plain search for its title, so
/// only the text is kept.
List<String> parseHomeMoods(dynamic res) {
  final out = <String>[];
  final seen = <String>{};
  for (final chip in findAll(res, 'chipCloudChipRenderer')) {
    final title = runsText(nav(chip, const ['text', 'runs'])).trim();
    if (title.isEmpty || !seen.add(title.toLowerCase())) continue;
    out.add(title);
  }

  return out;
}

/// Artist keys for shelf ranking: UC channel ids plus canonical
/// names, so feed items link to library artists with or without ids.
Set<String> shelfArtistKeys({
  required List<BrowseItem> artists,
  required List<Track> tracks,
}) {
  final out = <String>{};
  for (final a in artists) {
    if (a.browseId.isNotEmpty) out.add(a.browseId);
    final n = canonicalMetadata(a.title);
    if (n.isNotEmpty) out.add(n);
  }
  for (final t in tracks) {
    for (final a in t.artists) {
      final id = a.browseId;
      if (id != null && id.isNotEmpty) out.add(id);
      final n = canonicalMetadata(a.name);
      if (n.isNotEmpty) out.add(n);
    }
  }

  return out;
}

/// Orders home shelves by user-centricity, stable: shelves whose
/// items overlap the user's own tracks (history/liked ids), artists,
/// or personalized mix seeds come first; generic editorial shelves
/// (charts, new music with no overlap) keep feed order at the bottom.
/// An empty profile scores everything zero, preserving feed order —
/// so signed-out users see no change.
List<Shelf> rankShelvesByProfile(
  List<Shelf> shelves, {
  required Set<String> trackIds,
  required Set<String> artistKeys,
}) {
  bool artistHit(Track t) {
    for (final a in t.artists) {
      final id = a.browseId;
      if (id != null && id.isNotEmpty && artistKeys.contains(id)) {
        return true;
      }
      final n = canonicalMetadata(a.name);
      if (n.isNotEmpty && artistKeys.contains(n)) return true;
    }

    return false;
  }

  int score(ShelfItem item) {
    if (item is SongItem) {
      final t = item.track;
      var s = 0;
      if (t.videoId.isNotEmpty && trackIds.contains(t.videoId)) s += 3;
      if (artistHit(t)) s += 2;
      final pid = t.playlistId ?? '';
      if (pid.startsWith('RDEM') || pid.startsWith('RDCLAK')) s += 2;

      return s;
    }
    if (item is BrowseItem) {
      // Followed-artist channels surfacing in the feed.
      if (item.browseId.isNotEmpty && artistKeys.contains(item.browseId)) {
        return 3;
      }
    }

    return 0;
  }

  final indexed = [
    for (var i = 0; i < shelves.length; i++)
      (score: shelves[i].items.fold(0, (sum, it) => sum + score(it)), index: i),
  ];
  indexed.sort((a, b) {
    final byScore = b.score.compareTo(a.score);

    return byScore != 0 ? byScore : a.index.compareTo(b.index);
  });

  return [for (final e in indexed) shelves[e.index]];
}

/// Merges locally-played tracks ahead of a server history fetch.
/// Server history lags (or stalls) behind what just played, so local
/// recents missing from it go first, then the server list; deduped,
/// capped. Pure so reload merging stays unit-testable.
List<Track> mergeLocalRecents(
  List<Track> server,
  List<Track> local, {
  int cap = 100,
}) {
  final ids = <String>{for (final t in server) t.videoId};
  final out = [
    for (final t in local)
      if (t.videoId.isNotEmpty && !ids.contains(t.videoId)) t,
    ...server,
  ];
  final seen = <String>{};

  return [
    for (final t in out)
      if (seen.add(t.videoId)) t,
  ].take(cap).toList();
}

/// Parses a shelf content element into a song or browse item.
ShelfItem? parseShelfItem(dynamic el) {
  if (el is! Map) return null;
  final twoRow = el['musicTwoRowItemRenderer'];
  if (twoRow is Map) {
    final title = runsText(nav(twoRow, const ['title', 'runs']));
    final subtitle = runsText(nav(twoRow, const ['subtitle', 'runs']));
    final thumbs = parseThumbnails(twoRow);
    final watchVideoId = str(
      nav(twoRow, const ['navigationEndpoint', 'watchEndpoint', 'videoId']),
    );
    if (watchVideoId != null) {
      final playlistId = str(
        nav(twoRow, const [
          'navigationEndpoint',
          'watchEndpoint',
          'playlistId',
        ]),
      );
      // Subtitle runs carry the real credits ("Artist • Album" with
      // linked UC/MPRE ids). The shared row builder parses them like
      // list rows; a plain subtitle still falls back to its leading
      // segment, and a card never infers an album from unlinked text.
      final subtitleRuns = nav(twoRow, const ['subtitle', 'runs']);
      final runs = subtitleRuns is List ? subtitleRuns : const [];
      final track = trackFromRow(
        videoId: watchVideoId,
        title: title.isEmpty ? subtitle : title,
        creditColumns: [runs],
        thumbnails: thumbs,
        playlistId: playlistId,
        explicit: parseExplicit(twoRow),
        detectViews: false,
        detectDuration: false,
        inferAlbumFromPlain: false,
        firstAlbumWins: true,
        fillArtistId: false,
      );
      if (track != null) return ShelfItem.song(track);
    }
    final endpoint = nav(twoRow, const [
      'navigationEndpoint',
      'browseEndpoint',
    ]);
    final browseId = str(nav(endpoint, const ['browseId']));
    if (browseId != null) {
      return ShelfItem.browse(
        title: title,
        subtitle: subtitle,
        browseId: browseId,
        thumbnails: thumbs,
        kind: detectReleaseKind(subtitle),
        browseParams: str(nav(endpoint, const ['params'])),
      );
    }

    return null;
  }
  final li = el['musicResponsiveListItemRenderer'];
  if (li != null) {
    final t = parseListItem(li);
    if (t != null) return ShelfItem.song(t);
  }

  return null;
}

dynamic _browseEndpointFromRuns(dynamic runs) {
  if (runs is! List) return null;
  for (final run in runs) {
    final ep = nav(run, const ['navigationEndpoint', 'browseEndpoint']);
    if (ep != null) return ep;
  }

  return null;
}

dynamic _albumEndpointFromRuns(dynamic runs) {
  if (runs is! List) return null;
  for (final run in runs) {
    final ep = nav(run, const ['navigationEndpoint', 'browseEndpoint']);
    final id = str(nav(ep, const ['browseId']));
    if (id != null && id.startsWith('MPRE')) return ep;
  }

  return null;
}

String? _browseIdFromRuns(dynamic runs) =>
    str(nav(_browseEndpointFromRuns(runs), const ['browseId']));

String? _browseParamsFromRuns(dynamic runs) =>
    str(nav(_browseEndpointFromRuns(runs), const ['params']));

String? _artistBrowseId(dynamic runs) {
  final id = _browseIdFromRuns(runs);

  return (id != null && id.startsWith('UC')) ? id : null;
}

/// Adds an artist entry from a shelf title run when it links to a channel.
void addArtistSearchResult(
  Map<String, List<ShelfItem>> out,
  dynamic shelf,
  String title,
  dynamic titleRuns,
) {
  final genericTitle =
      title.isEmpty ||
      title.toLowerCase() == 'top result' ||
      title.toLowerCase() == 'results' ||
      title.toLowerCase() == 'artist';
  if (genericTitle) return;
  final browseId = _artistBrowseId(titleRuns);
  if (browseId == null || !browseId.startsWith('UC')) return;
  final artists = out.putIfAbsent('Artists', () => []);
  final exists = artists.any(
    (it) => it is BrowseItem && it.browseId == browseId,
  );
  if (!exists) {
    artists.add(
      ShelfItem.browse(
        title: title,
        subtitle: 'Artist',
        browseId: browseId,
        thumbnails: parseThumbnails(nav(shelf, const ['thumbnail'])),
        browseParams: _browseParamsFromRuns(titleRuns),
      ),
    );
  }
}

/// Adds an album entry from a card header when it links to a release.
void addAlbumSearchResult(
  Map<String, List<ShelfItem>> out,
  dynamic shelf,
  String title,
  dynamic titleRuns,
) {
  if (title.isEmpty) return;
  var endpoint = _albumEndpointFromRuns(titleRuns);
  if (endpoint == null) {
    final tap = nav(shelf, const ['onTap', 'browseEndpoint']);
    final id = str(nav(tap, const ['browseId']));
    if (id != null && id.startsWith('MPRE')) endpoint = tap;
  }
  if (endpoint == null) return;
  final browseId = str(nav(endpoint, const ['browseId']));
  if (browseId == null) return;
  final subtitle = runsText(nav(shelf, const ['subtitle', 'runs']));
  final releases = out.putIfAbsent('Albums', () => []);
  final exists = releases.any(
    (it) => it is BrowseItem && it.browseId == browseId,
  );
  if (!exists) {
    releases.add(
      ShelfItem.browse(
        title: title,
        subtitle: subtitle,
        browseId: browseId,
        thumbnails: parseThumbnails(nav(shelf, const ['thumbnail'])),
        kind: detectReleaseKind(subtitle),
        browseParams: str(nav(endpoint, const ['params'])),
      ),
    );
  }
}

/// Parses a list row into a browse entry, or null when it has no browse id.
BrowseItem? parseBrowseItem(dynamic li) {
  final cols = _listItemColumns(li);
  if (cols.isEmpty) return null;
  final title = runsText(cols[0]);
  // Prefer the item-level endpoint: rows embed related entities' ids in
  // their runs (e.g. album rows carry the artist's UC id).
  final itemEndpoint = nav(li, const ['navigationEndpoint', 'browseEndpoint']);
  String? browseId = str(nav(itemEndpoint, const ['browseId']));
  String? browseParams = str(nav(itemEndpoint, const ['params']));
  if (browseId == null) {
    outer:
    for (final col in cols) {
      for (final run in col) {
        final endpoint = nav(run, const [
          'navigationEndpoint',
          'browseEndpoint',
        ]);
        browseId = str(nav(endpoint, const ['browseId']));
        browseParams = str(nav(endpoint, const ['params']));
        if (browseId != null) break outer;
      }
    }
  }
  if (browseId == null) return null;
  final subtitle = cols.skip(1).map(runsText).join(' ');

  return BrowseItem(
    title: title,
    subtitle: subtitle,
    browseId: browseId,
    thumbnails: parseThumbnails(li),
    kind: detectReleaseKind(subtitle),
    browseParams: browseParams,
  );
}

/// Whether a search list row links to a video rather than an audio-only track.
bool isSearchRowVideo(dynamic li) => _rowPlaysVideo(li);

/// Whether a search list row is explicitly typed as an audio-only track (ATV).
bool isSearchRowAudio(dynamic li) {
  for (final watch in _rowWatchEndpoints(li)) {
    final type = str(
      nav(watch, const [
        'watchEndpointMusicSupportedConfigs',
        'watchEndpointMusicConfig',
        'musicVideoType',
      ]),
    );
    if (type != null && type.isNotEmpty) return type == audioTrackVideoType;
  }

  return false;
}

/// Whether a search top-result card (`musicCardShelfRenderer`) links to a video
/// rather than an audio-only recording.
bool isSearchCardVideo(dynamic card) {
  if (card is! Map) return false;
  final type = str(
    nav(card, const [
      'onTap',
      'watchEndpoint',
      'watchEndpointMusicSupportedConfigs',
      'watchEndpointMusicConfig',
      'musicVideoType',
    ]),
  );
  if (type != null && type.isNotEmpty) return type != audioTrackVideoType;
  final segments = splitRunsBySeparator(nav(card, const ['subtitle', 'runs']));
  final typeLabel = segments.isNotEmpty
      ? runsText(segments[0]).trim().toLowerCase()
      : '';

  return typeLabel == 'video' || typeLabel == 'music video';
}

/// Whether a search top-result card (`musicCardShelfRenderer`) is explicitly
/// typed as an audio-only track (ATV).
bool isSearchCardAudio(dynamic card) {
  if (card is! Map) return false;
  final type = str(
    nav(card, const [
      'onTap',
      'watchEndpoint',
      'watchEndpointMusicSupportedConfigs',
      'watchEndpointMusicConfig',
      'musicVideoType',
    ]),
  );

  return type == audioTrackVideoType;
}

/// Merges one search-result shelf into the categorized output map.
///
/// When [videoIds] or [audioIds] are supplied, each parsed song row is
/// classified by its shelf title ("Videos" vs "Songs") and `musicVideoType`
/// (`MUSIC_VIDEO_TYPE_ATV` vs `OMV`/`UGC`) so search can always prefer
/// audio-only releases over music videos.
void parseSearchShelf(
  Map<dynamic, dynamic> obj,
  Map<String, List<ShelfItem>> out, {
  Set<String>? videoIds,
  Set<String>? audioIds,
}) {
  final shelf = obj['musicShelfRenderer'];
  if (shelf is Map) {
    final titleRuns = nav(shelf, const ['title', 'runs']);
    var title = runsText(titleRuns);
    if (title.isEmpty) title = 'Results';
    final lowerTitle = title.toLowerCase();
    final isVideoShelf = lowerTitle == 'videos';
    final isSongShelf = lowerTitle == 'songs';
    addArtistSearchResult(out, shelf, title, titleRuns);
    final contents = nav(shelf, const ['contents']);
    final items = <ShelfItem>[];
    if (contents is List) {
      for (final it in contents) {
        final li = nav(it, const ['musicResponsiveListItemRenderer']);
        if (li == null) continue;
        final song = parseListItem(li);
        if (song != null) {
          if (isVideoShelf || _rowPlaysVideo(li)) {
            videoIds?.add(song.videoId);
          } else if (isSongShelf || isSearchRowAudio(li)) {
            audioIds?.add(song.videoId);
          }
          items.add(ShelfItem.song(song));
        } else {
          final b = parseBrowseItem(li);
          if (b != null) items.add(b);
        }
      }
    }
    if (items.isNotEmpty) {
      out.putIfAbsent(title, () => []).addAll(items);
    }
    // Surface any artist channel (browseId UC*) as an Artists entry too,
    // so an artist match shows in the main results instead of only
    // behind the Artists chip.
    _surfaceArtists(out, items);
  }
  final card = obj['musicCardShelfRenderer'];
  if (card is Map) {
    final titleRuns = nav(card, const ['title', 'runs']);
    final rawItems = <ShelfItem>[];
    final contents = nav(card, const ['contents']);
    if (contents is List) {
      for (final it in contents) {
        final li = nav(it, const ['musicResponsiveListItemRenderer']);
        if (li == null) continue;
        final song = parseListItem(li);
        if (song != null) {
          if (_rowPlaysVideo(li)) {
            videoIds?.add(song.videoId);
          } else if (isSearchRowAudio(li)) {
            audioIds?.add(song.videoId);
          }
          rawItems.add(ShelfItem.song(song));
        } else {
          final b = parseBrowseItem(li);
          if (b != null) rawItems.add(b);
        }
      }
    }
    var title = runsText(titleRuns);
    if (title.isEmpty) title = 'Top result';
    addArtistSearchResult(out, card, title, titleRuns);
    // Top-result cards often omit the artist on every row (the card itself
    // *is* the artist). Backfill from the card title, except for generic
    // headers.
    final generic =
        title.toLowerCase() == 'top result' || title.toLowerCase() == 'results';
    final items = (!generic)
        ? rawItems.map((item) {
            if (item is SongItem && item.track.artists.isEmpty) {
              return ShelfItem.song(
                item.track.copyWith(artists: [ArtistRef(title)]),
              );
            }

            return item;
          }).toList()
        : rawItems;
    if (items.isNotEmpty) {
      // The top-result card is the closest match: surface it under a
      // dedicated "Exact Match" section so it stands apart from the
      // category shelves below.
      out.putIfAbsent('Exact Match', () => []).addAll(items);
    }
    _surfaceArtists(out, items);
    // Exact-match cards sometimes carry no rows at all, just the entity
    // header. Surface a linked album the same way so exact album searches
    // never come back empty.
    if (!generic) {
      addAlbumSearchResult(out, card, title, titleRuns);
      // If the card itself links to an artist channel, surface it too.
      final browseId = _artistBrowseId(titleRuns);
      if (browseId != null) {
        final artists = out.putIfAbsent('Artists', () => []);
        if (!artists.any((a) => a is BrowseItem && a.browseId == browseId)) {
          artists.add(
            ShelfItem.browse(
              title: title,
              subtitle: 'Artist',
              browseId: browseId,
              thumbnails: parseThumbnails(nav(card, const ['thumbnail'])),
              browseParams: _browseParamsFromRuns(titleRuns),
            ),
          );
        }
      }
    }
  }
}

/// Splits text runs into segments at the " • " separator runs — the
/// same splitBySeparator Metrolist/InnerTune apply to card subtitles,
/// which read "Song • Artist • Album • 3:45".
List<List<dynamic>> splitRunsBySeparator(dynamic runs) {
  if (runs is! List) return const [];
  final segments = <List<dynamic>>[];
  var current = <dynamic>[];
  for (final run in runs) {
    final text = run is Map ? str(run['text']) : null;
    if (text != null && text.trim() == '•') {
      segments.add(current);
      current = <dynamic>[];
    } else {
      current.add(run);
    }
  }
  segments.add(current);

  return segments;
}

/// Parses a search `musicCardShelfRenderer` — the "Top result" card —
/// into the single entity it stands for, the way Metrolist's
/// `fromMusicCardShelfRenderer` does: the entity comes from the card's
/// own `onTap` endpoint (watch → song, browse → artist/album/playlist),
/// the subtitle runs carry type • artists • album • duration, and the
/// card-level thumbnail is its art.
ShelfItem? parseSearchCardShelf(dynamic card) {
  if (card is! Map) return null;
  // The card title lives in its header; some variants repeat it at the
  // top level, so fall back to that.
  final headerTitle = nav(card, const [
    'header',
    'musicCardShelfHeaderBasicRenderer',
    'title',
    'runs',
  ]);
  final topTitle = nav(card, const ['title', 'runs']);
  final title = runsText(
    headerTitle is List && headerTitle.isNotEmpty
        ? headerTitle
        : (topTitle is List ? topTitle : null),
  );
  if (title.isEmpty) return null;
  final segments = splitRunsBySeparator(nav(card, const ['subtitle', 'runs']));
  final typeLabel = segments.isNotEmpty ? runsText(segments[0]) : '';
  final thumbNode = nav(card, const ['thumbnail']);
  final thumbnails = parseThumbnails(thumbNode ?? card);

  final onTap = nav(card, const ['onTap']);
  // Song card: the card itself links to a watch endpoint.
  final videoId = str(nav(onTap, const ['watchEndpoint', 'videoId']));
  if (videoId != null && videoId.isNotEmpty) {
    // Artists sit in the second subtitle segment; the linked names are
    // the runs at even indices ("oddElements" in Metrolist's port, which
    // despite the name filters index % 2 == 0 — names alternate with
    // ", " runs inside a segment).
    final artists = <ArtistRef>[];
    if (segments.length > 1) {
      final seg = segments[1];
      for (var i = 0; i < seg.length; i += 2) {
        final name = str(nav(seg[i], const ['text']));
        if (name == null || name.isEmpty) continue;
        artists.add(ArtistRef(name, browseId: _browseIdFromRuns([seg[i]])));
      }
    }
    // Album is the third segment's first run that links to a release.
    AlbumRef? album;
    if (segments.length > 2) {
      for (final run in segments[2]) {
        final id = _browseIdFromRuns([run]);
        final name = str(nav(run, const ['text']));
        if (id != null && id.startsWith('MPRE') && name != null) {
          album = AlbumRef(name, browseId: id);
          break;
        }
      }
    }
    // The duration is the last subtitle segment ("3:45").
    final durationText = segments.isNotEmpty ? runsText(segments.last) : '';
    final duration = _durationRe.hasMatch(durationText)
        ? toDurationSec(durationText)
        : 0;
    final explicitBadges = nav(card, const ['subtitleBadges']);
    var explicit = false;
    if (explicitBadges is List) {
      for (final b in explicitBadges) {
        if (str(
              nav(b, const ['musicInlineBadgeRenderer', 'icon', 'iconType']),
            ) ==
            'MUSIC_EXPLICIT_BADGE') {
          explicit = true;
          break;
        }
      }
    }

    return ShelfItem.song(
      Track(
        videoId: videoId,
        title: title,
        artists: artists,
        album: album,
        durationSec: duration,
        thumbnails: thumbnails,
        explicit: explicit,
      ),
    );
  }
  // Browse card: artist, album or playlist, decided by the browse id.
  final browseId = str(nav(onTap, const ['browseEndpoint', 'browseId']));
  if (browseId == null || browseId.isEmpty) return null;

  return ShelfItem.browse(
    title: title,
    subtitle: typeLabel.isNotEmpty
        ? typeLabel
        : runsText(nav(card, const ['subtitle', 'runs'])),
    browseId: browseId,
    thumbnails: thumbnails,
    kind: detectReleaseKind(typeLabel),
    browseParams: str(nav(onTap, const ['browseEndpoint', 'params'])),
  );
}

/// Ranks song search results against the raw `query`, best match first.
///
/// YouTube answers "title + artist" queries (e.g. "kid again ivycomb")
/// with the right recording buried among partial title matches, so a
/// full-string title comparison alone never fires there. Each song
/// scores on token overlap between the query and its title/artists:
///
/// * the whole query names the title exactly (previous behavior kept),
/// * the query contains the full title as a phrase ("kid again" inside
///   "kid again ivycomb"),
/// * every title word appears in the query (word-order free),
/// * per-word title overlap, artist word overlap, and the dominant
///   (top-result/artist-section) artist recording.
///
/// Exact full-query title matches still outscore everything; ties keep
/// YouTube's order (stable sort), so plain single-word queries behave
/// exactly as before.
/// Multipliers behind the abbreviated view counts YouTube writes: "1.2M"
/// is 1.2 times [_viewsMillions]. Doubles, like the parsed count they
/// scale, so the product stays exact enough to round.
const double _viewsMillions = 1e6;
const double _viewsBillions = 1e9;

/// Base of the logarithm the bonus is measured on; each decade of views is
/// then worth [_viewsPointsPerDecade] points.
const _viewsLogBase = 10;
const _viewsPointsPerDecade = 10;

/// Ceiling of the bonus: about a billion views, past which every recording
/// is equally canonical as far as a search result is concerned.
const _maxViewsBonus = 90;

/// Log-scaled popularity bonus from a YouTube view-count string such as
/// "1,234,567 views", "1.2M views", "1.2B views". Returns 0 when the
/// count is missing or unparseable, so unknown popularity never outranks
/// a known one by accident; the bonus is capped so it can break ties
/// between equally-titled recordings but cannot override a real text
/// match advantage.
int _viewsBonus(String views) {
  if (views.isEmpty) return 0;
  final m = _viewsCountRe.firstMatch(views.trim());
  if (m == null) return 0;
  final suffix = (m.group(2) ?? '').toUpperCase();
  final raw = m.group(1) ?? '';
  // YouTube writes view counts with the viewer's grouping separator, so
  // German shows "1.234.567" and English "1,234,567". An abbreviated
  // count is the only case with a fractional part ("4.5K", "4,5 M"),
  // which is what makes the reading unambiguous.
  final numStr = suffix.isEmpty
      ? raw.replaceAll(_groupingSeparatorRe, '')
      : raw.replaceAll(',', '.');
  final value = double.tryParse(numStr);
  if (value == null || value <= 0) return 0;
  final mult = switch (suffix) {
    'K' => 1e3,
    'M' => _viewsMillions,
    'B' => _viewsBillions,
    _ => 1.0,
  };
  final total = value * mult;
  // log10 of 1B = 9; scale to ~0..90 so a 1B-view original beats a
  // 10k-view cover (~40) by ~50 points, within the tie-break range.
  final logValue = (total <= 0) ? 0.0 : (log(total) / log(_viewsLogBase));
  final scaled = (logValue * _viewsPointsPerDecade).round();

  return scaled.clamp(0, _maxViewsBonus);
}

/// Search ranking weights: a whole-query title match outranks a title
/// found inside the query, which outranks a per-word overlap, and an
/// artist credit on the row is worth more when that artist is the one the
/// top result named.
const _exactTitlePoints = 400;
const _titlePhrasePoints = 200;
const _artistOverlapPoints = 50;
const _dominantArtistPoints = 25;

/// Bonus for audio-only releases over music videos (`OMV`/`UGC`), larger than
/// the maximum view-count tie-break so official audio always outranks a
/// higher-viewed video upload of the same song.
const _audioOnlyPoints = 300;

/// Orders a search's song results by how well each matches `query`: audio-only
/// preference, word hits in the title and the artists, an exact title, a
/// dominant artist, then the view count. Ties keep the order YouTube sent.
List<SongItem> rankSearchSongs(
  Iterable<SongItem> songs,
  String query, {
  Set<String> dominantIds = const {},
  Set<String> dominantNames = const {},
  Set<String> videoIds = const {},
}) {
  final queryCanon = canonicalMetadata(query);
  if (queryCanon.isEmpty) return songs.toList();
  final queryTokens = queryCanon.split(' ').where((t) => t.isNotEmpty).toSet();

  bool isDominant(SongItem s) => s.track.artists.any((artist) {
    final key = canonicalMetadata(artist.name);
    final browseId = artist.browseId;

    return (browseId != null &&
            browseId.isNotEmpty &&
            dominantIds.contains(browseId)) ||
        (key.isNotEmpty && dominantNames.contains(key));
  });

  int score(SongItem s) {
    final titleCanon = canonicalMetadata(s.track.title);
    if (titleCanon.isEmpty) return 0;
    final titleTokens = titleCanon
        .split(' ')
        .where((t) => t.isNotEmpty)
        .toSet();
    final artistTokens = s.track.artists
        .expand((a) => canonicalMetadata(a.name).split(' '))
        .where((t) => t.isNotEmpty)
        .toSet();
    final titleHits = titleTokens.where(queryTokens.contains).length;
    final artistHits = artistTokens.where(queryTokens.contains).length;
    var points = titleHits + artistHits;
    if (!videoIds.contains(s.track.videoId)) points += _audioOnlyPoints;
    if (titleCanon == queryCanon) points += _exactTitlePoints;
    if (queryCanon.contains(titleCanon)) points += _titlePhrasePoints;
    if (titleTokens.every(queryTokens.contains)) points += 100;
    if (artistHits > 0) points += _artistOverlapPoints;
    if (isDominant(s)) points += _dominantArtistPoints;

    // Popularity: YouTube's view count is the only signal we have for
    // "which recording of this title is the canonical one" (e.g.
    // "Godzilla" → Eminem). Add a log-scaled bonus so a 1B-view
    // original outranks a 10k-view cover when text match is equal.
    return points + _viewsBonus(s.track.views);
  }

  // Score once per song: the comparator used to recompute both sides on
  // every comparison (~2·n·log n score calls) instead of n.
  final source = songs.toList();
  final ranked = [
    for (var i = 0; i < source.length; i++)
      (song: source[i], points: score(source[i]), index: i),
  ];
  ranked.sort((a, b) {
    final byScore = b.points.compareTo(a.points);
    if (byScore != 0) return byScore;

    // Ties keep YouTube's order: [List.sort] is not stable, so the source
    // index is the tie-break rather than the sort's own discretion.
    return a.index.compareTo(b.index);
  });

  return [for (final entry in ranked) entry.song];
}

/// Builds an album detail from a `browse` response, or null when the header
/// or shelf is missing. Track rows are backfilled from the header.
///
/// A release YouTube models as a playlist-shaped page carries its rows in a
/// `musicPlaylistShelfRenderer` instead: without that fallback those albums
/// parsed as an empty track list.
AlbumDetail? buildAlbum(
  dynamic res,
  String browseId, {
  Map<String, String> audioIds = const {},
}) {
  final header =
      findFirst(res, 'musicDetailHeaderRenderer') ??
      findFirst(res, 'musicResponsiveHeaderRenderer');
  if (header is! Map) return null;
  final shelf = _albumShelf(res);
  if (shelf is! Map) return null;
  final albumTitle = runsText(nav(header, const ['title', 'runs']));
  final subtitle = runsText(nav(header, const ['subtitle', 'runs']));
  var description = runsText(nav(header, const ['description', 'runs']));
  // A description that only repeats the subtitle is noise, and `kind`
  // already has the subtitle as its fallback.
  if (description == subtitle) description = '';
  final headerThumbs = parseThumbnails(header);
  final headerArtist = _headerArtist(header);
  final kind = detectReleaseKind(subtitle) ?? detectReleaseKind(description);
  final year = detectReleaseYear(subtitle);
  final tracks = <Track>[];
  for (final li in _shelfRows(shelf)) {
    final parsed = parseListItem(li);
    if (parsed == null) continue;
    // The running time of a release row lives in its fixed column, not
    // in the credits [parseListItem] walks: without this every album row
    // showed no length and the header had no total runtime.
    final rowDuration = parseRowDuration(li);
    // Only linked header artists backfill track rows: stamping an
    // unlinked credit (e.g. Various Artists) would poison artist-based
    // matching downstream.
    final linkedHeader = headerArtist?.browseId != null ? headerArtist : null;
    // Header metadata fills only what the row lacks: thumbnails, a
    // linked artist, the album reference, and a missing year.
    var track = mergeTrack(
      parsed,
      Track(
        videoId: parsed.videoId,
        title: '',
        artists: linkedHeader != null ? [linkedHeader] : const [],
        album: albumTitle.isNotEmpty
            ? AlbumRef(albumTitle, browseId: browseId, kind: kind, year: year)
            : null,
        thumbnails: headerThumbs,
      ),
      const TrackMerge(
        artists: ArtistMerge.fillMissing,
        album: AlbumMerge.fillMissing,
        title: TitleMerge.keepCurrent,
        thumbnails: ThumbnailMerge.fillMissing,
        duration: false,
        explicit: false,
      ),
    );
    if (parsed.artists.isEmpty && linkedHeader != null) {
      track = track.copyWith(artistId: () => linkedHeader.browseId);
    }
    if (rowDuration > 0) {
      track = track.copyWith(durationSec: rowDuration);
    }
    // The page lists a track as whichever upload YouTube holds for it — a
    // music video for most releases — while the release playlist holds the
    // song for the same slot. Playing the page's id was playing the video.
    final audioId = audioIds[_rowSlotId(li)];
    if (audioId != null && _rowPlaysVideo(li)) {
      track = track.copyWith(videoId: audioId);
    }
    tracks.add(track);
  }

  return AlbumDetail(
    title: albumTitle,
    subtitle: subtitle,
    description: description,
    thumbnails: headerThumbs,
    tracks: tracks,
    kind: kind,
    year: year,
    artist: headerArtist,
  );
}

/// The music-video type YouTube stamps on a playable item that is the
/// release's own audio track rather than a video of it.
const String audioTrackVideoType = 'MUSIC_VIDEO_TYPE_ATV';

/// The prefix of the playlist a release owns (`OLAK5uy_…`), which lists the
/// release's audio tracks.
const String _releasePlaylistPrefix = 'OLAK5uy_';

/// The renderer listing an album page's tracks.
dynamic _albumShelf(dynamic res) =>
    findFirst(res, 'musicShelfRenderer') ??
    findFirst(res, 'musicPlaylistShelfRenderer');

/// The track rows of a release shelf.
List<dynamic> _shelfRows(dynamic shelf) {
  final contents = nav(shelf, const ['contents']);
  if (contents is! List) return const [];
  final out = <dynamic>[];
  for (final it in contents) {
    final li = nav(it, const ['musicResponsiveListItemRenderer']);
    if (li != null) out.add(li);
  }

  return out;
}

/// The track rows an album page lists.
List<dynamic> _albumRows(dynamic res) => _shelfRows(_albumShelf(res));

/// The watch endpoints a list row plays through: the title's own link, then
/// the row's, then the thumbnail's play button — whichever its shape carries.
List<dynamic> _rowWatchEndpoints(dynamic li) {
  final out = <dynamic>[];
  final titleRuns = nav(li, const [
    'flexColumns',
    0,
    'musicResponsiveListItemFlexColumnRenderer',
    'text',
    'runs',
  ]);
  if (titleRuns is List) {
    for (final run in titleRuns) {
      final watch = nav(run, const ['navigationEndpoint', 'watchEndpoint']);
      if (watch != null) out.add(watch);
    }
  }
  final row = nav(li, const ['navigationEndpoint', 'watchEndpoint']);
  if (row != null) out.add(row);
  final play = nav(li, const [
    'overlay',
    'musicItemThumbnailOverlayRenderer',
    'content',
    'musicPlayButtonRenderer',
    'playNavigationEndpoint',
    'watchEndpoint',
  ]);
  if (play != null) out.add(play);

  return out;
}

/// The slot a row fills in its release playlist, or null when it names none.
///
/// The album page and the release playlist stamp the same slot id
/// (`playlistSetVideoId`) on the same track, which is what ties them together
/// when the two name different uploads of it.
String? _rowSlotId(dynamic li) {
  for (final watch in _rowWatchEndpoints(li)) {
    final slot = str(nav(watch, const ['playlistSetVideoId']));
    if (slot != null && slot.isNotEmpty) return slot;
  }

  return null;
}

/// Whether a row links a video — a music video or an upload — instead of the
/// release's own audio track.
///
/// Only a stated type counts: a row that carries none is taken to be the track
/// it claims to be, so a response that does not type its rows is left alone.
bool _rowPlaysVideo(dynamic li) {
  for (final watch in _rowWatchEndpoints(li)) {
    final type = str(
      nav(watch, const [
        'watchEndpointMusicSupportedConfigs',
        'watchEndpointMusicConfig',
        'musicVideoType',
      ]),
    );
    if (type != null && type.isNotEmpty) return type != audioTrackVideoType;
  }

  return false;
}

/// Whether [res] lists any of its tracks as a video rather than as the
/// release's audio.
bool albumPlaysVideos(dynamic res) => _albumRows(res).any(_rowPlaysVideo);

/// The id of the playlist the release on [res] owns (`OLAK5uy_…`), or null
/// when the page names none.
String? albumAudioPlaylistId(dynamic res) {
  for (final li in _albumRows(res)) {
    for (final watch in _rowWatchEndpoints(li)) {
      final id = str(nav(watch, const ['playlistId']));
      if (id != null && id.startsWith(_releasePlaylistPrefix)) return id;
    }
  }

  return null;
}

/// The audio track id of every slot a release playlist lists, keyed by slot.
///
/// The page's rows and the playlist's rows describe the same tracks: measured
/// over albums, EPs and singles, a page pointed at the official music video
/// (`MUSIC_VIDEO_TYPE_OMV`) for every track of a major release while the
/// playlist held the audio track (`MUSIC_VIDEO_TYPE_ATV`) under the same slot
/// id. Rows that are themselves videos are left out, so a release with no
/// audio delivery keeps the upload it has.
Map<String, String> albumAudioIds(dynamic res) {
  final out = <String, String>{};
  for (final li in findAll(res, 'musicResponsiveListItemRenderer')) {
    if (_rowPlaysVideo(li)) continue;
    final slot = _rowSlotId(li);
    final videoId = str(nav(li, const ['playlistItemData', 'videoId']));
    if (slot == null || videoId == null || videoId.isEmpty) continue;
    out[slot] = videoId;
  }

  return out;
}

/// Builds an artist detail from a `browse` response.
/// The browse items of an artist carousel shelf.
List<BrowseItem> _carouselItems(dynamic shelf) {
  final out = <BrowseItem>[];
  final contents = nav(shelf, const ['contents']);
  if (contents is! List) return out;
  for (final element in contents) {
    final item = nav(element, const ['musicTwoRowItemRenderer']);
    if (item == null) continue;
    final endpoint = nav(item, const ['navigationEndpoint', 'browseEndpoint']);
    final id = str(nav(endpoint, const ['browseId']));
    if (id == null) continue;
    final subtitle = runsText(nav(item, const ['subtitle', 'runs']));
    out.add(
      BrowseItem(
        title: runsText(nav(item, const ['title', 'runs'])),
        subtitle: subtitle,
        browseId: id,
        thumbnails: parseThumbnails(item),
        kind: detectReleaseKind(subtitle),
        browseParams: str(nav(endpoint, const ['params'])),
      ),
    );
  }

  return out;
}

/// The list an artist carousel belongs to, by its title and its items.
List<BrowseItem> _carouselDestination(
  String title,
  List<BrowseItem> items, {
  required List<BrowseItem> albums,
  required List<BrowseItem> singlesAndEps,
  required List<BrowseItem> relatedPlaylists,
  required List<BrowseItem> similarArtists,
}) {
  final tokens = canonicalMetadata(title)
      .split(' ')
      .where((token) => token.isNotEmpty)
      .toSet();
  if (tokens.contains('album') || tokens.contains('albums')) return albums;
  if (tokens.contains('single') ||
      tokens.contains('singles') ||
      tokens.contains('ep') ||
      tokens.contains('eps')) {
    return singlesAndEps;
  }
  if (tokens.contains('playlist') ||
      tokens.contains('playlists') ||
      tokens.contains('featured')) {
    return relatedPlaylists;
  }
  if (tokens.contains('fan') ||
      tokens.contains('fans') ||
      tokens.contains('similar')) {
    return similarArtists;
  }
  if (items.any((item) => item.browseId.startsWith('UC'))) {
    return similarArtists;
  }
  if (items.any((item) => item.browseId.startsWith('VL'))) {
    return relatedPlaylists;
  }

  return albums;
}

/// The browse items of a list, without repeated ids.
List<BrowseItem> _distinctById(List<BrowseItem> items) {
  final seen = <String>{};

  return items.where((item) => seen.add(item.browseId)).toList();
}

/// The artist page parsed out of a browse response: header, top songs and
/// shelves. Null when the response carries no artist header.
ArtistDetail? buildArtist(dynamic res) {
  final header =
      findFirst(res, 'musicImmersiveHeaderRenderer') ??
      findFirst(res, 'musicVisualHeaderRenderer');
  if (header is! Map) return null;
  // The header's subscribe button carries the count: `subscribeButtonRenderer`
  // in current responses (`longSubscriberCountText` words it "1.24M
  // subscribers", `subscriberCountText` only "1.24M"), and the older
  // `subscriptionButtonRenderer` in some. Without one of them there is no
  // count to show.
  final subscribeButton =
      findFirst(res, 'subscribeButtonRenderer') ??
      findFirst(res, 'subscriptionButtonRenderer');
  var subscribers = runsText(
    nav(subscribeButton, const ['longSubscriberCountText', 'runs']),
  );
  var subscriberCount = runsText(
    nav(subscribeButton, const ['subscriberCountText', 'runs']),
  );
  if (subscribers.isEmpty) {
    subscribers = runsText(nav(subscribeButton, const ['text', 'runs']));
  }
  if (subscribers.isEmpty) {
    subscribers = runsText(
      nav(subscribeButton, const ['longBylineText', 'runs']),
    );
  }
  // The short form is what fits in the button; a page that only words the
  // long one still gets its leading number-and-unit token.
  if (subscriberCount.isEmpty) {
    subscriberCount = subscribers.split(' ').first;
  }
  // And the name line falls back the other way when only the short form
  // came.
  if (subscribers.isEmpty) subscribers = subscriberCount;
  // Prefer the shelf titled "top songs" (in any locale the word
  // "songs"/"tracks" appears), but fall back to the first shelf whose
  // contents actually parse as tracks — the title match alone misses
  // localized pages ("Canciones principales", "Top-Titel", ...).
  Map<dynamic, dynamic>? topShelf;
  for (final s in findAll(res, 'musicShelfRenderer')) {
    if (s is! Map) continue;
    final title = runsText(nav(s, const ['title', 'runs'])).toLowerCase();
    if (title.contains('song') ||
        title.contains('track') ||
        title.contains('titel') ||
        title.contains('cancion') ||
        title.contains('titre')) {
      topShelf = s;
      break;
    }
  }
  final topSongs = <Track>[];
  // If the titled shelf yielded nothing parseable, try every shelf and
  // keep the first one that produces tracks.
  final List<Map<dynamic, dynamic>> shelvesToTry = [];
  if (topShelf is Map) shelvesToTry.add(topShelf);
  for (final s in findAll(res, 'musicShelfRenderer')) {
    if (s is Map && s != topShelf) shelvesToTry.add(s);
  }
  for (final shelf in shelvesToTry) {
    final contents = nav(shelf, const ['contents']);
    if (contents is! List) continue;
    final parsed = <Track>[];
    for (final it in contents) {
      final li = nav(it, const ['musicResponsiveListItemRenderer']);
      if (li == null) continue;
      final t = parseListItem(li);
      if (t == null) continue;
      final duration = parseRowDuration(li);
      parsed.add(duration > 0 ? t.copyWith(durationSec: duration) : t);
    }
    if (parsed.isNotEmpty) {
      topSongs.addAll(parsed);
      topShelf = shelf;
      break;
    }
  }
  // Resolve the songs playlist id from whichever shelf we used.
  final songsEndpoint = nav(topShelf, const [
    'bottomEndpoint',
    'browseEndpoint',
  ]);
  final titleEndpoint = nav(topShelf, const ['title', 'runs']);
  final songsPlaylistId =
      str(nav(songsEndpoint, const ['browseId'])) ??
      _browseIdFromRuns(titleEndpoint);
  final songsPlaylistParams =
      str(nav(songsEndpoint, const ['params'])) ??
      _browseParamsFromRuns(titleEndpoint);
  final albums = <BrowseItem>[];
  final singlesAndEps = <BrowseItem>[];
  final relatedPlaylists = <BrowseItem>[];
  final similarArtists = <BrowseItem>[];

  for (final shelf in findAll(res, 'musicCarouselShelfRenderer')) {
    final title = runsText(
      nav(shelf, const [
        'header',
        'musicCarouselShelfBasicHeaderRenderer',
        'title',
        'runs',
      ]),
    );
    final items = _carouselItems(shelf);
    if (items.isEmpty) continue;
    _carouselDestination(
      title,
      items,
      albums: albums,
      singlesAndEps: singlesAndEps,
      relatedPlaylists: relatedPlaylists,
      similarArtists: similarArtists,
    ).addAll(items);
  }

  return ArtistDetail(
    name: runsText(nav(header, const ['title', 'runs'])),
    description: runsText(nav(header, const ['description', 'runs'])),
    thumbnails: parseThumbnails(header),
    topSongs: topSongs,
    albums: _distinctById(albums),
    singlesAndEps: _distinctById(singlesAndEps),
    relatedPlaylists: _distinctById(relatedPlaylists),
    similarArtists: _distinctById(similarArtists),
    songsPlaylistId: songsPlaylistId,
    songsPlaylistParams: songsPlaylistParams,
    subscribers: subscribers,
    subscriberCount: subscriberCount,
  );
}

/// The playlist page's header, plus the editable-header renderer it came
/// from (which decides whether the playlist can be edited).
({dynamic header, dynamic editable}) _playlistHeader(dynamic res) {
  final editable = findFirst(res, 'musicEditablePlaylistDetailHeaderRenderer');
  final editableHeader = editable is Map
      ? nav(editable, const ['header'])
      : null;
  final header =
      findFirst(editableHeader, 'musicResponsiveHeaderRenderer') ??
      findFirst(editableHeader, 'musicDetailHeaderRenderer') ??
      findFirst(res, 'musicResponsiveHeaderRenderer') ??
      findFirst(res, 'musicDetailHeaderRenderer') ??
      findFirst(res, 'musicHeaderRenderer') ??
      editable;

  return (header: header, editable: editable);
}

/// The artist ref a detail header carries: a linked channel first, then
/// a plain-text credit.
ArtistRef? _headerArtist(dynamic header) {
  final runs = [
    nav(header, const ['subtitle', 'runs']),
    nav(header, const ['straplineTextOne', 'runs']),
    nav(header, const ['straplineTextTwo', 'runs']),
    nav(header, const ['secondSubtitle', 'runs']),
  ];

  return channelRefFromRuns(runs) ?? plainRefFromRuns(runs);
}

/// Builds a playlist detail from a `browse` response, or null when the
/// track shelf is missing.
PlaylistDetail? buildPlaylist(dynamic res) {
  final page = _playlistHeader(res);
  final header = page.header;
  final shelf =
      findFirst(res, 'musicPlaylistShelfRenderer') ??
      findFirst(res, 'musicShelfRenderer');
  if (shelf is! Map) return null;
  final tracks = <Track>[];
  final contents = nav(shelf, const ['contents']);
  if (contents is List) {
    for (final it in contents) {
      final li = nav(it, const ['musicResponsiveListItemRenderer']);
      if (li == null) continue;
      final t = parseListItem(li);
      if (t != null) {
        // Playlist rows keep the running time in the fixed columns.
        final duration = parseRowDuration(li);
        tracks.add(duration > 0 ? t.copyWith(durationSec: duration) : t);
      }
    }
  }
  final micro = nav(res, const ['microformat', 'microformatDataRenderer']);
  var title = '';
  if (header is Map) {
    title = runsText(nav(header, const ['title', 'runs']));
    if (title.isEmpty) {
      title = runsText(
        nav(header, const [
          'header',
          'musicDetailHeaderTitleRenderer',
          'title',
          'runs',
        ]),
      );
    }
  }
  if (title.isEmpty) title = str(nav(micro, const ['title'])) ?? '';
  var subtitle = '';
  if (header is Map) {
    subtitle = runsText(nav(header, const ['subtitle', 'runs']));
  }
  if (subtitle.isEmpty) {
    subtitle = str(nav(micro, const ['description'])) ?? '';
  }
  var thumbnails = header is Map ? parseThumbnails(header) : <Thumbnail>[];
  if (thumbnails.isEmpty) {
    thumbnails = parseThumbnails(
      nav(res, const ['background', 'musicThumbnailRenderer']),
    );
  }
  if (thumbnails.isEmpty) {
    thumbnails = parseThumbnails(nav(micro, const ['thumbnail']));
  }
  if (thumbnails.isEmpty) {
    thumbnails = parseThumbnails(micro);
  }
  if (thumbnails.isEmpty && tracks.isNotEmpty) {
    thumbnails = tracks.first.thumbnails;
  }
  final author = header is Map ? _headerArtist(header) : null;

  return PlaylistDetail(
    title: title,
    subtitle: subtitle,
    thumbnails: thumbnails,
    tracks: tracks,
    author: author,
    editable: page.editable is Map,
  );
}

/// First non-empty artwork from the playlist header/background/microformat,
/// trying the PL/VL id variants is the caller's job.
List<Thumbnail> playlistArtworkThumbs(dynamic res) {
  final header = _playlistHeader(res).header;
  var thumbs = header is Map ? parseThumbnails(header) : <Thumbnail>[];
  if (thumbs.isEmpty) {
    thumbs = parseThumbnails(
      nav(res, const ['background', 'musicThumbnailRenderer']),
    );
  }
  if (thumbs.isEmpty) {
    thumbs = parseThumbnails(
      nav(res, const ['microformat', 'microformatDataRenderer', 'thumbnail']),
    );
  }
  if (thumbs.isEmpty) {
    thumbs = parseThumbnails(
      nav(res, const ['microformat', 'microformatDataRenderer']),
    );
  }
  if (thumbs.isEmpty) {
    final shelf =
        findFirst(res, 'musicPlaylistShelfRenderer') ??
        findFirst(res, 'musicShelfRenderer');
    final contents = nav(shelf, const ['contents']);
    if (contents is List && contents.isNotEmpty) {
      final firstItem = nav(contents.first, const [
        'musicResponsiveListItemRenderer',
      ]);
      if (firstItem != null) {
        thumbs = parseThumbnails(firstItem);
      }
    }
  }

  return thumbs;
}

/// The panel entries of a `next` response's queue, in order.
List<dynamic> _panelEntries(dynamic res) {
  final tabs = nav(res, const [
    'contents',
    'singleColumnMusicWatchNextResultsRenderer',
    'tabbedRenderer',
    'watchNextTabbedResultsRenderer',
    'tabs',
  ]);
  if (tabs is! List || tabs.isEmpty) return const [];
  final panels = nav(tabs.first, const [
    'tabRenderer',
    'content',
    'musicQueueRenderer',
    'content',
    'playlistPanelRenderer',
    'contents',
  ]);

  return panels is List ? panels : const [];
}

/// Watch-next panel tracks from a `next` response.
List<Track> panelsOf(dynamic res) {
  final out = <Track>[];
  for (final p in _panelEntries(res)) {
    final t = parsePanelVideo(nav(p, const ['playlistPanelVideoRenderer']));
    if (t != null) out.add(t);
  }

  return out;
}

/// The watch-next panel entry for [videoId], parsed on its own: the queue
/// holds hundreds of rows and enrichment wants one of them.
Track? panelFor(dynamic res, String videoId) {
  for (final p in _panelEntries(res)) {
    final node = nav(p, const ['playlistPanelVideoRenderer']);
    final id = str(
      nav(node, const ['navigationEndpoint', 'watchEndpoint', 'videoId']),
    );
    if (id != videoId) continue;

    return parsePanelVideo(node);
  }

  return null;
}

/// Visits every `musicResponsiveListItemRenderer` in [res], depth-first
/// in document order, stopping after [maxItems] rows.
void _walkListItems(
  dynamic res,
  int maxItems,
  void Function(Map<dynamic, dynamic> item) visit,
) {
  var total = 0;
  void walk(dynamic node) {
    if (node == null || total >= maxItems) return;
    if (node is List) {
      for (final e in node) {
        walk(e);
        if (total >= maxItems) return;
      }

      return;
    }
    if (node is! Map) return;
    final item = node['musicResponsiveListItemRenderer'];
    if (item is Map) {
      total++;
      visit(item);

      return;
    }
    for (final v in node.values) {
      walk(v);
      if (total >= maxItems) return;
    }
  }

  walk(res);
}

/// Full tracks from a `FEmusic_history` browse response, most recent
/// first, deduplicated by video id. Unparseable entries are skipped.
/// Stops after [maxItems] entries. Used for the quick-picks pool so
/// heavy rotation from other sessions can surface on this device.
List<Track> parseHistoryTracks(dynamic res, {int maxItems = 500}) =>
    parseHistory(res, maxItems: maxItems).tracks;

/// Play counts from a `FEmusic_history` browse response: the history
/// page lists every play (repeats appear multiple times across the
/// day-grouped shelves), so `musicResponsiveListItemRenderer` video
/// ids are counted as-is. Stops after [maxItems] entries. Empty when
/// signed out (the "Sign in" wall carries no items) or on any
/// unexpected shape — callers keep existing counts then.
Map<String, int> parseHistoryCounts(dynamic res, {int maxItems = 500}) =>
    parseHistory(res, maxItems: maxItems).counts;

/// Both halves of the history page in one walk: the per-video play counts
/// (the history lists every play, so repeats are counted as-is) and the
/// first-seen track rows. The two halves used to walk the whole document
/// separately.
({Map<String, int> counts, List<Track> tracks}) parseHistory(
  dynamic res, {
  int maxItems = 500,
}) {
  final counts = <String, int>{};
  final tracks = <Track>[];
  final seen = <String>{};
  _walkListItems(res, maxItems, (item) {
    final id = str(nav(item, const ['playlistItemData', 'videoId']));
    if (id != null && id.isNotEmpty) {
      counts[id] = (counts[id] ?? 0) + 1;
    }
    final t = parseListItem(item);
    if (t == null || t.videoId.isEmpty || !seen.add(t.videoId)) return;
    final duration = parseRowDuration(item);
    tracks.add(duration > 0 ? t.copyWith(durationSec: duration) : t);
  });

  return (counts: counts, tracks: tracks);
}
