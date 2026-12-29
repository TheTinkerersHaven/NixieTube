// Search refinements: the suggestions hang off the field as a dropdown (on
// every layout, results or not), the arrow keys walk them, submitting ends
// typing, results can be dropped even with the field emptied, and leaving
// the page clears it.

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:nixietube/core/innertube/inner_tube.dart';
import 'package:nixietube/core/models/models.dart';
import 'package:nixietube/sys/platform_features.dart';
import 'package:nixietube/ui/app_state.dart';
import 'package:nixietube/ui/screens/search_screen.dart';
import 'package:nixietube/ui/state/app_state_provider.dart';
import 'package:nixietube/ui/theme.dart';

import 'fakes.dart';

/// Search backend with fixed answers.
class _SearchTube extends FakeTube {
  _SearchTube({this.suggestions = const []});

  final List<String> suggestions;

  @override
  Future<List<String>> searchSuggestions(String query) async => suggestions;

  @override
  Future<SearchResults> search(String query, {String? filter}) async {
    return const SearchResults(
      sections: {
        'Songs': [
          SongItem(Track(videoId: 'v1', title: 'A song', durationSec: 200)),
        ],
      },
    );
  }

  @override
  Future<Track> enrichTrack(Track track) async => track;

  @override
  Future<List<Track>> enrichTracks(
    List<Track> tracks, {
    int concurrency = 8,
  }) async => tracks;
}

/// A plain AppState with a scratch config directory.
Future<AppState> _bootState(_SearchTube tube) => bootAppState(tube: tube);

Future<AppState> _boot(WidgetTester tester, _SearchTube tube) async {
  tester.view.physicalSize = const Size(900, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  final state = await _bootState(tube);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [appStateProvider.overrideWith(() => state)],
      child: MaterialApp(
        theme: buildTheme(),
        home: const Scaffold(
          body: SearchScreen(),
        ),
      ),
    ),
  );
  await tester.pump();

  return state;
}

/// Types [text] and lets the debounced suggestion request land.
Future<void> _type(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField), text);
  await tester.pump(const Duration(milliseconds: 300));
  await tester.pump();
}

/// Whether the dropdown row labelled [label] is the highlighted one.
bool _highlighted(WidgetTester tester, String label) {
  final tile = tester.widget<ListTile>(
    find.ancestor(of: find.text(label), matching: find.byType(ListTile)).first,
  );

  return tile.selected;
}

TextField _field(WidgetTester tester) =>
    tester.widget<TextField>(find.byType(TextField));

