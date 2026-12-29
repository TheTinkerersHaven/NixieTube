// Tests for the album info dialog: the facts it lists (year, type, tracks,
// artist), the article and genres the metadata sources add, the release
// details, and the empty state when an album carries nothing.

import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/database/local_cache.dart';
import 'package:nixietube/sys/deezer.dart';
import 'package:nixietube/sys/facts.dart';
import 'package:nixietube/sys/musicbrainz.dart';
import 'package:nixietube/sys/theaudiodb.dart';
import 'package:nixietube/sys/wikipedia.dart';
import 'package:nixietube/ui/state/service_providers.dart';
import 'package:nixietube/ui/widgets/album_info.dart';

import 'mock_dio.dart';

/// Pumps spent letting a chain of lookups settle.
const _settlePumps = 4;

/// Milliseconds one of those pumps advances.
const _settleStepMs = 20;

/// A facts service whose four sources all answer through one scripted Dio,
/// backed by an isolated in-memory SQLite cache.
FactsService _facts(Future<(int, Object)> Function(RequestOptions) onRequest) {
  final cache = LocalCache.inMemory();
  addTearDown(cache.close);
  final dio = mockDio(onRequest);

  return FactsService(
    musicbrainz: MusicBrainzService(dio: dio, minInterval: Duration.zero),
    wikipedia: WikipediaService(dio: dio),
    audioDb: TheAudioDbService(dio: dio),
    deezer: DeezerService(dio: dio),
    localCache: cache,
  );
}

/// A facts service whose sources all answer 404: the dialog renders what the
/// album page itself carries.
FactsService _silentFacts() => _facts((_) async => (404, ''));

/// Pumps until every lookup the dialog started has settled.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < _settlePumps; i++) {
    await tester.pump(const Duration(milliseconds: _settleStepMs));
  }
}

Widget _host(Widget view, {FactsService? facts}) {
  final app = MaterialApp(home: Scaffold(body: view));

  return ProviderScope(
    overrides: [
      if (facts != null) factsServiceProvider.overrideWithValue(facts),
    ],
    child: app,
  );
}

