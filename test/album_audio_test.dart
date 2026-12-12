// Album pages list each track as whichever upload YouTube holds for it: a
// music video for most major releases, the audio track for the rest. The
// release's own playlist (`OLAK5uy_…`) lists the audio tracks under the same
// slot ids, and these tests pin the swap that plays the song rather than the
// video. Fixtures carry the fields the real pages carry, measured on
// `browse` responses: the type on the row's watch endpoint and the slot in
// `playlistSetVideoId`.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nixietube/core/innertube/inner_tube.dart';
import 'package:nixietube/core/innertube/parse.dart';

import 'mock_dio.dart';

/// The type YouTube stamps on the audio upload of a track.
const _audio = 'MUSIC_VIDEO_TYPE_ATV';

/// The type it stamps on an official music video.
const _video = 'MUSIC_VIDEO_TYPE_OMV';

(int, Object) _envelope(Object json) => (200, jsonEncode(json));

/// One row's title run, linked the way a real page links it.
Map<String, dynamic> _run(
  String text, {
  String? videoId,
  String? playlistId,
  String? slot,
  String? type,
}) {
  final out = <String, dynamic>{'text': text};
  if (videoId == null) return out;
  final watch = <String, dynamic>{
    'videoId': videoId,
    'playlistId': ?playlistId,
    'playlistSetVideoId': ?slot,
  };
  if (type != null) {
    watch['watchEndpointMusicSupportedConfigs'] = {
      'watchEndpointMusicConfig': {'musicVideoType': type},
    };
  }
  out['navigationEndpoint'] = {'watchEndpoint': watch};

  return out;
}

/// A track row of a release page or of a release playlist.
Map<String, dynamic> _row({
  required String title,
  required String videoId,
  String? type = _video,
  String? slot,
  String? playlistId,
}) => {
  'playlistItemData': {'videoId': videoId},
  'flexColumns': [
    {
      'musicResponsiveListItemFlexColumnRenderer': {
        'text': {
          'runs': [
            _run(
              title,
              videoId: videoId,
              playlistId: playlistId,
              slot: slot,
              type: type,
            ),
          ],
        },
      },
    },
    {
      'musicResponsiveListItemFlexColumnRenderer': {
        'text': <String, dynamic>{},
      },
    },
  ],
  'fixedColumns': [
    {
      'musicResponsiveListItemFixedColumnRenderer': {
        'text': {
          'runs': [
            {'text': '3:04'},
          ],
        },
      },
    },
  ],
};

Map<String, dynamic> _listItem(Map<String, dynamic> row) => {
  'musicResponsiveListItemRenderer': row,
};

/// An album page: a header, a "you might also like" carousel ahead of the
/// tracklist, and the shelf of tracks the parser reads.
Map<String, dynamic> _albumPage(
  List<Map<String, dynamic>> rows, {
  List<Map<String, dynamic>> carousel = const [],
}) => {
  'header': {
    'musicResponsiveHeaderRenderer': {
      'title': {
        'runs': [
          {'text': 'Future Nostalgia'},
        ],
      },
      'subtitle': {
        'runs': [
          {'text': 'Dua Lipa • 2020'},
        ],
      },
    },
  },
  'contents': {
    'twoColumnBrowseResultsRenderer': {
      'secondaryContents': {
        'sectionListRenderer': {
          'contents': [
            {
              'musicCarouselShelfRenderer': {'contents': carousel},
            },
          ],
        },
      },
      'primaryContents': {
        'sectionListRenderer': {
          'contents': [
            {
              'musicShelfRenderer': {'contents': rows.map(_listItem).toList()},
            },
          ],
        },
      },
    },
  },
};

/// A release playlist page: the audio tracklist the release owns.
Map<String, dynamic> _playlistPage(List<Map<String, dynamic>> rows) => {
  'contents': {
    'twoColumnBrowseResultsRenderer': {
      'tabs': [
        {
          'tabRenderer': {
            'content': {
              'sectionListRenderer': {
                'contents': [
                  {
                    'musicPlaylistShelfRenderer': {
                      'contents': rows.map(_listItem).toList(),
                    },
                  },
                ],
              },
            },
          },
        },
      ],
    },
  },
};

