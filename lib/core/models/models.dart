// Domain models of the InnerTube API.
//
// Pure data, no Flutter imports — reusable under any frontend.

/// The largest thumbnail has to beat the square one by this factor before
/// the notification takes the bigger, non-square frame.
const double _largestThumbnailRatio = 1.5;

/// Image thumbnail with its dimensions; zero width/height means unknown.
class Thumbnail {
  /// Creates a thumbnail from the URL Google served and the size it reported;
  /// a zero dimension means the size is unknown, not that the image is.
  const Thumbnail(this.url, {this.width = 0, this.height = 0});

  /// Reads a cached thumbnail back, with a missing URL as empty and missing
  /// dimensions as 0.
  factory Thumbnail.fromJson(Map<String, dynamic> json) => Thumbnail(
    json['url'] as String? ?? '',
    width: (json['width'] as num?)?.toInt() ?? 0,
    height: (json['height'] as num?)?.toInt() ?? 0,
  );

  /// The image URL, a given rendition of the artwork rather than the original.
  final String url;

  /// Width in pixels, or 0 when the response gave none.
  final int width;

  /// Height in pixels, or 0 when the response gave none.
  final int height;

  static final RegExp _squareSizeRe = RegExp(r'=w(\d+)-h(\d+)(?:\D|$)');

  /// True when the thumbnail is square, using explicit dimensions or the
  /// Google `=w{W}-h{H}` URL sizing suffix as fallback.
  bool get isSquare {
    if (width > 0 && height > 0) return width == height;
    final m = _squareSizeRe.firstMatch(url);
    if (m == null) return false;
    final w = int.tryParse(m.group(1) ?? '');
    final h = int.tryParse(m.group(2) ?? '');

    return w != null && h != null && w > 0 && w == h;
  }

  @override
  int get hashCode => Object.hash(url, width, height);

  @override
  bool operator ==(Object other) =>
      other is Thumbnail &&
      other.url == url &&
      other.width == width &&
      other.height == height;

  /// The thumbnail as JSON, for the artwork and track caches.
  Map<String, dynamic> toJson() => {
    'url': url,
    'width': width,
    'height': height,
  };
}

/// Like state of a track as reported by YouTube.
enum RatingStatus {
  /// The signed-in account liked the track.
  like,

  /// The signed-in account disliked the track.
  dislike,

  /// The account has rated the track neither way, which is also what a
  /// removed rating reads as.
  indifferent,

  /// Nothing is known about the rating: the request carried none, or the
  /// account is signed out.
  unknown;

  /// Maps a raw InnerTube status string to a [RatingStatus].
  static RatingStatus fromValue(String? value) {
    switch (value?.trim().toUpperCase()) {
      case 'LIKE':
        return RatingStatus.like;
      case 'DISLIKE':
        return RatingStatus.dislike;
      case 'INDIFFERENT':
      case 'NONE':
      case 'REMOVED':
        return RatingStatus.indifferent;
      default:
        return RatingStatus.unknown;
    }
  }
}

/// Kind of music release used to classify browse results and album headers.
enum ReleaseKind {
  /// A full-length album.
  album('Album'),

  /// An EP.
  ep('EP'),

  /// A single.
  single('Single'),

  /// A compilation.
  compilation('Compilation'),

  /// A release of several kinds at once, which YouTube files under "Mixed".
  mixed('Mixed');

  /// Creates the kind with the label the interface shows for it.
  const ReleaseKind(this.label);

  /// The label the interface shows for the kind (`Album`, `EP`, and so on).
  final String label;
}

/// A playable music track from YouTube Music.
class Track {
  /// Creates a track, of which only the video id and the title are required:
  /// the rest fills in as far as the row or the full read carried it.
  const Track({
    required this.videoId,
    required this.title,
    this.artists = const [],
    this.album,
    this.durationSec = 0,
    this.thumbnails = const [],
    this.playlistId,
    this.radioPlaylistId,
    this.artistId,
    this.views = '',
    this.rating = RatingStatus.unknown,
    this.likeCount = -1,
    this.dislikeCount = -1,
    this.explicit = false,
  });