void main() {
  final suggestions = ['lem', 'lemaitre', 'lemaitre cities'];
  _SearchTube tube() => _SearchTube(suggestions: suggestions);

  testWidgets('typing drops the suggestions under the field', (tester) async {
    await _boot(tester, tube());
    await _type(tester, 'lem');

    // One row per suggestion, hanging below the field rather than in the
    // page body.
    final field = tester.getRect(find.byType(TextField));
    for (final suggestion in suggestions) {
      final row = tester.getRect(find.text(suggestion).last);
      expect(row.top, greaterThan(field.bottom));
    }
  });

  testWidgets('the suggestions stay reachable with results on screen', (
    tester,
  ) async {
    final state = await _boot(tester, tube());
    await state.searchFor('lemaitre');
    await tester.pump();
    expect(find.text('A song'), findsOneWidget);

    // Refining the query opens the dropdown over those results.
    await _type(tester, 'lemaitre c');
    expect(find.text('A song'), findsOneWidget);
    expect(find.text('lemaitre cities'), findsOneWidget);
  });

  testWidgets('the arrows walk the dropdown and Enter takes the row', (
    tester,
  ) async {
    final state = await _boot(tester, tube());
    await _type(tester, 'lem');
    expect(_highlighted(tester, suggestions.first), isFalse);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(_highlighted(tester, suggestions[0]), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(_highlighted(tester, suggestions[1]), isTrue);
    expect(_highlighted(tester, suggestions[0]), isFalse);

    // The top of the list is a wall: extra Ups stay on the first row.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(_highlighted(tester, suggestions[0]), isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();

    // The highlighted suggestion became the query, and the dropdown closed.
    expect(state.search.query, suggestions[1]);
    expect(_field(tester).controller?.text, suggestions[1]);
    // The dropdown is gone.
    expect(find.byKey(const ValueKey('search-suggestions')), findsNothing);
    expect(_field(tester).focusNode?.hasFocus, isFalse);
  });

  testWidgets('Enter on an unhighlighted dropdown searches the typed query', (
    tester,
  ) async {
    final state = await _boot(tester, tube());
    await _type(tester, 'lem');

    // No row picked: Enter is the field's own submit action.
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pump();
    expect(state.search.query, 'lem');
    // Submitting ends typing: the keyboard is gone and so is the dropdown.
    expect(_field(tester).focusNode?.hasFocus, isFalse);
    expect(find.byKey(const ValueKey('search-suggestions')), findsNothing);
  });

  testWidgets('Escape puts the dropdown away', (tester) async {
    await _boot(tester, tube());
    await _type(tester, 'lem');
    expect(find.byKey(const ValueKey('search-suggestions')), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(find.byKey(const ValueKey('search-suggestions')), findsNothing);
    // The field kept what was typed.
    expect(_field(tester).controller?.text, 'lem');
  });

  testWidgets('results can be dropped with the field emptied', (tester) async {
    final state = await _boot(tester, tube());
    await state.searchFor('lemaitre');
    await tester.pump();
    expect(find.text('A song'), findsOneWidget);

    // The text is gone but the results are still there: the way to drop
    // them must not disappear with the text.
    await tester.enterText(find.byType(TextField), '');
    await tester.pump();
    expect(find.text('A song'), findsOneWidget);
    expect(find.byTooltip('Clear search'), findsOneWidget);

    await tester.tap(find.byTooltip('Clear search'));
    await tester.pump();
    expect(state.search.query, isEmpty);
    expect(find.text('A song'), findsNothing);
    expect(find.byTooltip('Clear search'), findsNothing);
  });

  /// Types, empties the field, then puts the keyboard away the way the
  /// shell's back press does, so the field is left without the focus.
  Future<void> emptiedWithKeyboardAway(WidgetTester tester) async {
    await tester.enterText(find.byType(TextField), '');
    await tester.pump();
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pump();
    expect(_field(tester).focusNode?.hasFocus, isFalse);
  }

  testWidgets('clearing on a desktop hands the caret back to the field', (
    tester,
  ) async {
    final state = await _boot(tester, tube());
    await state.searchFor('lemaitre');
    await tester.pump();
    await emptiedWithKeyboardAway(tester);

    await tester.tap(find.byTooltip('Clear search'));
    await tester.pump();
    // The next search starts at once: there is a keyboard to type it on.
    expect(_field(tester).focusNode?.hasFocus, isTrue);
  });

  testWidgets('clearing on a sideways phone does not raise the keyboard', (
    tester,
  ) async {
    // The wide layout, on a host that types on the screen: asking for the
    // focus back would lift the keyboard over the page, as it does in the
    // narrow one.
    debugHostOverride = AppPlatform.android;
    addTearDown(() => debugHostOverride = null);
    final state = await _boot(tester, tube());
    await state.searchFor('lemaitre');
    await tester.pump();
    await emptiedWithKeyboardAway(tester);

    await tester.tap(find.byTooltip('Clear search'));
    await tester.pump();
    expect(state.search.query, isEmpty);
    expect(_field(tester).focusNode?.hasFocus, isFalse);
  });

  group('leaving search', () {
    test('a section switch drops the query and its suggestions', () async {
      final state = await _bootState(tube());
      state.go(Screen.search);
      await state.searchFor('lemaitre');
      await state.fetchSearchSuggestions('lem');
      expect(state.search.query, 'lemaitre');
      expect(state.searchSuggestions, isNotEmpty);

      state.go(Screen.home);
      expect(state.search.query, isEmpty);
      expect(state.searchSuggestions, isEmpty);
    });

    test('a detail page opened from the results keeps them', () async {
      final state = await _bootState(tube());
      state.go(Screen.search);
      await state.searchFor('lemaitre');
      state.go(
        Screen.detail,
        detail: const BrowseItem(
          title: 'An album',
          subtitle: 'An artist',
          browseId: 'MPREb_test',
          thumbnails: [],
        ),
      );
      expect(state.search.query, 'lemaitre');

      state.goBack();
      expect(state.search.query, 'lemaitre');
    });
  });
}
