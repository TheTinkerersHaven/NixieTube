// Riverpod views over the app state.
//
// [appStateProvider] is the single owner of the interface state: [AppState]
// is a Notifier publishing an immutable [AppSnapshot] on every change.
// Commands go through `ref.read(appStateProvider.notifier)`, and widgets
// watch a domain provider below — each one selects one slice of the snapshot
// so a change in another domain never wakes it. Detail pages own their
// repositories and page state in their own providers.

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/state/app_snapshot.dart';

export 'app_snapshot.dart';

/// The app's interface state, owned by Riverpod.
final appStateProvider = NotifierProvider<AppState, AppSnapshot>(
  AppState.new,
);

/// The live settings domain; select a field to rebuild only when it changes.
final configStateProvider = Provider<ConfigSnapshot>(
  (ref) => ref.watch(appStateProvider.select((s) => s.config)),
);

/// The account and sign-in domain.
final accountStateProvider = Provider<AccountSnapshot>(
  (ref) => ref.watch(appStateProvider.select((s) => s.account)),
);

/// The library domain: playlists, liked songs, followed artists and recent
/// listening history.
final libraryStateProvider = Provider<LibrarySnapshot>(
  (ref) => ref.watch(appStateProvider.select((s) => s.library)),
);

/// The home and quick-picks domain.
final homeStateProvider = Provider<HomeSnapshot>(
  (ref) => ref.watch(appStateProvider.select((s) => s.home)),
);

/// The app-updates domain.
final updatesStateProvider = Provider<UpdatesSnapshot>(
  (ref) => ref.watch(appStateProvider.select((s) => s.updates)),
);

/// The shell and offline domain.
final appShellStateProvider = Provider<AppShellSnapshot>(
  (ref) => ref.watch(appStateProvider.select((s) => s.shell)),
);

/// The Now Playing UI domain.
final nowPlayingUiStateProvider = Provider<NowPlayingUiSnapshot>(
  (ref) => ref.watch(appStateProvider.select((s) => s.nowPlaying)),
);

/// The lyrics domain.
final lyricsStateProvider = Provider<LyricsSnapshot>(
  (ref) => ref.watch(appStateProvider.select((s) => s.lyrics)),
);

/// The playlist dialog domain.
final playlistDialogStateProvider = Provider<PlaylistDialogSnapshot>(
  (ref) => ref.watch(appStateProvider.select((s) => s.playlistDialog)),
);

/// The artwork generation domain.
final artworkTicksProvider = Provider<ArtworkTicks>(
  (ref) => ref.watch(appStateProvider.select((s) => s.artworkTicks)),
);

/// The channels the account follows, as a read-only set.
final subscribedChannelsProvider = Provider<Set<String>>(
  (ref) => ref.watch(appStateProvider.select((s) => s.subscribedChannels)),
);

/// The cover-palette refresh counter: a palette change rebuilds only the
/// widgets watching this value.
final paletteTickProvider = Provider<int>(
  (ref) => ref.watch(appStateProvider.select((s) => s.paletteTick)),
);

/// The progress-only update counter: position polling bumps it, and only
/// the watchers of this value rebuild.
final progressTickProvider = Provider<int>(
  (ref) => ref.watch(appStateProvider.select((s) => s.progressTick)),
);

/// The volume-only update counter: a volume change bumps it without waking
/// unrelated domains.
final volumeTickProvider = Provider<int>(
  (ref) => ref.watch(appStateProvider.select((s) => s.volumeTick)),
);

/// The liked-list revision: an open liked page listens so it refreshes when
/// the library changes.
final likedRevisionProvider = Provider<int>(
  (ref) => ref.watch(appStateProvider.select((s) => s.likedRevision)),
);

/// The playlist-membership revision: an open playlist listens so it
/// refreshes when rows are added or removed.
final playlistRevisionProvider = Provider<int>(
  (ref) => ref.watch(appStateProvider.select((s) => s.playlistRevision)),
);

/// The lyrics sheet's view, rebuilt only when the chain's fields change.
final lyricsUiProvider = Provider<LyricsUiState>(
  (ref) => ref.watch(appStateProvider.select((s) => s.lyricsUi)),
);
