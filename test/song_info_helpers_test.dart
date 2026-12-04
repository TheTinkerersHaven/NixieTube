// Helpers behind the song-info rows: the YTM plays label keeps only the
// count when the tracker string appends a word ("653M plays" → "653M"),
// and the compact K/M formatter agrees with the Likes row.

import 'package:flutter_test/flutter_test.dart';
import 'package:nixietube/ui/format.dart' show compactCount;
import 'package:nixietube/ui/widgets/song_info.dart' show playsLabel;

/// Counts the compact formatter is asked about: one below a thousand, one
/// with a fractional K, one of whole thousands, one in the millions.
const _countBelowThousand = 500;
const _countWithFractionalK = 1500;
const _countOfWholeThousands = 150000;
const _countInMillions = 653123456;

void main() {
  group('playsLabel', () {
    test('drops the trailing word from display strings', () {
      expect(playsLabel('653M plays'), '653M');
      expect(playsLabel('1,234,567 views'), '1,234,567');
      expect(playsLabel('2K'), '2K');
      expect(playsLabel('653M'), '653M');
    });

    test('keeps localized or unparsable strings verbatim', () {
      expect(playsLabel('No views'), 'No views');
      expect(playsLabel('1,2 Mio. Aufrufe'), '1,2 Mio.');
      expect(playsLabel('1,7 mln riproduzioni'), '1,7 mln');
      expect(playsLabel(''), '');
      expect(playsLabel('  '), '');
    });
  });

  group('compactCount', () {
    test('large counts compact as K/M', () {
      expect(compactCount(_countBelowThousand), '500');
      expect(compactCount(_countWithFractionalK), '1.5K');
      expect(compactCount(_countOfWholeThousands), '150K');
      expect(compactCount(_countInMillions), '653M');
      expect(compactCount(-1), '');
    });
  });
}
