// Search screen: query field, section
// filter chips, and categorized results.

import 'dart:async' show Timer, unawaited;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:m3e_core/m3e_core.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/sys/haptics.dart';
import 'package:nixietube/sys/platform_features.dart'
    show currentPlatform, isMobilePlatform;
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/format.dart';
import 'package:nixietube/ui/state/app_state_provider.dart';
import 'package:nixietube/ui/state/search_providers.dart';
import 'package:nixietube/ui/theme.dart';
import 'package:nixietube/ui/widgets/artwork_image.dart';
import 'package:nixietube/ui/widgets/browse_menu.dart';
import 'package:nixietube/ui/widgets/rails.dart';
import 'package:nixietube/ui/widgets/screen_list.dart';
import 'package:nixietube/ui/widgets/track_menu_scope.dart';
import 'package:nixietube/ui/widgets/track_row.dart';

/// Search songs, releases and artists.
class SearchScreen extends ConsumerStatefulWidget {
  /// Creates the search screen, which reads its results and history from the
  /// app state rather than taking them in.
  const SearchScreen({super.key});

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  /// Height of one suggestion row; the dropdown highlights and scrolls by it.
  static const double _suggestionExtent = 48.0;
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focus = FocusNode();

  /// Anchors the suggestion dropdown to the field, whatever its height.
  final LayerLink _fieldLink = LayerLink();
  final ScrollController _suggestionsScroll = ScrollController();

  @override
  void initState() {
    super.initState();
    // The arrows belong to the dropdown while it is open: the field would
    // otherwise just read them as caret movement.
    _focus.onKeyEvent = _onFieldKey;
  }

  /// One filter chip: display label, section key in search results,
  /// and optional InnerTube server-side filter token.
  static const _filterChips =
      <({String label, String? sectionKey, String? param})>[
        (label: 'All', sectionKey: null, param: null),
        (label: 'Songs', sectionKey: 'Songs', param: 'songs'),
        (label: 'Albums', sectionKey: 'Albums/EP/Singles', param: 'albums'),
        (label: 'Artists', sectionKey: 'Artists', param: 'artists'),
      ];

  /// Section key currently selected, or null for All.
  String? _filterSection;
  String _lastQuery = '';
  Timer? _suggestTimer;

  /// Whether the dropdown may show: true while the user is typing, false
  /// once they submit, pick a row or clear the field.
  bool _suggestOpen = false;

  /// Highlighted row, -1 for none (the arrows and Enter move it).
  int _highlight = -1;
  (String, Brightness)? _bestMatchColorSchemeKey;
  Future<ColorScheme?>? _bestMatchColorSchemeFuture;

  /// The suggestions currently offered, latest answer from the backend.
  List<String> _liveSuggestions() =>
      ref.read(searchStateProvider).searchSuggestions;

  /// Debounced autocomplete: while typing, ask InnerTube for
  /// suggestions (what YTM shows under the search box).
  void _onQueryChanged(AppState state, String text) {
    _suggestTimer?.cancel();
    final q = text.trim();
    _highlight = -1;
    if (q.isEmpty) {
      state.clearSearchSuggestions();
      _setSuggestOpen(false);

      return;
    }
    // Typing reopens the dropdown even with results on screen: the two are
    // independent, and the dropdown is the way to refine the query.
    _setSuggestOpen(true);
    _suggestTimer = Timer(const Duration(milliseconds: 250), () {
      unawaited(state.fetchSearchSuggestions(q));
    });
  }

  void _setSuggestOpen(bool open) {
    if (_suggestOpen == open) return;
    setState(() {
      _suggestOpen = open;
      if (!open) _highlight = -1;
    });
  }

  void _submit(AppState state) {
    final q = _controller.text.trim();
    if (q.isEmpty) return;
    Haptics.tap();
    _suggestTimer?.cancel();
    _setSuggestOpen(false);
    // A search is the end of typing: the keyboard goes away with it, so a
    // back gesture afterwards belongs to the app (closing Now Playing, or
    // stepping back a page) instead of being eaten by the text field.
    _focus.unfocus();
    unawaited(state.searchFor(q));
  }

  /// Runs a suggestion: it becomes the query, the dropdown closes and the
  /// field gives up focus.
  void _applySuggestion(AppState state, String suggestion) {
    _suggestTimer?.cancel();
    _controller.value = TextEditingValue(
      text: suggestion,
      selection: TextSelection.collapsed(offset: suggestion.length),
    );
    _focus.unfocus();
    _setSuggestOpen(false);
    unawaited(state.searchFor(suggestion.trim()));
  }

