// The desktop lyrics list's edge mask: an edge only fades once the list has
// scrolled past it, so the first line at the start of a song (and the last
// one at its end) is never dimmed by a fade with nothing behind it.

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:nixietube/ui/screens/now_playing_screen.dart';

void main() {
  group('lyricsEdgeMask', () {
    test('the start of a song is not faded at the top', () {
      final mask = lyricsEdgeMask(offset: 0, maxScrollExtent: 800);

      // Opaque at the top: nothing is scrolled past it, so nothing is
      // hidden behind the fade.
      expect(mask.colors.first, Colors.black);
      // The bottom still fades: the rest of the song is below the fold.
      expect(mask.colors.last.a, lessThan(0.01));
    });

    test('scrolling brings the top fade in', () {
      final partial = lyricsEdgeMask(offset: 14, maxScrollExtent: 800);
      final full = lyricsEdgeMask(offset: 200, maxScrollExtent: 800);

      // Halfway through the fade band the edge is half transparent...
      expect(partial.colors.first.a, closeTo(0.5, 0.02));
      // ...and fully transparent once the list is well past it.
      expect(full.colors.first.a, lessThan(0.01));
    });

    test('the end of the list is not faded at the bottom', () {
      final atEnd = lyricsEdgeMask(offset: 800, maxScrollExtent: 800);

      expect(atEnd.colors.last, Colors.black);
      expect(atEnd.colors.first.a, lessThan(0.01));
    });

    test('a list too short to scroll is not faded at either end', () {
      final still = lyricsEdgeMask(offset: 0, maxScrollExtent: 0);

      expect(still.colors.first, Colors.black);
      expect(still.colors.last, Colors.black);
      // The two inner stops keep the mask opaque where no edge is faded.
      expect(still.colors[1], Colors.black);
      expect(still.colors[2], Colors.black);
    });
  });
}
