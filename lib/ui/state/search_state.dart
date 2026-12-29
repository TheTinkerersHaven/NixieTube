// Search state for the NixieTube app.
//
// Owns the current search query, its results and the persisted query
// history. The owning AppState notifies its listeners after every
// change.

import 'dart:async';
import 'dart:io';

import 'package:nixietube/core/innertube/inner_tube.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/sys/paths.dart' show configDir;

/// Stamps search sections with the locally known ratings.
typedef StampSearchSections = Map<String, List<ShelfItem>> Function(
  Map<String, List<ShelfItem>> sections,
);

/// Formats an error for display.
typedef FormatError = String Function(Object error);

/// Records the rating carried by a freshly resolved track.
typedef RecordEnrichedRating = void Function(Track track);

/// The loaded state of the search results.
class SearchUiState {
  /// Creates the state of one set of results, empty until the first response
  /// for the query lands.
  SearchUiState({
    this.query = '',
    this.loading = false,
    this.sections = const {},
    this.bestMatch,
    this.error,
  });

  /// The submitted query the results belong to, trimmed — not the text being
  /// typed.
  String query;

  /// Whether the request for this query is still in flight.
  bool loading;

  /// Result shelves keyed by the section title the response gave them
  /// (`Songs`, `Albums`, …).
  Map<String, List<ShelfItem>> sections;

  /// The entity of the top-result card shelf (the best match), when the
  /// "All" response carried one.
  ShelfItem? bestMatch;

  /// The failure rendered for the user, or null when the search did not fail.
  String? error;
}

/// Search state: the current query, its results and the query history.
///
/// The controller is owned by the app state and publishes through the
/// app's snapshot under the search provider, so a keystroke's suggestions
/// or a result refresh rebuilds the search screen without bumping unrelated
/// domains.
class SearchState {
  /// Creates a search state.
  ///
  /// [stampSections] applies the locally known ratings to the result
  /// sections and [formatError] renders a failure for the user.
  /// [configDirPath] is where the history file lives; production leaves
  /// it to the shared config dir, tests pass their sandbox so a run never
  /// touches the real one.
  SearchState({
    required this.tube,
    required this.stampSections,
    required this.formatError,
    required this.recordEnrichedRating,
    this.configDirPath,
    this.onChanged,
  });

  /// The number of queries kept in the history.
  static const historyLimit = 12;

  /// The InnerTube client used for the search requests.
  final InnerTube tube;

  /// Applies the locally known ratings to the result sections.
  final StampSearchSections stampSections;

  /// Renders a failed search for the user.
  final FormatError formatError;

  /// Records the rating carried by a freshly resolved track.
  final RecordEnrichedRating recordEnrichedRating;

  /// Directory holding `search-history.txt`, or null for the shared
  /// config dir.
  final String? configDirPath;

  /// Called after every change so the owning app state publishes a new
  /// snapshot.
  final void Function()? onChanged;

  SearchUiState _search = SearchUiState();
  int _searchGen = 0;
  int _suggestGen = 0;
  bool _disposed = false;
  List<String> _searchHistory = [];
  List<String> _searchHistoryView = const [];
  List<String> _suggestionsView = const [];

  /// The current search state.
  SearchUiState get search => _search;

  /// Live autocomplete suggestions for the query being typed.
  List<String> get searchSuggestions => _suggestionsView;

  /// The recorded search queries, newest first.
  List<String> get searchHistory => _searchHistoryView;

  void _setSuggestions(List<String> next) {
    _suggestionsView = next.isEmpty ? const [] : List.unmodifiable(next);
  }

  void _setSearchHistory(List<String> next) {
    _searchHistory = next;
    _searchHistoryView = next.isEmpty ? const [] : List.unmodifiable(next);
  }

  /// The path of the file the search history is persisted to.
  File get _searchHistoryFile =>
      File('${configDirPath ?? configDir().path}/search-history.txt');

  /// Stops further notifications; called when the app state is disposed.
  void dispose() {
    _disposed = true;
  }

  /// Fetches autocomplete suggestions for [query], dropping stale answers.
  Future<void> fetchSuggestions(String query) async {
    final q = query.trim();
    final gen = ++_suggestGen;
    if (q.isEmpty) {
      _setSuggestions(const []);
      _notify();

      return;
    }
    try {
      final found = await tube.searchSuggestions(q);
      if (gen != _suggestGen) return;
      _setSuggestions(found);
      _notify();
    } on Object catch (_) {
      if (gen != _suggestGen) return;
      _setSuggestions(const []);
      _notify();
    }
  }