  /// Inserts a suggestion into the search bar so the user can keep refining it.
  void _fillSuggestion(AppState state, String suggestion) {
    _controller.value = TextEditingValue(
      text: suggestion,
      selection: TextSelection.collapsed(offset: suggestion.length),
    );
    _focus.requestFocus();
    _onQueryChanged(state, suggestion);
  }

  /// Clears the field and whatever the screen is showing.
  void _clearAll(AppState state) {
    _suggestTimer?.cancel();
    _controller.clear();
    _setSuggestOpen(false);
    state.clearSearch();
    state.clearSearchSuggestions();
  }

  /// Arrow keys walk the dropdown, Enter takes the highlighted row, Escape
  /// closes it. Anything else is the field's.
  KeyEventResult _onFieldKey(FocusNode node, KeyEvent event) {
    if (!_suggestOpen) return KeyEventResult.ignored;
    final suggestions = _liveSuggestions();
    if (suggestions.isEmpty) return KeyEventResult.ignored;
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowDown) {
      _moveHighlight(1, suggestions.length);

      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      _moveHighlight(-1, suggestions.length);

      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape) {
      _setSuggestOpen(false);

      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter) {
      if (_highlight >= 0 && _highlight < suggestions.length) {
        Haptics.select();
        _applySuggestion(
          ref.read(appStateProvider.notifier),
          suggestions[_highlight],
        );

        return KeyEventResult.handled;
      }
    }

