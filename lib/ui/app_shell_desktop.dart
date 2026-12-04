// Desktop application shell: the persistent left sidebar and the page.
// The window's player bar is added above this by [AppShell], so it is not
// part of the page tree.

import 'package:material_ui/material_ui.dart';

/// Desktop shell view: persistent navigation rail on the left,
/// content and floating banners in the middle, and pinned playback bar
/// at the bottom.
class AppShellDesktop extends StatelessWidget {
  /// Creates the shell around [body], with the rail highlighting [navIndex].
  const AppShellDesktop({
    super.key,
    required this.body,
    required this.navIndex,
    required this.onNavTap,
  });

  /// The page shown beside the rail; it fills the rest of the window's width.
  final Widget body;

  /// The rail destination to highlight, or null when no top-level tab is the
  /// current one.
  final int? navIndex;

  /// Called with the widget's context and the chosen destination's index when
  /// the user taps the rail.
  final void Function(BuildContext context, int index) onNavTap;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        NavigationRail(
          selectedIndex: navIndex,
          onDestinationSelected: (i) => onNavTap(context, i),
          labelType: NavigationRailLabelType.all,
          destinations: const [
            NavigationRailDestination(
              icon: Icon(Icons.home_rounded),
              label: Text('Home'),
            ),
            NavigationRailDestination(
              icon: Icon(Icons.search_rounded),
              label: Text('Search'),
            ),
            NavigationRailDestination(
              icon: Icon(Icons.library_music_rounded),
              label: Text('Library'),
            ),
          ],
        ),
        Expanded(child: body),
      ],
    );
  }
}
