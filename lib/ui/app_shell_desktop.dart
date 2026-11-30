// Desktop application shell: the persistent left sidebar and the page.
// The window's player bar is added above this by [AppShell], so it is not
// part of the page tree.

import 'package:material_ui/material_ui.dart';

/// Desktop shell view: persistent navigation rail on the left,
/// content and floating banners in the middle, and pinned playback bar
/// at the bottom.
class AppShellDesktop extends StatelessWidget {
  const AppShellDesktop({
    super.key,
    required this.body,
    required this.navIndex,
    required this.onNavTap,
  });

  final Widget body;
  final int? navIndex;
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