    return KeyEventResult.ignored;
  }

  void _moveHighlight(int delta, int length) {
    setState(() {
      final next = _highlight + delta;
      _highlight = next < 0 ? 0 : (next >= length ? length - 1 : next);
    });
    if (!_suggestionsScroll.hasClients) return;
    final target = (_highlight * _suggestionExtent).clamp(
      0.0,
      _suggestionsScroll.position.maxScrollExtent,
    );
    _suggestionsScroll.animateTo(
      target,
      duration: const Duration(milliseconds: 120),
      curve: Curves.easeOut,
    );
  }

  /// The autocomplete list itself: one tappable row per suggestion, the
  /// keyboard-highlighted one tinted and scrolled into view.
  Widget _suggestionDropdown(
    BuildContext context,
    AppState state,
    List<String> suggestions,
  ) {
    final scheme = Theme.of(context).colorScheme;

    return Material(
      key: const ValueKey('search-suggestions'),
      elevation: 6,
      color: scheme.surfaceContainerHigh,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: const BorderRadius.all(
          Radius.circular(ExpressiveCorners.extraLarge),
        ),
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.35)),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 320),
        child: ListView.builder(
          controller: _suggestionsScroll,
          padding: const EdgeInsets.symmetric(vertical: 8),
          itemExtent: _suggestionExtent,
          itemCount: suggestions.length,
          itemBuilder: (context, i) {
            final suggestion = suggestions[i];

            return ListTile(
              dense: true,
              contentPadding: const EdgeInsets.only(left: 16, right: 8),
              selected: i == _highlight,
              selectedTileColor: scheme.primary.withValues(alpha: 0.14),
              leading: Icon(
                Icons.search_rounded,
                size: 20,
                color: i == _highlight
                    ? scheme.primary
                    : scheme.onSurfaceVariant,
              ),
              title: Text(
                suggestion,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: IconButton(
                icon: Icon(
                  Icons.north_west_rounded,
                  size: 18,
                  color: scheme.onSurfaceVariant,
                ),
                tooltip: 'Refine query',
                onPressed: Haptics.tapThen(
                  () => _fillSuggestion(state, suggestion),
                ),
              ),
              onTap: Haptics.selectThen(
                () => _applySuggestion(state, suggestion),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _filters(BuildContext context, AppState state) {
    final gutter = screenGutterOf(context);

    return SizedBox(
      height: 44,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.symmetric(horizontal: gutter),
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemCount: _filterChips.length,
        itemBuilder: (context, i) {
          final chip = _filterChips[i];
          final selected = _filterSection == chip.sectionKey;

          return FilterChip(
            label: Text(chip.label),
            selected: selected,
            shape: const StadiumBorder(),
            onSelected: (_) {
              if (selected) return;
              Haptics.select();
              setState(() => _filterSection = chip.sectionKey);
              final q = state.search.query;
              if (q.isNotEmpty) {
                unawaited(state.searchFor(q, filter: chip.param));
              }
            },
          );
        },
      ),
    );
  }

  Widget _body(BuildContext context, AppState state) {
    final search = state.search;
    if (search.query.isEmpty) {
      return _emptyBody(context, state);
    }
    final sections = search.sections;
    // The section name and its rows travel together: the rows are non-null
    // by construction, so no later lookup has to re-prove it.
    final shown = [
      for (final MapEntry(:key, :value) in sections.entries)
        if (_filterSection == null || _filterSection == key)
          (key: key, items: value),
    ];
    if (_filterSection == null) {
      final q = search.query.toLowerCase();
      shown.sort((a, b) {
        bool exact(String k, List<ShelfItem> items) {
          final lower = k.toLowerCase();
          if (lower == 'exact match' ||
              lower == 'top result' ||
              lower == 'results' ||
              lower == 'best match') {
            return true;
          }
          // An artist section whose name matches the query is an exact hit.
          if (k == 'Artists') {
            return items.any((it) {
              if (it is BrowseItem) return it.title.toLowerCase() == q;

              return false;
            });
          }

          return false;
        }

        final ae = exact(a.key, a.items);
        final be = exact(b.key, b.items);
        if (ae != be) return ae ? -1 : 1;

        return 0;
      });
    }
    if (search.loading && shown.isEmpty) {
      return const Center(child: M3ELoadingIndicator());
    }
    if (shown.isEmpty && !search.loading) {
      return _noResults(context, state);
    }
    final playingId = state.playerState.current?.videoId;
    // The top-result card shelf is the best match: pin its entity as a
    // prominent card above every category on the unfiltered "All" tab.
    final best = _filterSection == null ? search.bestMatch : null;
    // Flatten the sections into a lazy list so off-screen rows (and
    // their artwork decodes) are only built when scrolled into view.
    final rows = <Widget Function(BuildContext)>[
      if (best != null) ...[
        (context) => _bestMatchCard(context, state, best, playingId),
        (context) => const SizedBox(height: 20),
      ],
      for (final section in shown) ...[
        (context) => _sectionHeader(context, state, section.key, section.items),
        for (final item in section.items)
          (context) => _sectionItem(context, state, item, playingId),
        (context) => const SizedBox(height: 16),
      ],
    ];

    return screenListBuilder(
      topPadding: 0,
      itemCount: rows.length,
      itemBuilder: (context, i) => rows[i](context),
    );
  }

  /// The best-match card: the entity of the top-result card shelf shown
  /// above all categories — big cover, title, type/artist meta, and a
  /// play affordance for songs. Tap plays a song or opens the browsable
  /// entity; press-and-hold (mobile) / right-click opens its menu.
  Widget _bestMatchCard(
    BuildContext context,
    AppState state,
    ShelfItem item,
    String? playingId,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final song = item is SongItem ? item.track : null;
    final browse = item is BrowseItem ? item : null;
    final art = song == null
        ? browse?.displayArtwork
        : state.cachedSquareCover(song.videoId) ?? song.displayArtwork;
    final title = song?.title ?? browse?.title ?? '';
    final subtitle = song != null
        ? [
            song.artistNames(),
            song.album?.name ?? '',
            if (song.durationSec > 0) formatDuration(song.durationSec),
          ].where((s) => s.trim().isNotEmpty).join(' • ')
        : (browse?.subtitle ?? '');
    final playing = song != null && song.videoId == playingId;
    final brightness = Theme.of(context).brightness;
    final Future<ColorScheme?>? colorSchemeFuture;
    if (art == null) {
      colorSchemeFuture = null;
    } else {
      final key = (art, brightness);
      if (_bestMatchColorSchemeKey != key) {
        _bestMatchColorSchemeKey = key;
        _bestMatchColorSchemeFuture = _artColorScheme(state, art, brightness);
      }
      colorSchemeFuture = _bestMatchColorSchemeFuture;
    }

    void onTap() {
      if (song != null) {
        unawaited(state.playSingle(song));
      } else if (browse != null) {
        if (browse.isPlaylist) {
          state.openPlaylistById(browse.browseId, item: browse);
        } else {
          state.go(Screen.detail, detail: browse);
        }
      }
    }

    final wrapped = song != null
        ? TrackMenuTarget(
            track: song,
            child: _bestMatchCardSurface(
              context,
              colorSchemeFuture,
              scheme,
              art,
              title,
              subtitle,
              playing,
              browse,
              song,
              onTap,
            ),
          )
        : browse != null
        ? BrowseMenuTarget(
            item: browse,
            child: _bestMatchCardSurface(
              context,
              colorSchemeFuture,
              scheme,
              art,
              title,
              subtitle,
              playing,
              browse,
              song,
              onTap,
            ),
          )
        : _bestMatchCardSurface(
            context,
            colorSchemeFuture,
            scheme,
            art,
            title,
            subtitle,
            playing,
            browse,
            song,
            onTap,
          );

    return Padding(
      padding: const EdgeInsets.only(left: 4, top: 24, right: 4),
      child: wrapped,
    );
  }

  Future<ColorScheme?> _artColorScheme(
    AppState state,
    String url,
    Brightness brightness,
  ) async {
    final file = await state.art.file(url);
    if (file == null) return null;

    return ColorScheme.fromImageProvider(
      provider: FileImage(file),
      brightness: brightness,
    );
  }

  Widget _bestMatchCardSurface(
    BuildContext context,
    Future<ColorScheme?>? colorSchemeFuture,
    ColorScheme fallbackScheme,
    String? art,
    String title,
    String subtitle,
    bool playing,
    BrowseItem? browse,
    Track? song,
    VoidCallback onTap,
  ) {
    return FutureBuilder<ColorScheme?>(
      future: colorSchemeFuture,
      builder: (context, snapshot) {
        final scheme = snapshot.data ?? fallbackScheme;

        return Material(
          color: scheme.primaryContainer,
          shape: RoundedRectangleBorder(
            borderRadius: const BorderRadius.all(
              Radius.circular(ExpressiveCorners.extraLarge),
            ),
            side: BorderSide(color: scheme.primary.withValues(alpha: 0.35)),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: Haptics.tapThen(onTap),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  ArtworkImage(
                    art,
                    size: 96,
                    circular: browse?.browseId.startsWith('UC') ?? false,
                    iconSize: 40,
                    squareCoverKey: song?.videoId,
                  ),
                  const SizedBox(width: 16),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: scheme.primary.withValues(alpha: 0.16),
                            borderRadius: const BorderRadius.all(
                              Radius.circular(999),
                            ),
                          ),
                          child: Text(
                            'Best match',
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(
                                  color: scheme.primary,
                                  fontWeight: FontWeight.w600,
                                ),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.titleLarge
                              ?.copyWith(
                                fontWeight: FontWeight.w600,
                                color: playing
                                    ? scheme.primary
                                    : scheme.onPrimaryContainer,
                              ),
                        ),
                        if (subtitle.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            subtitle,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                                  color: scheme.onPrimaryContainer.withValues(
                                    alpha: 0.8,
                                  ),
                                ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  if (song != null)
                    IconButton(
                      icon: Icon(
                        playing
                            ? Icons.graphic_eq_rounded
                            : Icons.play_arrow_rounded,
                      ),
                      tooltip: 'Play',
                      style: IconButton.styleFrom(
                        backgroundColor: scheme.primary,
                        foregroundColor: scheme.onPrimary,
                        fixedSize: const Size.square(44),
                      ),
                      onPressed: Haptics.tapThen(onTap),
                    )
                  else
                    Icon(
                      Icons.chevron_right_rounded,
                      color: scheme.onPrimaryContainer,
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _sectionHeader(
    BuildContext context,
    AppState state,
    String key,
    List<ShelfItem> items,
  ) {
    final songs = items.whereType<SongItem>().map((e) => e.track).toList();
    final label = key == 'Albums/EP/Singles' ? 'Albums & singles' : key;

    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 8, 4, 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: Theme.of(context).textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (songs.isNotEmpty)
            M3ETextButton(
              onPressed: Haptics.tapThen(
                () => state.playSongs(songs, 0, sourceName: 'Search'),
              ),
              child: const Text('Play all'),
            ),
        ],
      ),
    );
  }

  Widget _sectionItem(
    BuildContext context,
    AppState state,
    ShelfItem item,
    String? playingId,
  ) {
    if (item is SongItem) {
      // A tapped search result plays as its own radio station, not
      // the surrounding result list (see AppState.playSingle).
      return TrackRow(
        track: item.track,
        playing: item.track.videoId == playingId,
        onPlay: () => state.playSingle(item.track),
        rateable: true,
        showPlaylists: true,
      );
    }
    final b = item as BrowseItem;
    final isArtist = b.browseId.startsWith('UC');

    return BrowseMenuTarget(
      item: b,
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.all(
            Radius.circular(ExpressiveCorners.medium),
          ),
        ),
        onTap: Haptics.tapThen(() {
          if (b.isPlaylist) {
            state.openPlaylistById(b.browseId, item: b);
          } else {
            state.go(Screen.detail, detail: b);
          }
        }),
        leading: ArtworkImage(
          b.thumbnails.isEmpty ? null : b.bestArtwork,
          size: 48,
          radius: rowArtRadius,
          circular: isArtist,
          iconSize: 24,
        ),
        title: Text(b.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        subtitle: b.subtitle.isEmpty
            ? null
            : Text(b.subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
      ),
    );
  }

  Widget _emptyStatePrompt(
    BuildContext context, {
    required IconData icon,
    required String title,
    required String subtitle,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 32, horizontal: 16),
      child: Column(
        children: [
          Container(
            width: 56,
            height: 56,
            decoration: BoxDecoration(
              color: scheme.secondaryContainer,
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 28, color: scheme.onSecondaryContainer),
          ),
          const SizedBox(height: 14),
          Text(
            title,
            textAlign: TextAlign.center,
            style: text.titleMedium?.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 4),
          Text(
            subtitle,
            textAlign: TextAlign.center,
            style: text.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  Widget _noResults(BuildContext context, AppState state) {
    return screenList(
      children: [
        _emptyStatePrompt(
          context,
          icon: Icons.search_off_rounded,
          title: 'No results for "${state.search.query}"',
          subtitle: 'Try a different spelling or switch the filter above.',
        ),
        _recentSearches(context, state),
      ],
    );
  }

  /// Nothing searched yet: recent queries when available, or a clean prompt.
  Widget _emptyBody(BuildContext context, AppState state) {
    final typing = _controller.text.trim().isNotEmpty;
    final hasHistory = state.searchHistory.isNotEmpty;

    return screenList(
      children: [
        if (!typing && !hasHistory)
          _emptyStatePrompt(
            context,
            icon: Icons.search_rounded,
            title: 'Search YouTube Music',
            subtitle: 'Find songs, artists, albums and playlists.',
          ),
        if (hasHistory) _recentSearches(context, state),
      ],
    );
  }

  Widget _recentSearches(BuildContext context, AppState state) {
    final history = state.searchHistory;
    if (history.isEmpty) {
      return const SizedBox.shrink();
    }
    final scheme = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 12, right: 4, bottom: 8),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Recent searches',
                  style: text.titleSmall?.copyWith(
                    color: scheme.primary,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 0.2,
                  ),
                ),
              ),
              M3ETextButton(
                onPressed: Haptics.tapThen(state.clearSearchHistory),
                child: const Text('Clear'),
              ),
            ],
          ),
        ),
        M3ESegmentedList(
          itemCount: history.length,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          onTap: (i) {
            final q = history[i];
            Haptics.select();
            _controller.text = q;
            _suggestTimer?.cancel();
            _focus.unfocus();
            _setSuggestOpen(false);
            unawaited(state.searchFor(q));
          },
          itemBuilder: (context, i) {
            final q = history[i];

            return Row(
              children: [
                Icon(
                  Icons.history_rounded,
                  size: 20,
                  color: scheme.onSurfaceVariant,
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    q,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: text.bodyLarge,
                  ),
                ),
                IconButton(
                  icon: Icon(
                    Icons.close_rounded,
                    size: 18,
                    color: scheme.onSurfaceVariant,
                  ),
                  tooltip: 'Remove',
                  visualDensity: VisualDensity.compact,
                  onPressed: Haptics.tapThen(
                    () => state.removeSearchHistory(q),
                  ),
                ),
              ],
            );
          },
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    // The search controller notifies on every query/result/history/suggestion
    // change, so the screen rebuilds without bumping the app-state revision.
    final searchController = ref.watch(searchStateProvider);
    final search = searchController.search;
    final state = ref.read(appStateProvider.notifier);
    final scheme = Theme.of(context).colorScheme;
    final gutter = screenGutterOf(context);
    // The controller is local to this screen, but the query lives in
    // AppState: navigating away and back recreates the screen with an
    // empty controller while the results are still there. Keep them in
    // sync only when the AppState query actually changes, so typing in
    // the field is never clobbered by a rebuild.
    if (search.query != _lastQuery) {
      _lastQuery = search.query;
      _filterSection = null;
      if (_controller.text != search.query) {
        _controller.value = TextEditingValue(
          text: search.query,
          selection: TextSelection.collapsed(offset: search.query.length),
        );
      }
    }
    final suggestions = searchController.searchSuggestions;
    final field = TextField(
      controller: _controller,
      focusNode: _focus,
      decoration: InputDecoration(
        hintText: 'Search songs, artists, albums',
        filled: true,
        fillColor: scheme.surfaceContainerHigh,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 14,
        ),
        prefixIcon: Padding(
          padding: const EdgeInsets.only(left: 8),
          child: Icon(Icons.search_rounded, color: scheme.onSurfaceVariant),
        ),
        suffixIcon: ValueListenableBuilder<TextEditingValue>(
          valueListenable: _controller,
          builder: (context, value, _) {
            // Results outlive the text: the field can be emptied while a
            // search is still on screen, and the way to drop them has to
            // stay within reach for both.
            final hasResults = search.query.isNotEmpty;
            if (value.text.isEmpty && !hasResults) {
              return const SizedBox.shrink();
            }

            return Padding(
              padding: const EdgeInsets.only(right: 4),
              child: IconButton(
                icon: const Icon(Icons.close_rounded),
                tooltip: 'Clear search',
                onPressed: Haptics.tapThen(() {
                  _clearAll(state);
                  // Desktop keeps the caret where it was. A phone must not
                  // ask for the focus back — the on-screen keyboard would
                  // rise over the results — whatever width it is laid out
                  // at, since a sideways phone takes the wide layout too.
                  final typedOnScreen = isMobilePlatform(currentPlatform());
                  if (!typedOnScreen && !isCompactLayout(context)) {
                    _focus.requestFocus();
                  }
                }),
              ),
            );
          },
        ),
        border: const OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(999)),
          borderSide: BorderSide.none,
        ),
        enabledBorder: const OutlineInputBorder(
          borderRadius: BorderRadius.all(Radius.circular(999)),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: const BorderRadius.all(Radius.circular(999)),
          borderSide: BorderSide(color: scheme.primary, width: 1.5),
        ),
      ),
      textInputAction: TextInputAction.search,
      onChanged: (v) => _onQueryChanged(state, v),
      onSubmitted: (_) => _submit(state),
    );

    final showSuggestions = _suggestOpen && suggestions.isNotEmpty;

    return LayoutBuilder(
      builder: (context, constraints) {
        final dropdownWidth = constraints.maxWidth - gutter * 2;

        return TapRegion(
          // Tapping the results (or anywhere else) puts the dropdown away
          // without swallowing the tap it was aimed at.
          onTapOutside: (_) => _setSuggestOpen(false),
          child: Stack(
            fit: StackFit.expand,
            children: [
              Column(
                children: [
                  Padding(
                    // The top inset keeps the field below the transparent
                    // status bar; the scaffold colour fills the area behind.
                    padding: EdgeInsets.only(
                      left: gutter,
                      top: gutter + MediaQuery.viewPaddingOf(context).top,
                      right: gutter,
                      bottom: search.query.isNotEmpty ? 10 : 12,
                    ),
                    child: CompositedTransformTarget(
                      link: _fieldLink,
                      child: field,
                    ),
                  ),
                  if (search.query.isNotEmpty) ...[
                    _filters(context, state),
                    const SizedBox(height: 4),
                  ],
                  if (search.error case final error?)
                    ErrorBox(
                      message: error,
                      onRetry: () => state.searchFor(search.query),
                    ),
                  Expanded(child: _body(context, state)),
                ],
              ),
              // The dropdown hangs off the field, over whatever the page is
              // showing: the results stay where they are and the suggestions
              // are still one keystroke away while refining the query.
              if (showSuggestions)
                Positioned.fill(
                  child: CompositedTransformFollower(
                    link: _fieldLink,
                    showWhenUnlinked: false,
                    targetAnchor: Alignment.bottomLeft,
                    offset: const Offset(0, 6),
                    child: Align(
                      alignment: Alignment.topLeft,
                      child: SizedBox(
                        width: dropdownWidth,
                        child: _suggestionDropdown(context, state, suggestions),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  @override
  void dispose() {
    _suggestTimer?.cancel();
    _focus.onKeyEvent = null;
    _suggestionsScroll.dispose();
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }
}
