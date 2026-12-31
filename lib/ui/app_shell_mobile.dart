// Mobile application shell: bottom NavigationBar and floating mini-player bar above it.

import 'package:material_ui/material_ui.dart';

import 'package:nixietube/ui/theme.dart';
import 'package:nixietube/ui/widgets/player_bar_mobile.dart';

/// Mobile shell view: full-width content with bottom NavigationBar
/// and a collapsible mini-player bar hovering above it.
class AppShellMobile extends StatelessWidget {
  /// Creates the shell around [body], with the navigation bar highlighting
  /// [navIndex].
  const AppShellMobile({
    super.key,
    required this.body,
    required this.navIndex,
    required this.onNavTap,
  });

  /// The page shown above the player bar; it fills the whole screen so that
  /// in-screen positioned widgets measure from the real bottom edge.
  final Widget body;

  /// The navigation destination to highlight, or null when no top-level tab
  /// is the current one.
  final int? navIndex;

  /// Called with the widget's context and the chosen destination's index when
  /// the user taps the navigation bar.
  final void Function(BuildContext context, int index) onNavTap;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        // The body fills the full screen so in-screen positioned widgets
        // (like the library FAB) measure from the real bottom edge. Its
        // scrolling lists already pad by playerBarClearance, so their
        // ends still clear the player bar and the navigation bar.
        body,
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // The mini player sits above the navigation bar, never on
              // top of it: the bar's surface starts underneath, so the
              // two read as two stacked rows instead of one tall block.
              const PlayerBarMobile(),
              // The shell fills the window, so the status bar's top inset
              // is already handled per screen: drop it here, or the
              // NavigationBar's SafeArea adds it again above the icons and
              // makes the bar unnaturally tall. The bottom view padding is
              // kept so the bar clears the gesture pill.
              MediaQuery.removePadding(
                context: context,
                removeTop: true,
                child: ClipRRect(
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(ExpressiveCorners.largeIncreased),
                  ),
                  child: NavigationBar(
                    height: mobileNavHeight,
                    maintainBottomViewPadding: true,
                    selectedIndex: navIndex ?? 0,
                    onDestinationSelected: (i) => onNavTap(context, i),
                    destinations: const [
                      NavigationDestination(
                        icon: Icon(Icons.home_rounded),
                        label: 'Home',
                      ),
                      NavigationDestination(
                        icon: Icon(Icons.search_rounded),
                        label: 'Search',
                      ),
                      NavigationDestination(
                        icon: Icon(Icons.library_music_rounded),
                        label: 'Library',
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
