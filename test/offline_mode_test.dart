// Offline mode: what counts as "no network", entering the offline interface
// when a home load finds none, and leaving it again.

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nixietube/core/innertube/account_library.dart';
import 'package:nixietube/core/innertube/inner_tube.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/ui/app_state.dart';

import 'fakes.dart';

/// A tube whose home feed throws [failure] while it is set, and answers
/// empty once it is null.
class _HomeTube extends InnerTube {
  DioExceptionType? failure = DioExceptionType.connectionError;

  @override
  Future<({List<Shelf> shelves, List<String> moods})> home() async {
    final type = failure;
    if (type != null) {
      throw DioException(
        requestOptions: RequestOptions(path: 'browse'),
        type: type,
      );
    }

    return (shelves: <Shelf>[], moods: <String>[]);
  }

  @override
  Future<List<Shelf>> explore() async => const [];

  @override
  Future<({String? country, List<Track> tracks})> charts() async =>
      (country: null, tracks: <Track>[]);
}

/// A library double that answers nothing while [online] is false — the
/// state a start with no connection leaves it in — and a playlist once it
/// is true.
class _ReconnectLibrary extends AccountLibrary {
  bool online = false;
  int reads = 0;

  @override
  Future<List<AccountPlaylist>?> playlists() async {
    reads++;
    if (!online) return null;

    return const [
      AccountPlaylist(id: 'PL1', title: 'Road trip', itemCount: 3),
    ];
  }

  @override
  Future<List<Track>?> recentActivity({int max = 30}) async =>
      online ? const [] : null;

  @override
  Future<List<BrowseItem>?> subscriptions({int max = 50}) async =>
      online ? const [] : null;

  @override
  Future<List<Track>?> likedVideos({int max = 2000}) async =>
      online ? const [] : null;

  @override
  Future<String?> accountAvatar() async => null;
}

/// A tube that reaches nothing while [online] is false, and answers a name
/// and an empty feed once it is true.
class _ReconnectTube extends InnerTube {
  bool online = false;

  DioException get _dead => DioException(
    requestOptions: RequestOptions(path: 'browse'),
    type: DioExceptionType.connectionError,
  );

  @override
  Future<String?> accountName() async {
    if (!online) throw _dead;

    return 'Ada';
  }

  @override
  Future<({List<Shelf> shelves, List<String> moods})> home() async {
    if (!online) throw _dead;

    return (shelves: <Shelf>[], moods: <String>[]);
  }

  @override
  Future<List<Shelf>> explore() async => const [];

  @override
  Future<({String? country, List<Track> tracks})> charts() async =>
      (country: null, tracks: <Track>[]);

  @override
  Future<({Map<String, int> counts, List<Track> tracks})?> historySnapshot({
    int maxItems = 500,
  }) async => online ? (counts: <String, int>{}, tracks: <Track>[]) : null;

  @override
  Future<String?> fetchSessionToken() async => null;

  @override
  Future<LoginCheck> verifyLogin() async => LoginCheck.ok;

  @override
  Future<List<Thumbnail>> playlistArtwork(
    String browseId, {
    String? params,
  }) async => const [];
}

void main() {
  test('a dead connection is a network error, a server answer is not', () {
    final request = RequestOptions(path: 'browse');
    expect(
      isNetworkError(
        DioException(
          requestOptions: request,
          type: DioExceptionType.connectionError,
        ),
      ),
      isTrue,
    );
    expect(
      isNetworkError(
        DioException(
          requestOptions: request,
          type: DioExceptionType.connectionTimeout,
        ),
      ),
      isTrue,
    );
    // The server answered: a different problem, not a missing network.
    expect(
      isNetworkError(
        DioException(
          requestOptions: request,
          type: DioExceptionType.badResponse,
        ),
      ),
      isFalse,
    );
    expect(isNetworkError(const FormatException()), isFalse);
  });

  test('a home load with no network enters the offline interface', () async {
    final tube = _HomeTube();
    addTearDown(tube.close);
    final state = await bootAppState(tube: tube);
    expect(state.offline, isFalse);

    await state.loadHome();

    expect(state.offline, isTrue);
  });

  test('a server error does not enter it', () async {
    final tube = _HomeTube()..failure = DioExceptionType.badResponse;
    addTearDown(tube.close);
    final state = await bootAppState(tube: tube);

    await state.loadHome();

    expect(state.offline, isFalse);
  });

  test('going offline enters the interface, going online leaves it', () async {
    final tube = _HomeTube()..failure = null;
    addTearDown(tube.close);
    final state = await bootAppState(tube: tube);

    state.goOffline();
    expect(state.offline, isTrue);

    state.goOnline();
    expect(state.offline, isFalse);
    // The home load it kicks off answers, so nothing puts it back.
    await pumpEventQueue();
    expect(state.offline, isFalse);
  });

  test('going online reads the account and the library again', () async {
    final tube = _ReconnectTube();
    final library = _ReconnectLibrary();
    addTearDown(tube.close);
    final state = await bootAppState(tube: tube);
    state.libraryOverride = library;
    await state.config.setCredential('cookie', 'SAPISID=abc123');
    await state.loadAuth();
    await pumpEventQueue();
    // The session is restored and the profile read behind it was refused:
    // the greeting wears the placeholder name.
    expect(state.hasCookieSession, isTrue);
    expect(state.account, 'YouTube Music account');

    await state.loadLibrary();
    await state.loadHome();
    expect(state.offline, isTrue);
    expect(state.playlists, isEmpty);

    // The connection is back.
    tube.online = true;
    library.online = true;
    state.goOnline();
    await pumpEventQueue();

    expect(state.offline, isFalse);
    expect(state.account, 'Ada');
    expect(state.playlists.map((p) => p.title), contains('Road trip'));
  });

  test(
    'a library read that answered nothing frees the discover rail',
    () async {
      final tube = _ReconnectTube()..online = true;
      final library = _ReconnectLibrary();
      addTearDown(tube.close);
      final state = await bootAppState(tube: tube);
      state.libraryOverride = library;

      await state.loadLibrary();
      await pumpEventQueue();

      // The slots answered nothing, so Discover had no seeds — but its slot
      // was opened by the library load and must close all the same.
      expect(state.quickPicksLoading, isFalse);
      expect(state.discoverLoading, isFalse);
    },
  );
}