  /// Clears the live suggestions (e.g. when the field is emptied).
  void clearSuggestions() {
    _suggestGen++;
    _setSuggestions(const []);
    _notify();
  }

  /// Reads the persisted search history into memory.
  void loadSearchHistory() {
    try {
      final f = _searchHistoryFile;
      if (!f.existsSync()) {
        _setSearchHistory(const []);

        return;
      }
      _setSearchHistory(
        f
            .readAsLinesSync()
            .map((l) => l.trim())
            .where((l) => l.isNotEmpty)
            .toSet()
            .take(historyLimit)
            .toList(),
      );
    } on Object catch (_) {
      _setSearchHistory(const []);
    }
  }

  /// Records [query] in the history, newest first, and persists it.
  void recordSearchHistory(String query) {
    _setSearchHistory(
      [
        query,
        ..._searchHistory.where((q) => q.toLowerCase() != query.toLowerCase()),
      ].take(historyLimit).toList(),
    );
    unawaited(_persistSearchHistory());
  }

  /// Clears the in-memory and the persisted search history.
  void clearSearchHistory() {
    _setSearchHistory(const []);
    unawaited(deletePersistedSearchHistory());
    _notify();
  }

  /// Deletes the persisted search history file.
  Future<void> deletePersistedSearchHistory() async {
    try {
      final f = _searchHistoryFile;
      if (await f.exists()) await f.delete();
    } on Object catch (_) {}
  }

  /// Drops one query from the in-memory and the persisted history.
  void removeSearchHistory(String query) {
    final key = query.trim().toLowerCase();
    if (key.isEmpty) return;
    final kept = _searchHistory.where((q) => q.toLowerCase() != key).toList();
    if (kept.length == _searchHistory.length) return;
    _setSearchHistory(kept);
    unawaited(_persistSearchHistory());
    _notify();
  }

  /// Runs a search and enriches the song rows, cancelling older queries.
  /// [filter] is a server-side category key (see [searchFilterParams]);
  /// null searches everything.
  Future<void> searchFor(String query, {String? filter}) async {
    final normalized = query.trim();
    if (normalized.isEmpty) return;
    recordSearchHistory(normalized);
    final gen = ++_searchGen;
    _search = SearchUiState(query: normalized, loading: true);
    _notify();
    try {
      final result = await tube.search(normalized, filter: filter);
      if (gen != _searchGen) return;
      _search = SearchUiState(
        query: normalized,
        sections: stampSections(result.sections),
        bestMatch: result.bestMatch,
      );
      _notify();
      await _enrichSongRows(normalized, result.sections, gen);
    } on Object catch (e) {
      if (gen != _searchGen) return;
      _search = SearchUiState(
        query: normalized,
        error: formatError(e),
      );
      _notify();
    }
  }

  /// Clears the current search results and query.
  void clearSearch() {
    _search = SearchUiState();
    _notify();
  }

  /// Replaces the result sections, keeping the current query.
  void replaceSections(Map<String, List<ShelfItem>> sections) {
    _search = SearchUiState(
      query: _search.query,
      sections: stampSections(sections),
      bestMatch: _search.bestMatch,
    );
    _notify();
  }

  /// Notifies the owner unless the state is already disposed; a late
  /// search or suggestion answer must not throw during teardown.
  void _notify() {
    if (!_disposed) onChanged?.call();
  }

  /// Replaces the enriched song rows with their freshly resolved tracks.
  Future<void> _enrichSongRows(
    String normalized,
    Map<String, List<ShelfItem>> sections,
    int gen,
  ) async {
    final songs =
        sections['Songs']?.whereType<SongItem>().map((e) => e.track).toList() ??
        [];
    if (songs.isEmpty) return;
    final enriched = await tube.enrichTracks(songs);
    if (gen != _searchGen) return;
    final byId = {for (final t in enriched) t.videoId: t};
    final stamped = <String, List<ShelfItem>>{};
    _search.sections.forEach((key, items) {
      stamped[key] = items.map((item) {
        if (item is SongItem) {
          final fresh = byId[item.track.videoId];

          return fresh == null ? item : SongItem(fresh);
        }

        return item;
      }).toList();
    });
    _search = SearchUiState(
      query: normalized,
      sections: stampSections(stamped),
      bestMatch: _search.bestMatch,
    );
    for (final track in enriched) {
      recordEnrichedRating(track);
    }
    _notify();
  }

  Future<void> _persistSearchHistory() async {
    try {
      await _searchHistoryFile.writeAsString('${_searchHistory.join('\n')}\n');
    } on Object catch (_) {}
  }
}
