// The shell's navigator: one route per navigation entry.
//
// The app's screens are real pages instead of a widget swapped into one
// slot, so back pops the top page — a tap on a back button, a system back
// gesture, or the Android predictive-back preview the platform drives
// while the finger is still down. The page underneath keeps its state,
// so returning to it shows what the user left.

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/motion.dart';
import 'package:nixietube/ui/screens/album_detail_screen.dart';
import 'package:nixietube/ui/screens/artist_playlist_detail_screen.dart';
import 'package:nixietube/ui/screens/home_screen.dart';
import 'package:nixietube/ui/screens/library_screen.dart';
import 'package:nixietube/ui/screens/offline_screen.dart';
import 'package:nixietube/ui/screens/search_screen.dart';
import 'package:nixietube/ui/screens/settings_screen.dart';
import 'package:nixietube/ui/state/app_state_provider.dart';

/// The [Page] for one navigation entry.
///
/// The [Navigator] keys the route on [NavEntry.id] and reports a pop of a
/// page-based route through `onDidRemovePage`, which is how a system back
/// press gets back into the navigation stack.
class NavScreenPage extends Page<void> implements MotionRouteSettings {
  /// Creates the page for a single navigation entry.
  const NavScreenPage({required super.key, required this.entry});

  /// The entry this page shows, which is also where the route's key and its
  /// motion pattern come from.
  final NavEntry entry;

  /// A detail page is one level down the hierarchy, so it arrives along the
  /// shared axis — in from the end, the way a forward-and-backward move goes
  /// — while a root screen has no relationship with the one before it and
  /// fades through instead.
  @override
  MotionPattern get motionPattern => entry.screen == Screen.detail
      ? MotionPattern.forwardBackward
      : MotionPattern.fadeThrough;

  @override
  Route<void> createRoute(BuildContext context) => MaterialPageRoute<void>(
    settings: this,
    builder: (_) => NavScreenView(entry: entry),
  );
}

/// The screen of one entry, behind the gate that keeps a route from
/// popping while an overlay covers it.
///
/// The overlays (the phone's Now Playing view, fullscreen lyrics) are
/// drawn above the navigator but are not routes, so the page under them
/// has to refuse the pop: without it a back gesture would throw away the
/// page the user is still looking past, and the overlay would outlive its
/// screen.
class NavScreenView extends ConsumerWidget {
  /// Creates the view of a single navigation entry.
  const NavScreenView({super.key, required this.entry});

  /// The entry whose screen is built inside this page.
  final NavEntry entry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final covered = ref.watch(
      nowPlayingUiStateProvider.select((s) => s.nowOpen || s.lyricsFull),
    );
    // A page that is not on top is still built (that is what makes going
    // back instant) but must not keep animating behind the page above
    // it: shimmering skeletons and scroll physics would burn frames on
    // something nobody can see.
    final onTop = ModalRoute.of(context)?.isCurrent ?? true;
    final offline = ref.watch(
      appShellStateProvider.select((s) => s.offline),
    );

    return PopScope(
      canPop: !covered,
      child: TickerMode(
        enabled: onTop,
        // The page carries its own base colour, so a push moves a whole
        // page — background included — instead of sliding one page's
        // elements over another's. Screens that paint their own wash
        // (home's gradient, the library and detail washes) still do; this
        // is the colour that used to sit behind them, static, outside the
        // navigator. A Material rather than a ColoredBox: it gives the
        // page's ink somewhere to paint, which a bare colour box between a
        // ListTile and its Material ancestor would hide.
        child: Material(
          color: Theme.of(context).scaffoldBackgroundColor,
          child: _screenFor(entry, offline: offline),
        ),
      ),
    );
  }
}

Widget _screenFor(NavEntry entry, {required bool offline}) {
  // Offline, the three roots are the downloaded library; Settings and an
  // already-open detail page keep their own pages.
  if (offline) {
    switch (entry.screen) {
      case Screen.home:
        return const OfflineBrowser(tab: OfflineTab.home);
      case Screen.search:
        return const OfflineBrowser(tab: OfflineTab.search);
      case Screen.library:
        return const OfflineBrowser(tab: OfflineTab.library);
      case Screen.settings:
      case Screen.detail:
        break;
    }
  }
  switch (entry.screen) {
    case Screen.home:
      return const HomeScreen();
    case Screen.search:
      return const SearchScreen();
    case Screen.library:
      return const LibraryScreen();
    case Screen.settings:
      return const SettingsScreen();
    case Screen.detail:
      final item = entry.detail;
      if (item == null) return const SizedBox.shrink();
      if (item.browseId.startsWith('MPRE')) {
        return AlbumDetailScreen(item: item);
      }
      return ArtistPlaylistDetailScreen(item: item);
  }
}
