// The navigation stack as a watched provider.
//
// [AppState] owns the [NavigationController] and publishes its snapshot on
// every navigation; this provider selects that slice, so the shell and the
// detail pages rebuild on navigation and nothing else.

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:nixietube/ui/state/app_state_provider.dart';

/// The current navigation stack: screen, detail item, where back returns to
/// and the stack itself.
final navigationProvider = Provider<NavigationSnapshot>(
  (ref) => ref.watch(appStateProvider.select((s) => s.navigation)),
);