  /// Reads a cached track back, with the texts it lost as empty, the counts as
  /// -1 and an unreadable rating as `RatingStatus.unknown`.
  factory Track.fromJson(Map<String, dynamic> json) => Track(
    videoId: json['videoId'] as String? ?? '',
    title: json['title'] as String? ?? '',
    artists: ((json['artists'] as List?) ?? [])
        .whereType<Map<dynamic, dynamic>>()
        .map(
          (e) => ArtistRef.fromJson(e.map((k, v) => MapEntry(k.toString(), v))),
        )
        .toList(),
    album: json['album'] is Map
        ? AlbumRef.fromJson(
            (json['album'] as Map).map((k, v) => MapEntry(k.toString(), v)),
          )
        : null,
    durationSec: (json['durationSec'] as num?)?.toInt() ?? 0,
    thumbnails: ((json['thumbnails'] as List?) ?? [])
        .whereType<Map<dynamic, dynamic>>()
        .map(
          (e) => Thumbnail.fromJson(e.map((k, v) => MapEntry(k.toString(), v))),
        )
        .toList(),
    playlistId: json['playlistId'] as String?,
    radioPlaylistId: json['radioPlaylistId'] as String?,
    artistId: json['artistId'] as String?,
    views: json['views'] as String? ?? '',
    rating: _ratingFromName(json['rating'] as String?),
    likeCount: (json['likeCount'] as num?)?.toInt() ?? -1,
    dislikeCount: (json['dislikeCount'] as num?)?.toInt() ?? -1,
    explicit: json['explicit'] == true,
  );

  /// The video id YouTube identifies the song by, which the queue, the
  /// history and every cache are keyed on.
  final String videoId;

  /// The title as YouTube lists it, featuring credits and video tags included.
  final String title;

  /// The credited artists, in credit order; empty when the row named none.
  final List<ArtistRef> artists;

  /// The release the song belongs to, or null when YouTube links none.
  final AlbumRef? album;

  /// Length in seconds, or 0 when the response gave none — the engine's own
  /// report fills it in for the track that is playing.
  final int durationSec;

  /// Every artwork rendition the response offered, smallest first; may be
  /// empty.
  final List<Thumbnail> thumbnails;

  /// The playlist the row was listed in, or null for a song listed outside
  /// one (a search result, a bare video id).
  final String? playlistId;

  /// The id of the song's own radio (mix) playlist, which plays on from it.
  final String? radioPlaylistId;

  /// Browse id of the primary artist's channel, or null when the row links
  /// none.
  final String? artistId;

  /// The play count as YouTube words it ("1.2M views"), empty when the row
  /// carried none.
  final String views;

  /// The signed-in account's rating, `RatingStatus.unknown` when it is not
  /// known.
  final RatingStatus rating;

  /// Public like count, or -1 when unknown.
  final int likeCount;

  /// Public dislike count, or -1 when unknown.
  final int dislikeCount;

  /// Flagged explicit by the backend (`MUSIC_EXPLICIT_BADGE`). UI-only
  /// badge data from list/queue responses — never from `videoDetails`,
  /// so a track fetched by id alone reads false.
  final bool explicit;

  /// Largest thumbnail by width, regardless of shape. Banners, MPRIS
  /// and Discord use this; square tiles prefer [displayArtwork].
  /// Ties (including missing dimensions) go to the LAST thumb:
  /// YouTube orders sizes ascending, so the final entry is the
  /// biggest.
  String? get bestArtwork {
    if (thumbnails.isEmpty) return null;
    var best = thumbnails.first;
    for (final t in thumbnails.skip(1)) {
      if (t.width >= best.width) best = t;
    }

    return best.url;
  }

  /// Artwork for the OS media notification: the square cover when it is
  /// close in size to the largest thumbnail, else the largest one.
  ///
  /// A row can carry a small square crop (60-120px) beside a full-size
  /// frame (1080px); taking the square alone is what put a blurry image
  /// in the notification for exactly those tracks. The system crops what
  /// it is given, so a bigger non-square frame is the better trade.
  String? get notificationArtwork {
    Thumbnail? square;
    Thumbnail? largest;
    for (final t in thumbnails) {
      if (largest == null || t.width >= largest.width) largest = t;
      if (t.isSquare && (square == null || t.width >= square.width)) square = t;
    }
    if (square == null) return largest?.url;
    if (largest == null) return square.url;

    return largest.width >= square.width * _largestThumbnailRatio
        ? largest.url
        : square.url;
  }