void main() {
  group('buildAlbum', () {
    test('plays the audio track of a row the page lists as a music video', () {
      final page = _albumPage([
        _row(
          title: "Don't Start Now",
          videoId: 'oygrmJFKYZY',
          slot: 'S1',
          playlistId: 'OLAK5uy_main',
        ),
      ]);

      final album = buildAlbum(
        page,
        'MPREb_al',
        audioIds: const {'S1': 'wd9_QCH8Eq4'},
      );

      expect(album, isNotNull);
      expect(album?.tracks.single.videoId, 'wd9_QCH8Eq4');
      expect(album?.tracks.single.title, "Don't Start Now");
    });

    test('keeps the id of a row that already is the audio track', () {
      final page = _albumPage([
        _row(
          title: 'Blast',
          videoId: 'fV1edcP5NOE',
          type: _audio,
          slot: 'S7',
          playlistId: 'OLAK5uy_main',
        ),
      ]);

      final album = buildAlbum(
        page,
        'MPREb_al',
        audioIds: const {'S7': 'someOtherId'},
      );

      expect(album?.tracks.single.videoId, 'fV1edcP5NOE');
    });

    test('keeps a row whose slot the playlist does not list', () {
      final page = _albumPage([
        _row(title: 'Bonus', videoId: 'bonusVid', slot: 'S9'),
      ]);

      final album = buildAlbum(
        page,
        'MPREb_al',
        audioIds: const {'S1': 'wd9_QCH8Eq4'},
      );

      expect(album?.tracks.single.videoId, 'bonusVid');
    });

    test('leaves a row that states no type alone', () {
      final page = _albumPage([
        _row(title: 'Untyped', videoId: 'plainVid', type: null, slot: 'S1'),
      ]);

      final album = buildAlbum(
        page,
        'MPREb_al',
        audioIds: const {'S1': 'wd9_QCH8Eq4'},
      );

      expect(album?.tracks.single.videoId, 'plainVid');
    });

    test('a page with no shelf is not an album', () {
      expect(buildAlbum({'header': <String, dynamic>{}}, 'MPREb_al'), isNull);
    });
  });

  group('album pages', () {
    test('albumPlaysVideos reads the tracklist, not the carousels', () {
      final audioOnly = _albumPage(
        [
          _row(
            title: 'Blast',
            videoId: 'fV1edcP5NOE',
            type: _audio,
            slot: 'S7',
            playlistId: 'OLAK5uy_main',
          ),
        ],
        carousel: [
          {
            'musicResponsiveListItemRenderer': _row(
              title: 'A video somewhere else',
              videoId: 'otherVid',
              slot: 'S1',
            ),
          },
        ],
      );
      expect(albumPlaysVideos(audioOnly), isFalse);

      final withVideo = _albumPage([
        _row(title: 'Levitating', videoId: 'TUVcZfQe-Kw', slot: 'S4'),
      ]);
      expect(albumPlaysVideos(withVideo), isTrue);
    });

    test('albumAudioPlaylistId takes the release playlist the rows name', () {
      final page = _albumPage(
        [
          _row(
            title: "Don't Start Now",
            videoId: 'oygrmJFKYZY',
            slot: 'S1',
            playlistId: 'OLAK5uy_main',
          ),
        ],
        carousel: [
          {
            'musicTwoRowItemRenderer': {
              'title': {
                'runs': [
                  {'text': 'Some other album'},
                ],
              },
              'navigationEndpoint': {
                'watchEndpoint': {'playlistId': 'OLAK5uy_carousel'},
              },
            },
          },
        ],
      );

      expect(albumAudioPlaylistId(page), 'OLAK5uy_main');
    });

    test('albumAudioPlaylistId is null when the page names no release', () {
      final page = _albumPage([
        _row(title: 'Untyped', videoId: 'plainVid', slot: 'S1'),
      ]);

      expect(albumAudioPlaylistId(page), isNull);
    });
  });

  group('albumAudioIds', () {
    test('maps each slot to its audio id and skips the playlist videos', () {
      final playlist = _playlistPage([
        _row(
          title: 'Blast',
          videoId: 'fV1edcP5NOE',
          type: _audio,
          slot: 'S7',
        ),
        _row(title: 'A video', videoId: 'videoVid', slot: 'S8'),
        _row(title: 'No slot', videoId: 'slotless', type: _audio),
      ]);

      expect(albumAudioIds(playlist), {'S7': 'fV1edcP5NOE'});
    });
  });

  group('album()', () {
    test('swaps video rows for the release audio tracks', () async {
      final seen = <String?>[];
      final dio = mockDio((options) async {
        final body = jsonDecode(options.data as String) as Map<String, dynamic>;
        final browseId = body['browseId'] as String?;
        seen.add(browseId);
        if (browseId == 'MPREb_al') {
          return _envelope(
            _albumPage([
              _row(
                title: "Don't Start Now",
                videoId: 'oygrmJFKYZY',
                slot: 'S1',
                playlistId: 'OLAK5uy_main',
              ),
              _row(
                title: 'Blast',
                videoId: 'fV1edcP5NOE',
                type: _audio,
                slot: 'S7',
                playlistId: 'OLAK5uy_main',
              ),
            ]),
          );
        }
        if (browseId == 'VLOLAK5uy_main') {
          return _envelope(
            _playlistPage([
              _row(
                title: "Don't Start Now",
                videoId: 'wd9_QCH8Eq4',
                type: _audio,
                slot: 'S1',
              ),
              _row(
                title: 'Blast',
                videoId: 'fV1edcP5NOE',
                type: _audio,
                slot: 'S7',
              ),
            ]),
          );
        }

        return _envelope({
          'error': {'code': 404},
        });
      });
      final tube = InnerTube(dio: dio);

      final album = await tube.album('MPREb_al');

      expect(seen, ['MPREb_al', 'VLOLAK5uy_main']);
      expect(album?.tracks.map((t) => t.videoId), [
        'wd9_QCH8Eq4',
        'fV1edcP5NOE',
      ]);
    });

    test('an album already listing audio tracks costs one request', () async {
      final seen = <String?>[];
      final dio = mockDio((options) async {
        final body = jsonDecode(options.data as String) as Map<String, dynamic>;
        seen.add(body['browseId'] as String?);

        return _envelope(
          _albumPage([
            _row(
              title: 'Blast',
              videoId: 'fV1edcP5NOE',
              type: _audio,
              slot: 'S7',
              playlistId: 'OLAK5uy_main',
            ),
          ]),
        );
      });
      final tube = InnerTube(dio: dio);

      final album = await tube.album('MPREb_al');

      expect(seen, ['MPREb_al']);
      expect(album?.tracks.single.videoId, 'fV1edcP5NOE');
    });

    test(
      'a cover-only read keeps the page ids and costs one request',
      () async {
        final seen = <String?>[];
        final dio = mockDio((options) async {
          final body =
              jsonDecode(options.data as String) as Map<String, dynamic>;
          seen.add(body['browseId'] as String?);

          return _envelope(
            _albumPage([
              _row(
                title: "Don't Start Now",
                videoId: 'oygrmJFKYZY',
                slot: 'S1',
                playlistId: 'OLAK5uy_main',
              ),
            ]),
          );
        });
        final tube = InnerTube(dio: dio);

        final album = await tube.album('MPREb_al', audioTracks: false);

        expect(seen, ['MPREb_al']);
        expect(album?.tracks.single.videoId, 'oygrmJFKYZY');
      },
    );

    test('a release playlist that fails keeps the page as it came', () async {
      final dio = mockDio((options) async {
        final body = jsonDecode(options.data as String) as Map<String, dynamic>;
        if (body['browseId'] == 'MPREb_al') {
          return _envelope(
            _albumPage([
              _row(
                title: "Don't Start Now",
                videoId: 'oygrmJFKYZY',
                slot: 'S1',
                playlistId: 'OLAK5uy_main',
              ),
            ]),
          );
        }

        return _envelope({
          'error': {'code': 500},
        });
      });
      final tube = InnerTube(dio: dio);

      final album = await tube.album('MPREb_al');

      expect(album?.tracks.single.videoId, 'oygrmJFKYZY');
    });
  });
}
