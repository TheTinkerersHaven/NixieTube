// The downloaded library, grouped for the offline interface: songs,
// albums, playlists and artists, all read from what the download manager
// stored.
//
// Nothing here touches the network: an offline page has to work from the
// files on disk alone, which is exactly what the saved track info is for.

import 'package:nixietube/core/innertube/metadata.dart' show canonical;
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/core/player/downloads.dart' show StoredDownload;

/// One album, playlist or artist made of downloaded songs.
class OfflineCollection {
  /// Creates a collection.
  const OfflineCollection({
    required this.id,
    required this.title,
    required this.tracks,
    this.artwork,
  });

  /// What the collection is keyed by: a browse id when the track carried one,
  /// else its canonical name.
  final String id;

  /// The name shown for it.
  final String title;

  /// The downloaded songs in it, in download order.
  final List<Track> tracks;

  /// A cover, taken from the first track that had one.
  final String? artwork;
}

/// Everything downloaded, grouped.
class OfflineLibrary {
  /// Creates a library from already grouped lists.
  const OfflineLibrary({
    required this.songs,
    required this.albums,
    required this.playlists,
    required this.artists,
  });

  /// Groups [stored] (the download manager's list, newest first).
  ///
  /// [playlistTitles] names playlists by id, from whatever the account
  /// library knew before the app went offline.
  factory OfflineLibrary.from(
    List<StoredDownload> stored, {
    Map<String, String> playlistTitles = const {},
  }) {
    final songs = <Track>[];
    final seen = <String>{};
    final albums = <String, _Group>{};
    final playlists = <String, _Group>{};
    final artists = <String, _Group>{};

    void add(
      Map<String, _Group> into,
      String id,
      String title,
      Track track,
    ) {
      final group = into.putIfAbsent(id, () => _Group(id: id, title: title));
      if (group.title.isEmpty && title.isNotEmpty) group.title = title;
      group.tracks.add(track);
      group.artwork ??= track.displayArtwork;
    }

    for (final item in stored) {
      final info = item.track;
      // A file stored before the info was recorded still plays: the id is
      // all there is to name it by.
      final track = info == null
          ? Track(videoId: item.videoId, title: item.videoId)
          : Track.fromJson(info);
      if (track.videoId.isEmpty || !seen.add(track.videoId)) continue;
      songs.add(track);
      if (track.album case final album?) {
        if (album.name.trim().isNotEmpty) {
          add(
            albums,
            album.browseId ?? canonical(album.name),
            album.name,
            track,
          );
        }
      }
      final artist = track.artists.isEmpty ? null : track.artists.first;
      if (artist != null && artist.name.trim().isNotEmpty) {
        add(
          artists,
          artist.browseId ?? canonical(artist.name),
          artist.name,
          track,
        );
      }
      final playlistId = track.playlistId;
      if (playlistId != null && playlistId.isNotEmpty) {
        add(
          playlists,
          playlistId,
          playlistTitles[playlistId] ?? 'Playlist',
          track,
        );
      }
    }

    List<OfflineCollection> done(Map<String, _Group> groups) => [
      for (final group in groups.values)
        OfflineCollection(
          id: group.id,
          title: group.title,
          tracks: List.unmodifiable(group.tracks),
          artwork: group.artwork,
        ),
    ];

    return OfflineLibrary(
      songs: List.unmodifiable(songs),
      albums: done(albums),
      playlists: done(playlists),
      artists: done(artists),
    );
  }

  /// Every downloaded song, newest first.
  final List<Track> songs;

  /// The albums those songs belong to.
  final List<OfflineCollection> albums;

  /// The playlists they were downloaded from, when that is known.
  final List<OfflineCollection> playlists;

  /// The artists who made them.
  final List<OfflineCollection> artists;

  /// Whether anything at all is downloaded.
  bool get isEmpty => songs.isEmpty;

  /// Everything matching [query] by title, artist, album or collection name;
  /// the whole library when the query is blank.
  OfflineLibrary where(String query) {
    final q = canonical(query);
    if (q.isEmpty) return this;
    bool hit(Track t) => canonical(
      '${t.title} ${t.artistNames()} ${t.album?.name ?? ''}',
    ).contains(q);

    List<OfflineCollection> keep(List<OfflineCollection> collections) => [
      for (final c in collections)
        if (canonical(c.title).contains(q) || c.tracks.any(hit)) c,
    ];

    return OfflineLibrary(
      songs: songs.where(hit).toList(),
      albums: keep(albums),
      playlists: keep(playlists),
      artists: keep(artists),
    );
  }
}

/// Mutable grouping while the library is built.
class _Group {
  _Group({required this.id, required this.title});

  final String id;
  String title;
  String? artwork;
  final List<Track> tracks = [];
}