  /// Song display art: prefer a true 1:1 cover over a larger 16:9 video
  /// frame. Falls back to the largest available. Ties (including
  /// missing dimensions) go to the LAST square thumb for the same
  /// ascending-order reason as [bestArtwork].
  String? get displayArtwork {
    String? best;
    var bestW = -1;
    for (final t in thumbnails) {
      if (t.isSquare && t.width >= bestW) {
        bestW = t.width;
        best = t.url;
      }
    }

    return best ?? bestArtwork;
  }

  @override
  int get hashCode => Object.hash(
    videoId,
    title,
    Object.hashAll(artists),
    album,
    durationSec,
    Object.hashAll(thumbnails),
    playlistId,
    radioPlaylistId,
    artistId,
    views,
    rating,
    likeCount,
    dislikeCount,
    explicit,
  );

  /// Comma-joined artist names for display rows.
  String artistNames() => artists.map((a) => a.name).join(', ');

  /// A copy with the given fields replaced.
  ///
  /// The nullable fields take a callback rather than a value, so that passing
  /// nothing keeps what is there and a callback returning null clears it.
  Track copyWith({
    String? videoId,
    String? title,
    List<ArtistRef>? artists,
    AlbumRef? album,
    int? durationSec,
    List<Thumbnail>? thumbnails,
    String? Function()? playlistId,
    String? Function()? radioPlaylistId,
    String? Function()? artistId,
    String? views,
    RatingStatus? rating,
    int? likeCount,
    int? dislikeCount,
    bool? explicit,
  }) {
    return Track(
      videoId: videoId ?? this.videoId,
      title: title ?? this.title,
      artists: artists ?? this.artists,
      album: album ?? this.album,
      durationSec: durationSec ?? this.durationSec,
      thumbnails: thumbnails ?? this.thumbnails,
      playlistId: playlistId != null ? playlistId() : this.playlistId,
      radioPlaylistId: radioPlaylistId != null
          ? radioPlaylistId()
          : this.radioPlaylistId,
      artistId: artistId != null ? artistId() : this.artistId,
      views: views ?? this.views,
      rating: rating ?? this.rating,
      likeCount: likeCount ?? this.likeCount,
      dislikeCount: dislikeCount ?? this.dislikeCount,
      explicit: explicit ?? this.explicit,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is Track &&
      other.videoId == videoId &&
      other.title == title &&
      _listEq(other.artists, artists) &&
      other.album == album &&
      other.durationSec == durationSec &&
      _listEq(other.thumbnails, thumbnails) &&
      other.playlistId == playlistId &&
      other.radioPlaylistId == radioPlaylistId &&
      other.artistId == artistId &&
      other.views == views &&
      other.rating == rating &&
      other.likeCount == likeCount &&
      other.dislikeCount == dislikeCount &&
      other.explicit == explicit;

  /// The track as JSON for the caches and the recent list, leaving out what
  /// it does not carry at all.
  Map<String, dynamic> toJson() => {
    'videoId': videoId,
    'title': title,
    'artists': artists.map((a) => a.toJson()).toList(),
    if (album case final album?) 'album': album.toJson(),
    'durationSec': durationSec,
    'thumbnails': thumbnails.map((t) => t.toJson()).toList(),
    if (playlistId != null) 'playlistId': playlistId,
    if (radioPlaylistId != null) 'radioPlaylistId': radioPlaylistId,
    if (artistId != null) 'artistId': artistId,
    if (views.isNotEmpty) 'views': views,
    'rating': rating.name,
    'likeCount': likeCount,
    'dislikeCount': dislikeCount,
    if (explicit) 'explicit': true,
  };
}

RatingStatus _ratingFromName(String? name) {
  if (name == null) return RatingStatus.unknown;
  for (final rating in RatingStatus.values) {
    if (rating.name == name) return rating;
  }

  return RatingStatus.unknown;
}

bool _listEq<T>(List<T> a, List<T> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }

  return true;
}

/// Reference to an artist channel.
class ArtistRef {
  /// Creates the reference from the credited name and, when the row linked
  /// it, the channel's browse id.
  const ArtistRef(this.name, {this.browseId});

