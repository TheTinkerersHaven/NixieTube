// The search screen's state as a watched provider.
//
// [AppState] owns the search controller and publishes its snapshot on every
// search, suggestion or history change; the search screen watches this
// slice so typing does not wake unrelated domains.

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:nixietube/ui/state/app_state_provider.dart';

/// The query, results, suggestions and history the search screen shows.
final searchStateProvider = Provider<SearchSnapshot>(
  (ref) => ref.watch(appStateProvider.select((s) => s.search)),
);
