// The desktop lyrics list's edge mask: an edge only fades once the list has
// scrolled past it, so the first line at the start of a song (and the last
// one at its end) is never dimmed by a fade with nothing behind it.

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:nixietube/ui/screens/now_playing_screen.dart';

/// The extent of a list long enough to scroll at both ends, and the height
/// of the pane it is drawn in.
const double _listExtentPx = 800.0;
const double _paneHeightPx = 600.0;

/// Halfway into the fade band: the top edge is half faded there.
const double _halfFadeOffsetPx = 20.0;

/// Well past the fade band: the top edge is fully gone.
const double _pastFadeOffsetPx = 200.0;

/// Alpha at or below which an edge reads as fully faded.
const double _fadedAlpha = 0.01;

/// The alpha expected halfway through the fade band.
const double _halfFadedAlpha = 0.5;

/// How far from [_halfFadedAlpha] the halfway alpha may land.
const double _alphaTolerance = 0.02;

void main() {
  group('lyricsEdgeMask', () {
    test('the start of a song is not faded at the top', () {
      final mask = lyricsEdgeMask(
        height: _paneHeightPx,
        offset: 0,
        maxScrollExtent: _listExtentPx,
      );

      // Opaque at the top: nothing is scrolled past it, so nothing is
      // hidden behind the fade.
      expect(mask.colors.first, Colors.black);
      // The bottom still fades: the rest of the song is below the fold.
      expect(mask.colors.last.a, lessThan(_fadedAlpha));
    });

    test('scrolling brings the top fade in', () {
      final partial = lyricsEdgeMask(
        height: _paneHeightPx,
        offset: _halfFadeOffsetPx,
        maxScrollExtent: _listExtentPx,
      );
      final full = lyricsEdgeMask(
        height: _paneHeightPx,
        offset: _pastFadeOffsetPx,
        maxScrollExtent: _listExtentPx,
      );

      // Halfway through the fade band the edge is half transparent...
      expect(partial.colors.first.a, closeTo(_halfFadedAlpha, _alphaTolerance));
      // ...and fully transparent once the list is well past it.
      expect(full.colors.first.a, lessThan(_fadedAlpha));
    });

    test('the end of the list is not faded at the bottom', () {
      final atEnd = lyricsEdgeMask(
        height: _paneHeightPx,
        offset: _listExtentPx,
        maxScrollExtent: _listExtentPx,
      );

      expect(atEnd.colors.last, Colors.black);
      expect(atEnd.colors.first.a, lessThan(_fadedAlpha));
    });

    test('a list too short to scroll is not faded at either end', () {
      final still = lyricsEdgeMask(
        height: _paneHeightPx,
        offset: 0,
        maxScrollExtent: 0,
      );

      expect(still.colors.first, Colors.black);
      expect(still.colors.last, Colors.black);
      // The two inner stops keep the mask opaque where no edge is faded.
      expect(still.colors[1], Colors.black);
      expect(still.colors[2], Colors.black);
    });
  });
}