  /// Reads a cached reference back, with a missing name as empty.
  factory ArtistRef.fromJson(Map<String, dynamic> json) => ArtistRef(
    json['name'] as String? ?? '',
    browseId: json['browseId'] as String?,
  );

  /// The name as credited on the track.
  final String name;

  /// Channel browse id (UC…), or null when unlinked.
  final String? browseId;

  @override
  int get hashCode => Object.hash(name, browseId);

  @override
  bool operator ==(Object other) =>
      other is ArtistRef && other.name == name && other.browseId == browseId;

  /// The reference as JSON, with the id left out when there is none.
  Map<String, dynamic> toJson() => {
    'name': name,
    if (browseId != null) 'browseId': browseId,
  };
}

/// Reference to an album/release page.
class AlbumRef {
  /// Creates the reference from the release name and whatever else the row
  /// supplied — the page id, its kind and its year.
  const AlbumRef(this.name, {this.browseId, this.kind, this.year = ''});

  /// Reads a cached reference back, with an unknown kind as null.
  factory AlbumRef.fromJson(Map<String, dynamic> json) => AlbumRef(
    json['name'] as String? ?? '',
    browseId: json['browseId'] as String?,
    kind: _releaseKindFromName(json['kind'] as String?),
    year: json['year'] as String? ?? '',
  );

  /// The release title.
  final String name;

  /// Browse id of the release page (`MPRE…`), or null when the row does not
  /// link it.
  final String? browseId;

  /// What kind of release this is, or null when YouTube did not classify it.
  final ReleaseKind? kind;

  /// The release year as text, empty when the response gave none.
  final String year;

  @override
  int get hashCode => Object.hash(name, browseId, kind, year);

  @override
  bool operator ==(Object other) =>
      other is AlbumRef &&
      other.name == name &&
      other.browseId == browseId &&
      other.kind == kind &&
      other.year == year;

  /// The reference as JSON, leaving out the parts it does not carry.
  Map<String, dynamic> toJson() => {
    'name': name,
    if (browseId != null) 'browseId': browseId,
    if (kind case final kind?) 'kind': kind.name,
    if (year.isNotEmpty) 'year': year,
  };
}

ReleaseKind? _releaseKindFromName(String? name) {
  if (name == null) return null;
  for (final kind in ReleaseKind.values) {
    if (kind.name == name) return kind;
  }

  return null;
}

/// A home-screen shelf entry: either a playable song or a browsable item.
sealed class ShelfItem {
  const ShelfItem();

  const factory ShelfItem.song(Track track) = SongItem;

  factory ShelfItem.browse({
    required String title,
    required String subtitle,
    required String browseId,
    required List<Thumbnail> thumbnails,
    ReleaseKind? kind,
    String? browseParams,
  }) = BrowseItem;
}

/// A tap-to-play home mix: either an InnerTube mix playlist page
/// (`VLRD…` mood/custom mixes) or a personalized mix seed card
/// (`RDEM…`/`RDCLAK…` watch cards like My Mix, Discover Mix) carrying
/// the seed track its radio playlist resolves from.
class HomeMix {
  /// Creates the mix from what its card showed; the browse id or the seed
  /// track is what makes it playable, and a card carries one or the other.
  const HomeMix({
    required this.title,
    required this.subtitle,
    required this.thumbnails,
    this.browseId,
    this.seed,
  });

  /// The mix's title, as the card words it ("My Mix").
  final String title;

  /// The line under the title, naming the seed artists and what the mix is.
  final String subtitle;

  /// The card's artwork renditions, smallest first; may be empty.
  final List<Thumbnail> thumbnails;

  /// Mix playlist page id (`VLRD…`), when the mix opens as a page.
  final String? browseId;

  /// Seed track for personalized mix cards; plays via its radio list.
  final Track? seed;

  /// Largest thumbnail by width, regardless of shape.
  String? get bestArtwork {
    if (thumbnails.isEmpty) return null;
    var best = thumbnails.first;
    for (final t in thumbnails.skip(1)) {
      if (t.width >= best.width) best = t;
    }

    return best.url;
  }

