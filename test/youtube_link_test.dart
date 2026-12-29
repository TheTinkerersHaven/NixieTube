// Parsing and routing for YouTube / YouTube Music links opened by the
// Android app.

import 'package:flutter_test/flutter_test.dart';
import 'package:nixietube/sys/youtube_link.dart';

void main() {
  group('parseYouTubeLink', () {
    test('plays a music.youtube.com watch link', () {
      final link = parseYouTubeLink(
        'https://music.youtube.com/watch?v=dQw4w9WgXcQ',
      );

      expect(link, isNotNull);
      expect(link?.videoId, 'dQw4w9WgXcQ');
      expect(link?.playlistId, isNull);
    });

    test('ignores the timestamp and other watch parameters', () {
      final link = parseYouTubeLink(
        'https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=42s&feature=share',
      );

      expect(link?.videoId, 'dQw4w9WgXcQ');
      expect(link?.playlistId, isNull);
    });

    test('opens a playlist from a playlist link', () {
      expect(
        parseYouTubeLink(
          'https://music.youtube.com/playlist?list=PL0x000000000000000',
        )?.playlistId,
        'PL0x000000000000000',
      );
      expect(
        parseYouTubeLink(
          'https://www.youtube.com/playlist?list=PL0x000000000000000',
        )?.playlistId,
        'PL0x000000000000000',
      );
    });

    test('reads a youtu.be id and its optional playlist', () {
      final link = parseYouTubeLink(
        'https://youtu.be/dQw4w9WgXcQ?list=PL0x000000000000000',
      );

      expect(link?.videoId, 'dQw4w9WgXcQ');
      expect(link?.playlistId, 'PL0x000000000000000');
    });

    test('accepts the mobile aliases and an upper-case host', () {
      expect(
        parseYouTubeLink('https://m.youtube.com/watch?v=dQw4w9WgXcQ')?.videoId,
        'dQw4w9WgXcQ',
      );
      expect(
        parseYouTubeLink('https://MUSIC.YouTube.COM/playlist?list=PL1')
            ?.playlistId,
        'PL1',
      );
    });

    test('names both when a watch link carries a list', () {
      final link = parseYouTubeLink(
        'https://music.youtube.com/watch?v=dQw4w9WgXcQ&list=PL0x000000000000000',
      );

      expect(link?.videoId, 'dQw4w9WgXcQ');
      expect(link?.playlistId, 'PL0x000000000000000');
    });

    test('a watch link without a video but with a list is a playlist', () {
      final link = parseYouTubeLink(
        'https://music.youtube.com/watch?list=PL0x000000000000000',
      );

      expect(link?.videoId, isNull);
      expect(link?.playlistId, 'PL0x000000000000000');
    });

    test('accepts http as well as https', () {
      expect(
        parseYouTubeLink('http://music.youtube.com/watch?v=dQw4w9WgXcQ')
            ?.videoId,
        'dQw4w9WgXcQ',
      );
    });

    test('ignores other hosts and unsupported paths', () {
      expect(
        parseYouTubeLink('https://example.com/watch?v=dQw4w9WgXcQ'),
        isNull,
      );
      expect(
        parseYouTubeLink('https://www.youtube.com/feed/trending'),
        isNull,
      );
      expect(parseYouTubeLink('https://www.youtube.com/channel/UC123'), isNull);
      expect(parseYouTubeLink('https://music.youtube.com/playlist'), isNull);
      expect(parseYouTubeLink('https://music.youtube.com/watch'), isNull);
    });

    test('ignores empty, null and malformed input', () {
      expect(parseYouTubeLink(null), isNull);
      expect(parseYouTubeLink(''), isNull);
      expect(parseYouTubeLink('https://youtu.be/'), isNull);
      expect(parseYouTubeLink('not a uri'), isNull);
    });
  });

  /// A handler that records what it is asked to do, using function
  /// tearoffs so the test lints stay quiet.
  YouTubeLinkHandler recordingHandler(
    List<String> played,
    List<String> opened,
  ) {
    Future<void> recordVideo(String id) async => played.add(id);
    void recordPlaylist(String id) => opened.add(id);

    return YouTubeLinkHandler(onVideo: recordVideo, onPlaylist: recordPlaylist);
  }

  group('YouTubeLinkHandler', () {
    test('plays a video link', () async {
      final played = <String>[];
      final opened = <String>[];
      final handler = recordingHandler(played, opened);

      await handler.handle('https://music.youtube.com/watch?v=dQw4w9WgXcQ');

      expect(played, ['dQw4w9WgXcQ']);
      expect(opened, isEmpty);
    });

    test('opens a playlist-only link', () async {
      final played = <String>[];
      final opened = <String>[];
      final handler = recordingHandler(played, opened);

      await handler.handle('https://music.youtube.com/playlist?list=PL1');

      expect(played, isEmpty);
      expect(opened, ['PL1']);
    });

    test('a watch link with a list plays the video', () async {
      final played = <String>[];
      final opened = <String>[];
      final handler = recordingHandler(played, opened);

      await handler.handle(
        'https://music.youtube.com/watch?v=dQw4w9WgXcQ&list=PL1',
      );

      expect(played, ['dQw4w9WgXcQ']);
      expect(opened, isEmpty);
    });

    test('ignores a non-YouTube link', () async {
      final played = <String>[];
      final opened = <String>[];
      final handler = recordingHandler(played, opened);

      await handler.handle('https://example.com/watch?v=dQw4w9WgXcQ');

      expect(played, isEmpty);
      expect(opened, isEmpty);
    });

    test('waits for an asynchronous play', () async {
      final played = <String>[];
      Future<void> record(String id) async {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        played.add(id);
      }

      void ignore(String _) {}

      final handler = YouTubeLinkHandler(onVideo: record, onPlaylist: ignore);

      await handler.handle('https://youtu.be/dQw4w9WgXcQ');

      expect(played, ['dQw4w9WgXcQ']);
    });
  });
}
