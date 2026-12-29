// The offline interface: Home, Search and Library all read the downloaded
// songs, and playing one fills the queue from the downloads alone.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/artwork/artwork_store.dart';
import 'package:nixietube/core/innertube/stream_resolver.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/core/player/audio_cache.dart';
import 'package:nixietube/core/player/downloads.dart';
import 'package:nixietube/core/player/player_controller.dart';
import 'package:nixietube/sys/sys_config.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/screens/offline_screen.dart';
import 'package:nixietube/ui/state/app_state_provider.dart';
import 'package:nixietube/ui/state/player_providers.dart'
    show playerControllerProvider;

import 'fakes.dart';

const _one = Track(
  videoId: 'v1',
  title: 'First Song',
  artists: [ArtistRef('Artist X')],
  album: AlbumRef('Album A'),
);
const _two = Track(
  videoId: 'v2',
  title: 'Second Song',
  artists: [ArtistRef('Artist Y')],
  album: AlbumRef('Album B'),
);

/// Boots a state whose download store holds [tracks] as complete downloads,
/// and shows the offline browser on [tab].
Future<AppState> _boot(
  WidgetTester tester, {
  required List<Track> tracks,
  OfflineTab tab = OfflineTab.home,
}) async {
  final dir = Directory.systemTemp.createTempSync('nt-offline-screen');
  addTearDown(() => dir.deleteSync(recursive: true));
  final downloadsDir = Directory('${dir.path}/downloads')..createSync();
  for (final track in tracks) {
    File('${downloadsDir.path}/${track.videoId}.audio')
        .writeAsBytesSync(const [1, 2, 3, 4]);
    File('${downloadsDir.path}/${track.videoId}.audio.json')
        .writeAsStringSync(jsonEncode(track.toJson()));
  }
  final cache = AudioCache(
    resolveUrl: (_) async => null,
    dirPath: '${dir.path}/cache',
    downloadsDirPath: downloadsDir.path,
  );
  addTearDown(cache.close);
  final downloads = Downloads(cache);
  addTearDown(downloads.dispose);
  final tube = FakeTube();
  addTearDown(tube.close);
  final player = PlayerController(
    engine: FakeEngine(),
    tube: tube,
    resolveStream: (id) async =>
        ResolvedStream(url: 'https://x/$id', bitrate: 1),
    configDirPath: dir.path,
  );
  addTearDown(player.dispose);
  final art = ArtworkStore(cacheDirPath: '${dir.path}/art');
  addTearDown(art.close);
  final state = AppState(
    tube: tube,
    player: player,
    art: art,
    config: SysConfig(configPath: '${dir.path}/config.properties'),
    openUrl: (_) async {},
    downloads: downloads,
  );
  addTearDown(state.dispose);

  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        appStateProvider.overrideWith(() => state),
        playerControllerProvider.overrideWithValue(state.player),
      ],
      child: MaterialApp(
        home: Scaffold(body: OfflineBrowser(tab: tab)),
      ),
    ),
  );
  await tester.pump();

  return state;
}

void main() {
  testWidgets('home lists the downloads and plays one', (tester) async {
    final state = await _boot(tester, tracks: [_one, _two]);

    expect(find.text('Offline'), findsOneWidget);
    expect(find.text('Recently saved'), findsOneWidget);
    expect(find.text('First Song'), findsOneWidget);
    expect(find.text('Second Song'), findsOneWidget);
    // The albums section groups them.
    expect(find.text('Albums'), findsOneWidget);
    expect(find.text('Album A'), findsOneWidget);

    await tester.tap(find.text('First Song'));
    await tester.pump();

    // From the downloads: the tapped song plays, the rest queue behind it.
    expect(state.player.state.current?.videoId, 'v1');
    expect(
      state.player.state.queue.map((t) => t.videoId),
      containsAll(['v1', 'v2']),
    );
    // The playing ticker is a periodic timer: stop it before the pending-
    // timer check, which runs before the teardowns, and let the enrichment
    // timers a play kicks off retire first.
    await tester.pump(const Duration(seconds: 40));
    state.player.dispose();
    await tester.pump();
  });

  testWidgets('search filters the downloads', (tester) async {
    await _boot(tester, tracks: [_one, _two], tab: OfflineTab.search);

    await tester.enterText(find.byType(TextField), 'second');
    await tester.pump();

    expect(find.text('Second Song'), findsOneWidget);
    expect(find.text('First Song'), findsNothing);
    expect(find.textContaining('Nothing downloaded matches'), findsNothing);
  });

  testWidgets('search says when nothing matches', (tester) async {
    await _boot(tester, tracks: [_one], tab: OfflineTab.search);

    await tester.enterText(find.byType(TextField), 'zzz');
    await tester.pump();

    expect(find.textContaining('Nothing downloaded matches'), findsOneWidget);
  });

  testWidgets('library offers only the categories that have songs', (
    tester,
  ) async {
    await _boot(tester, tracks: [_one], tab: OfflineTab.library);

    // The library is a strip of tabs over the shelves that hold something,
    // as the online one is over playlists and artists.
    expect(find.text('Songs'), findsWidgets);
    expect(find.text('Albums'), findsWidgets);
    // No playlist was downloaded.
    expect(find.text('Playlists'), findsNothing);
    expect(find.text('Artists'), findsWidgets);
  });

  testWidgets('an empty download store says so', (tester) async {
    await _boot(tester, tracks: const []);

    expect(find.text('Nothing downloaded yet'), findsOneWidget);
    expect(find.text('Go online'), findsWidgets);
  });
}