  /// Prefer a true 1:1 cover over a larger 16:9 frame.
  String? get displayArtwork {
    String? best;
    var bestW = -1;
    for (final t in thumbnails) {
      if (t.isSquare && t.width >= bestW) {
        bestW = t.width;
        best = t.url;
      }
    }

    return best ?? bestArtwork;
  }
}

/// Playable song entry.
class SongItem extends ShelfItem {
  /// Wraps a playable track as a shelf entry.
  const SongItem(this.track);

  /// The song the entry plays.
  final Track track;

  @override
  int get hashCode => track.hashCode;
  @override
  bool operator ==(Object other) => other is SongItem && other.track == track;
}

/// Browsable entry (album, playlist, artist).
class BrowseItem extends ShelfItem {
  /// Creates the entry from the texts the card showed and the id it browses.
  const BrowseItem({
    required this.title,
    required this.subtitle,
    required this.browseId,
    required this.thumbnails,
    this.kind,
    this.browseParams,
  });

  /// The card's title: the album, playlist or artist name.
  final String title;

  /// The card's second line — the artist, the owner, or the track count.
  final String subtitle;

  /// What the card opens, which its prefix says: `UC…` an artist, `MPRE…` an
  /// album, `VL…` a playlist.
  final String browseId;

  /// The card's artwork renditions, smallest first; may be empty.
  final List<Thumbnail> thumbnails;

  /// The release kind, when the card opens an album or single and named one.
  final ReleaseKind? kind;

  /// Extra browse params the opened page needs, when its id alone does not
  /// address it — an artist's own songs list, and the like.
  final String? browseParams;

  /// Whether this item opens a playlist page (including mixes and the
  /// auto-generated radio lists) rather than an artist or album page.
  bool get isPlaylist {
    final id = browseId.trim();

    // `VL…` is InnerTube's "video list" (playlist) browse prefix;
    // album playlists and radios also appear in their raw forms.
    return id.startsWith('VL') ||
        id.startsWith('PL') ||
        id.startsWith('RD') ||
        id.startsWith('OLAK5uy_');
  }

  /// Largest thumbnail by width, regardless of shape.
  String? get bestArtwork {
    if (thumbnails.isEmpty) return null;
    var best = thumbnails.first;
    for (final t in thumbnails.skip(1)) {
      if (t.width >= best.width) best = t;
    }

    return best.url;
  }

  /// Prefer a true 1:1 cover over a larger 16:9 frame.
  String? get displayArtwork {
    String? best;
    var bestW = -1;
    for (final t in thumbnails) {
      if (t.isSquare && t.width >= bestW) {
        bestW = t.width;
        best = t.url;
      }
    }

    return best ?? bestArtwork;
  }

  @override
  int get hashCode => Object.hash(
    title,
    subtitle,
    browseId,
    Object.hashAll(thumbnails),
    kind,
    browseParams,
  );
  @override
  bool operator ==(Object other) =>
      other is BrowseItem &&
      other.title == title &&
      other.subtitle == subtitle &&
      other.browseId == browseId &&
      _listEq(other.thumbnails, thumbnails) &&
      other.kind == kind &&
      other.browseParams == browseParams;
}

/// A home-screen shelf (carousel or list) with its items.
///
/// A shelf may carry a [continuation] token: when present, YouTube has
/// more items for it and a "load more" action appears under the row.
class Shelf {
  /// Creates the shelf from its heading, the items it already has and, when
  /// there are more, the token that fetches them.
  const Shelf(this.title, this.items, {this.continuation});

  /// The shelf's heading, as the feed words it ("Quick picks", "Mixed for
  /// you").
  final String title;

  /// The items loaded so far, in row order; the rest arrive through
  /// `continuation`.
  final List<ShelfItem> items;

  /// Continuation token for loading the next page of this shelf, or null
  /// when the shelf is complete (or the feed didn't supply one).
  final String? continuation;

  /// Whether a load-more action should be offered for this shelf.
  bool get hasMore => continuation?.isNotEmpty == true;
}

/// Full album/release page.
class AlbumDetail {
  /// Creates the page from what the browse response carried, the tracks it
  /// lists included.
  const AlbumDetail({
    required this.title,
    required this.subtitle,
    required this.description,
    required this.thumbnails,
    required this.tracks,
    this.kind,
    this.year = '',
    this.artist,
  });

