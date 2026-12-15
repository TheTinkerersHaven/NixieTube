// The downloaded library's grouping: songs, and the albums, playlists and
// artists they belong to, read back from the saved track info.

import 'package:flutter_test/flutter_test.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/core/player/downloads.dart' show StoredDownload;
import 'package:nixietube/ui/state/offline_library.dart';

const _albumA = AlbumRef('Album A', browseId: 'MPREa');
const _albumB = AlbumRef('Album B', browseId: 'MPREb');

const _one = Track(
  videoId: 'v1',
  title: 'First Song',
  artists: [ArtistRef('Artist X', browseId: 'UCx')],
  album: _albumA,
);
const _two = Track(
  videoId: 'v2',
  title: 'Second Song',
  artists: [ArtistRef('Artist X', browseId: 'UCx')],
  album: _albumA,
  playlistId: 'PL1',
);
const _three = Track(
  videoId: 'v3',
  title: 'Other Song',
  artists: [ArtistRef('Artist Y', browseId: 'UCy')],
  album: _albumB,
);

/// One download as the cache lists it; [track] null is a file stored before
/// the info was recorded.
StoredDownload _stored(Track? track, String videoId) => (
  videoId: videoId,
  bytes: 1000,
  track: track?.toJson(),
);

void main() {
  group('OfflineLibrary.from', () {
    test('groups songs into albums, artists and playlists', () {
      final library = OfflineLibrary.from(
        [_stored(_one, 'v1'), _stored(_two, 'v2'), _stored(_three, 'v3')],
        playlistTitles: {'PL1': 'My Mix'},
      );

      expect(library.songs.map((t) => t.videoId), ['v1', 'v2', 'v3']);
      // Albums keep one group per album id, with both songs in it.
      expect(library.albums.map((a) => a.title), ['Album A', 'Album B']);
      expect(library.albums.first.tracks.map((t) => t.videoId), ['v1', 'v2']);
      // Artists group by browse id.
      expect(library.artists.map((a) => a.title), ['Artist X', 'Artist Y']);
      expect(library.artists.first.tracks, hasLength(2));
      // Playlists come from the track's own playlist id, named when known.
      expect(library.playlists.single.title, 'My Mix');
      expect(library.playlists.single.tracks.single.videoId, 'v2');
    });

    test('a stored file without info is still a song', () {
      final library = OfflineLibrary.from([_stored(null, 'legacy1')]);

      expect(library.songs.single.videoId, 'legacy1');
      expect(library.songs.single.title, 'legacy1');
      expect(library.albums, isEmpty);
      expect(library.artists, isEmpty);
    });

    test('repeated ids are listed once', () {
      final library = OfflineLibrary.from([
        _stored(_one, 'v1'),
        _stored(_one, 'v1'),
      ]);

      expect(library.songs, hasLength(1));
      expect(library.albums.single.tracks, hasLength(1));
    });

    test('a playlist with no known title is still offered', () {
      final library = OfflineLibrary.from([_stored(_two, 'v2')]);

      expect(library.playlists.single.title, 'Playlist');
    });
  });

  group('OfflineLibrary.where', () {
    final library = OfflineLibrary.from([
      _stored(_one, 'v1'),
      _stored(_two, 'v2'),
      _stored(_three, 'v3'),
    ]);

    test('a blank query keeps everything', () {
      expect(identical(library.where('  '), library), isTrue);
    });

    test('matches titles, artists and albums', () {
      expect(library.where('second').songs.single.videoId, 'v2');
      expect(library.where('artist x').songs.map((t) => t.videoId), [
        'v1',
        'v2',
      ]);
      expect(library.where('album b').songs.single.videoId, 'v3');
    });

    test('a matching collection keeps its songs', () {
      final filtered = library.where('artist x');
      expect(filtered.artists.single.title, 'Artist X');
      expect(filtered.artists.single.tracks, hasLength(2));
      // The other artist is gone entirely.
      expect(filtered.artists.map((a) => a.title), ['Artist X']);
    });

    test('nothing matching is empty', () {
      final filtered = library.where('zzz');
      expect(filtered.songs, isEmpty);
      expect(filtered.albums, isEmpty);
      expect(filtered.artists, isEmpty);
      expect(filtered.isEmpty, isTrue);
    });
  });
}