void main() {
  const album = AlbumDetail(
    title: 'Random Access Memories',
    subtitle: 'Album · Daft Punk · 2013',
    description: 'The fourth studio album by Daft Punk.',
    thumbnails: [],
    tracks: [
      Track(videoId: 'a', title: 'One', durationSec: 60),
      Track(videoId: 'b', title: 'Two', durationSec: 90),
    ],
    kind: ReleaseKind.album,
    year: '2013',
    artist: ArtistRef('Daft Punk', browseId: 'UCdaft'),
  );

  testWidgets('album facts render', (tester) async {
    await tester.pumpWidget(
      _host(
        AlbumInfoView(album: album, artist: album.artist),
        facts: _silentFacts(),
      ),
    );
    await _settle(tester);

    // YouTube Music description as the About section.
    expect(find.text('About'), findsOneWidget);
    expect(find.text('The fourth studio album by Daft Punk.'), findsOneWidget);
    // Facts: each row appears exactly once (no header duplication).
    expect(find.text('Year'), findsOneWidget);
    expect(find.text('2013'), findsOneWidget);
    expect(find.text('Type'), findsOneWidget);
    expect(find.text('Album'), findsOneWidget);
    expect(find.text('Tracks'), findsOneWidget);
    expect(find.text('2 songs · 2 min'), findsOneWidget);
    expect(find.text('Artist'), findsOneWidget);
    expect(find.text('Daft Punk'), findsOneWidget);
  });

  testWidgets('facts render once when the sources answer', (tester) async {
    // A Dio whose handler blocks until the test unblocks it: the album
    // facts render while the lookup is pending, then the rebuild that
    // applies the answer must not re-append them.
    final pending = Completer<void>();
    final facts = _facts((options) async {
      await pending.future;

      return (404, '');
    });

    await tester.pumpWidget(
      _host(
        AlbumInfoView(album: album, artist: album.artist),
        facts: facts,
      ),
    );
    await tester.pump();
    // The album facts render while the lookup is pending.
    expect(find.text('Year'), findsOneWidget);
    expect(find.text('Tracks'), findsOneWidget);
    expect(find.text('2 songs · 2 min'), findsOneWidget);

    // Unblock the lookup; the rebuild must not duplicate the facts.
    pending.complete();
    await _settle(tester);
    expect(find.text('Year'), findsOneWidget);
    expect(find.text('Type'), findsOneWidget);
    expect(find.text('Tracks'), findsOneWidget);
    expect(find.text('Artist'), findsOneWidget);
    expect(find.text('2 songs · 2 min'), findsOneWidget);
  });

  testWidgets('album without any metadata falls back to empty state', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: AlbumInfoView(
            album: AlbumDetail(
              title: 'Mystery',
              subtitle: '',
              description: '',
              thumbnails: [],
              tracks: [],
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('No info available.'), findsOneWidget);
  });

  testWidgets('the article and genres render once the sources answer', (
    tester,
  ) async {
    // An album with no YouTube Music description relies on the sources for
    // its About section: Wikipedia writes it, Deezer files the genres. Both
    // must appear exactly once after the answer lands.
    const bare = AlbumDetail(
      title: 'Random Access Memories',
      subtitle: 'Album · Daft Punk · 2013',
      description: '',
      thumbnails: [],
      tracks: [Track(videoId: 'a', title: 'One', durationSec: 60)],
      kind: ReleaseKind.album,
      year: '2013',
      artist: ArtistRef('Daft Punk', browseId: 'UCdaft'),
    );
    final facts = _facts((options) async {
      final host = options.uri.host;
      if (host == 'api.deezer.com') {
        if (options.uri.path.endsWith('/search/album')) {
          return (
            200,
            jsonEncode({
              'data': [
                {'id': 7, 'title': 'Random Access Memories'},
              ],
            }),
          );
        }

        return (
          200,
          jsonEncode({
            'title': 'Random Access Memories',
            'genres': {
              'data': [
                {'name': 'Electronic'},
                {'name': 'Disco'},
              ],
            },
          }),
        );
      }
      if (host == 'en.wikipedia.org' && options.uri.path == '/w/api.php') {
        return (
          200,
          jsonEncode({
            'query': {
              'search': [
                {'title': 'Random Access Memories'},
              ],
            },
          }),
        );
      }
      if (host == 'en.wikipedia.org') {
        return (
          200,
          jsonEncode({
            'type': 'standard',
            'title': 'Random Access Memories',
            'extract': 'A landmark record.',
            'content_urls': {
              'desktop': {'page': 'https://en.wikipedia.org/wiki/RAM'},
            },
          }),
        );
      }

      return (404, '');
    });

    await tester.pumpWidget(
      _host(
        AlbumInfoView(album: bare, artist: bare.artist),
        facts: facts,
      ),
    );
    await _settle(tester);

    expect(find.text('A landmark record.'), findsOneWidget);
    expect(find.text('About'), findsOneWidget);
    expect(find.text('Genres'), findsOneWidget);
    expect(find.text('Electronic, Disco'), findsOneWidget);
    // The facts are still single after the rebuild.
    expect(find.text('Year'), findsOneWidget);
    expect(find.text('Type'), findsOneWidget);
    expect(find.text('Tracks'), findsOneWidget);
    expect(find.text('Artist'), findsOneWidget);
  });

  testWidgets('release details render once the catalogue answers', (
    tester,
  ) async {
    final facts = _facts((options) async {
      if (options.uri.host != 'musicbrainz.org') return (404, '');

      return (
        200,
        jsonEncode({
          'releases': [
            {'title': 'Random Access Memories', 'date': '2023-05-12'},
            {
              'title': 'Random Access Memories',
              'date': '2013-05-17',
              'country': 'GB',
              'label-info': [
                {
                  'label': {'name': 'Columbia'},
                },
              ],
              'release-group': {'primary-type': 'Album'},
            },
          ],
        }),
      );
    });

    await tester.pumpWidget(
      _host(
        AlbumInfoView(album: album, artist: album.artist),
        facts: facts,
      ),
    );
    await _settle(tester);

    expect(find.text('Released'), findsOneWidget);
    expect(find.text('17 May 2013'), findsOneWidget);
    expect(find.text('Label'), findsOneWidget);
    expect(find.text('Columbia'), findsOneWidget);
    expect(find.text('Country'), findsOneWidget);
    expect(find.text('GB'), findsOneWidget);
  });
}