  /// The release title.
  final String title;

  /// The line under the title: the artists, the kind and the year, as
  /// YouTube words it.
  final String subtitle;

  /// The page's description text, empty when the release has none.
  final String description;

  /// The release's artwork renditions, smallest first; may be empty.
  final List<Thumbnail> thumbnails;

  /// The release's tracks in running order.
  final List<Track> tracks;

  /// The release kind, or null when the header did not name one.
  final ReleaseKind? kind;

  /// The release year as text, empty when the header gave none.
  final String year;

  /// The credited artist, or null when the page does not link one.
  final ArtistRef? artist;

  /// Largest thumbnail by width, regardless of shape.
  String? get bestArtwork {
    if (thumbnails.isEmpty) return null;
    var best = thumbnails.first;
    for (final t in thumbnails.skip(1)) {
      if (t.width >= best.width) best = t;
    }

    return best.url;
  }

  /// Prefer a true 1:1 cover over a larger 16:9 frame.
  String? get displayArtwork {
    String? best;
    var bestW = -1;
    for (final t in thumbnails) {
      if (t.isSquare && t.width >= bestW) {
        bestW = t.width;
        best = t.url;
      }
    }

    return best ?? bestArtwork;
  }

  /// Resolves the panel art: the album's own cover, otherwise the first
  /// track's, falling back to the originating browse item's thumbnail.
  String? artworkOr(BrowseItem? item) {
    if (thumbnails.isNotEmpty) return bestArtwork;
    final fromTrack = tracks
        .map((t) => t.displayArtwork)
        .whereType<String>()
        .where((u) => u.isNotEmpty)
        .firstOrNull;
    if (fromTrack != null) return fromTrack;
    if (item != null && item.thumbnails.isNotEmpty) return item.bestArtwork;

    return null;
  }

  /// Copy with a different track list, used to paint known likes onto a
  /// cached album without replacing it in the repository.
  AlbumDetail copyWith({List<Track>? tracks}) => AlbumDetail(
    title: title,
    subtitle: subtitle,
    description: description,
    thumbnails: thumbnails,
    tracks: tracks ?? this.tracks,
    kind: kind,
    year: year,
    artist: artist,
  );
}

/// Full artist page.
class ArtistDetail {
  /// Creates the page from what the browse response carried; a rail the
  /// artist does not have stays empty.
  const ArtistDetail({
    required this.name,
    required this.description,
    required this.thumbnails,
    required this.topSongs,
    required this.albums,
    this.singlesAndEps = const [],
    this.relatedPlaylists = const [],
    this.similarArtists = const [],
    this.songsPlaylistId,
    this.songsPlaylistParams,
    this.subscribers = '',
    this.subscriberCount = '',
  });

  /// The artist's name as the channel spells it.
  final String name;

  /// The bio text, empty when the artist wrote none.
  final String description;

  /// The artist's image renditions, smallest first; may be empty.
  final List<Thumbnail> thumbnails;

  /// The top songs the page embedded, in play order.
  final List<Track> topSongs;

  /// The album cards of the discography.
  final List<BrowseItem> albums;

  /// The single and EP cards, listed apart from the albums.
  final List<BrowseItem> singlesAndEps;

  /// The playlist cards the page lists under the artist.
  final List<BrowseItem> relatedPlaylists;

  /// The artist cards YouTube relates to this one.
  final List<BrowseItem> similarArtists;

  /// The playlist holding the artist's whole song catalogue, when the page
  /// carries one.
  final String? songsPlaylistId;

  /// The browse params that playlist needs beyond its id.
  final String? songsPlaylistParams;

  /// The subscriber count as YouTube words it ("1.2M subscribers"), empty
  /// when the page gave none.
  final String subscribers;

  /// The same count in YouTube's short form ("1.2M"), for places with no
  /// room for the noun; empty when the page gave none.
  final String subscriberCount;

  /// Largest thumbnail by width, regardless of shape.
  String? get bestArtwork {
    if (thumbnails.isEmpty) return null;
    var best = thumbnails.first;
    for (final t in thumbnails.skip(1)) {
      if (t.width >= best.width) best = t;
    }

    return best.url;
  }

