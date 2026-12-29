// The production scope shape: bootstrap's root provides every provider the
// shell reads and [NixieTubeApp] renders without its own nested scope
// ([provideScope] false), so the tree has one authoritative scope. The
// second test pins the standalone path: a [NixieTubeApp] under a partial
// scope still builds its own, which is what the default enables.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nixietube/main.dart';
import 'package:nixietube/sys/discord.dart';
import 'package:nixietube/sys/lastfm.dart';
import 'package:nixietube/sys/mpris.dart';
import 'package:nixietube/ui/app.dart';
import 'package:nixietube/ui/screens/search_screen.dart';
import 'package:nixietube/ui/state/album_detail_providers.dart';
import 'package:nixietube/ui/state/app_messages.dart';
import 'package:nixietube/ui/state/app_state_provider.dart';
import 'package:nixietube/ui/state/artist_playlist_providers.dart';

import 'package:nixietube/ui/state/service_providers.dart';

import 'fakes.dart';

void main() {
  testWidgets('the root scope alone serves the shell and navigation', (
    tester,
  ) async {
    final tube = FakeTube();
    addTearDown(tube.close);
    final state = await bootAppState(tube: tube);
    final mpris = MprisService(controller: state.player);
    addTearDown(mpris.dispose);
    final DiscordPresenceBase discord = DiscordPresence();
    addTearDown(discord.dispose);
    final lastfm = LastFmService(config: state.config);
    addTearDown(lastfm.dispose);

    await tester.pumpWidget(
      ProviderScope(
        // What bootstrap's root scope provides: every provider the shell
        // reads, with the app root rendering without a nested scope.
        retry: (retryCount, error) => null,
        overrides: [
          appStateProvider.overrideWith(() => state),
          appMessagesProvider.overrideWith(AppMessages.new),
          mprisServiceProvider.overrideWithValue(mpris),
          discordServiceProvider.overrideWithValue(discord),
          lastfmServiceProvider.overrideWithValue(lastfm),
          albumDetailRepositoryProvider.overrideWithValue(
            AlbumDetailRepository(tube: tube),
          ),
          artistDetailRepositoryProvider.overrideWithValue(
            ArtistDetailRepository(tube: tube),
          ),
          playlistDetailRepositoryProvider.overrideWithValue(
            PlaylistDetailRepository(
              tube: tube,
              library: state.api,
              likedDetail: state.likedPlaylistDetail,
              playlistRow: state.playlistRow,
            ),
          ),
          playerControllerProvider.overrideWithValue(state.player),
          ratingsServiceProvider.overrideWithValue(state.rating),
        ],
        child: NixieTubeApp(
          mpris: mpris,
          discord: discord,
          lastfm: lastfm,
          provideScope: false,
        ),
      ),
    );

    await tester.pump();
    expect(find.byType(AppShell), findsOneWidget);
    expect(find.text('Search for music to start playing'), findsOneWidget);

    // Navigation goes through the root scope's stack.
    await tester.tap(find.text('Search').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(SearchScreen), findsOneWidget);
  });

  testWidgets('standalone NixieTubeApp keeps its own scope', (tester) async {
    final tube = FakeTube();
    addTearDown(tube.close);
    final state = await bootAppState(tube: tube);
    final mpris = MprisService(controller: state.player);
    addTearDown(mpris.dispose);
    final DiscordPresenceBase discord = DiscordPresence();
    addTearDown(discord.dispose);
    final lastfm = LastFmService(config: state.config);
    addTearDown(lastfm.dispose);

    await tester.pumpWidget(
      ProviderScope(
        // A partial scope, as the standalone tests use: the app root's own
        // scope supplies the rest.
        overrides: [
          appStateProvider.overrideWith(() => state),
          playerControllerProvider.overrideWithValue(state.player),
        ],
        child: NixieTubeApp(
          mpris: mpris,
          discord: discord,
          lastfm: lastfm,
        ),
      ),
    );

    await tester.pump();
    expect(find.byType(AppShell), findsOneWidget);
  });
}