  /// Prefer a true 1:1 cover over a larger 16:9 frame.
  String? get displayArtwork {
    String? best;
    var bestW = -1;
    for (final t in thumbnails) {
      if (t.isSquare && t.width >= bestW) {
        bestW = t.width;
        best = t.url;
      }
    }

    return best ?? bestArtwork;
  }

  /// Copy with a different top-songs list (used to preload more of the
  /// songs playlist than the preview the API embeds in the page).
  ArtistDetail copyWith({List<Track>? topSongs}) => ArtistDetail(
    name: name,
    description: description,
    thumbnails: thumbnails,
    topSongs: topSongs ?? this.topSongs,
    albums: albums,
    singlesAndEps: singlesAndEps,
    relatedPlaylists: relatedPlaylists,
    similarArtists: similarArtists,
    songsPlaylistId: songsPlaylistId,
    songsPlaylistParams: songsPlaylistParams,
    subscribers: subscribers,
    subscriberCount: subscriberCount,
  );
}

/// Full playlist page.
class PlaylistDetail {
  /// Creates the page from what the browse response carried, the tracks it
  /// lists included.
  const PlaylistDetail({
    required this.title,
    required this.subtitle,
    required this.thumbnails,
    required this.tracks,
    this.author,
    this.id = '',
    this.editable = false,
  });

  /// The playlist's title.
  final String title;

  /// The line under the title: the owner and the track count, as YouTube
  /// words it.
  final String subtitle;

  /// The playlist's cover renditions, smallest first; may be empty.
  final List<Thumbnail> thumbnails;

  /// The raw playlist id (`PL…`), when the caller knows it.
  final String id;

  /// Whether the signed-in account can edit this playlist (rename,
  /// delete, remove tracks). False for public and read-only lists.
  final bool editable;

  /// The playlist's tracks in playlist order.
  final List<Track> tracks;

  /// The channel that owns the playlist, or null when the response named
  /// none.
  final ArtistRef? author;

  /// Largest thumbnail by width, regardless of shape.
  String? get bestArtwork {
    if (thumbnails.isEmpty) return null;
    var best = thumbnails.first;
    for (final t in thumbnails.skip(1)) {
      if (t.width >= best.width) best = t;
    }

    return best.url;
  }

  /// Prefer a true 1:1 cover over a larger 16:9 frame.
  String? get displayArtwork {
    String? best;
    var bestW = -1;
    for (final t in thumbnails) {
      if (t.isSquare && t.width >= bestW) {
        bestW = t.width;
        best = t.url;
      }
    }

    return best ?? bestArtwork;
  }

  /// Resolves the panel art: the playlist's own cover, otherwise the
  /// originating browse item's thumbnail.
  String? artworkOr(BrowseItem? item) {
    if (thumbnails.isNotEmpty) return bestArtwork;
    if (item != null && item.thumbnails.isNotEmpty) return item.bestArtwork;

    return null;
  }

  /// A copy of this page with some fields replaced, for a list that changed
  /// under a page already showing it.
  PlaylistDetail copyWith({
    String? title,
    String? subtitle,
    List<Thumbnail>? thumbnails,
    String? id,
    bool? editable,
    List<Track>? tracks,
    ArtistRef? author,
  }) {
    return PlaylistDetail(
      title: title ?? this.title,
      subtitle: subtitle ?? this.subtitle,
      thumbnails: thumbnails ?? this.thumbnails,
      id: id ?? this.id,
      editable: editable ?? this.editable,
      tracks: tracks ?? this.tracks,
      author: author ?? this.author,
    );
  }
}

/// A playlist from the signed-in account's library.
class AccountPlaylist {
  /// Creates the entry from a library row: its id, title and track count,
  /// plus whatever covers and owner the row showed.
  const AccountPlaylist({
    required this.id,
    required this.title,
    required this.itemCount,
    this.art,
    this.arts = const [],
    this.owner = '',
    this.ownerId = '',
  });

  /// The playlist id (a `PL…` id usable for edits).
  final String id;

  /// The playlist's title.
  final String title;

  /// How many tracks the row reports, taken from its subtitle — the header
  /// count, which a read of the playlist can differ from.
  final int itemCount;

  /// Best playlist-cover URL, or null when none.
  final String? art;

  /// Additional cover URLs, if any.
  final List<String> arts;

  /// The owner's name as the row's subtitle gives it, empty when the account
  /// owns the playlist or the row names nobody.
  final String owner;

  /// Channel id of that owner, empty when the row links no channel.
  final String ownerId;
}

/// One timed word of a lyric line.
///
/// [endMs] is -1 when the provider only stamps the start: the next word's
/// start (or the line's end) then closes it.
class LyricWord {
  /// Creates the word from its span in milliseconds and the text itself.
  const LyricWord({
    required this.startMs,
    required this.endMs,
    required this.text,
  });

  /// Reads a stored word back; anything missing is treated as an unstamped
  /// span, which the line's own end then closes.
  factory LyricWord.fromJson(Map<String, dynamic> json) => LyricWord(
    startMs: (json['startMs'] as num?)?.toInt() ?? 0,
    endMs: (json['endMs'] as num?)?.toInt() ?? -1,
    text: json['text'] as String? ?? '',
  );

  /// When the word starts being sung, in milliseconds from the track's start.
  final int startMs;

  /// When it stops, in milliseconds, or -1 when the provider stamped only the
  /// start.
  final int endMs;

  /// The word as the provider split it, punctuation included.
  final String text;

  /// The word as a download stores it beside its track.
  Map<String, Object?> toJson() => {
    'startMs': startMs,
    'endMs': endMs,
    'text': text,
  };

  /// End of the word, [fallbackMs] standing in when the provider never
  /// said when it stops.
  int endOr(int fallbackMs) => endMs >= startMs ? endMs : fallbackMs;
}

/// One synced lyric line.
class LyricLine {
  /// Creates the line from its stamp and text, with the words, the end and the
  /// attribution when the provider carried them.
  const LyricLine({
    required this.timeMs,
    required this.text,
    this.words = const [],
    this.endMs = -1,
    this.singer,
    this.singerName,
  });

  /// Reads a stored line back; a line that lost its timing reads as the
  /// plain row it was.
  factory LyricLine.fromJson(Map<String, dynamic> json) => LyricLine(
    timeMs: (json['timeMs'] as num?)?.toInt() ?? 0,
    text: json['text'] as String? ?? '',
    endMs: (json['endMs'] as num?)?.toInt() ?? -1,
    singer: json['singer'] as String?,
    singerName: json['singerName'] as String?,
    words: [
      for (final word in (json['words'] as List<dynamic>? ?? const []))
        if (word is Map<String, dynamic>) LyricWord.fromJson(word),
    ],
  );

  /// When the line starts being sung, in milliseconds from the track's start.
  final int timeMs;

  /// The line's text, whole: every word's text run concatenates back to it.
  final String text;

  /// Provider's id for whoever sings this line — Apple's `ttm:agent`,
  /// LyricsPlus' `element.singer`. Null on single-voice lyrics and on the
  /// providers that do not attribute lines at all.
  final String? singer;

  /// What to call [singer], when the provider or the track's credits name
  /// them. Apple frequently ships agents with no name, in which case this
  /// is null and the view shows no attribution.
  final String? singerName;

  /// Word-level timing, empty when the provider is line-only.
  ///
  /// Concatenating every [LyricWord.text] reproduces [text] exactly: the
  /// karaoke row and the plain row then lay out with the same metrics, so
  /// a line never re-wraps when its words start lighting up.
  final List<LyricWord> words;

  /// When the line stops being sung, -1 when the provider does not say.
  final int endMs;

  /// True when the line can be drawn word by word.
  bool get wordTimed => words.isNotEmpty;

  /// The line as a download stores it beside its track: the stamps and text
  /// a renderer needs, and nothing derived.
  Map<String, Object?> toJson() => {
    'timeMs': timeMs,
    'text': text,
    if (endMs >= 0) 'endMs': endMs,
    if (singer != null) 'singer': singer,
    if (singerName != null) 'singerName': singerName,
    if (words.isNotEmpty) 'words': [for (final word in words) word.toJson()],
  };
}
