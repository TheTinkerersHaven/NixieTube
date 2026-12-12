// Tests for the metadata helpers: featured-credit titles and the generic
// distributor placeholder.

import 'package:flutter_test/flutter_test.dart';
import 'package:nixietube/core/innertube/metadata.dart';
import 'package:nixietube/core/models/models.dart';

void main() {
  group('featured credits', () {
    test('a credit is a word of its own', () {
      expect(hasFeaturedCredit('Song (feat. X)'), isTrue);
      expect(hasFeaturedCredit('Song ft. X'), isTrue);
      expect(hasFeaturedCredit('Song w/ X'), isTrue);
      // The letters inside another word are not a credit: "ft" in "left"
      // and in "Soft" used to count.
      expect(hasFeaturedCredit('You left me hanging.'), isFalse);
      expect(hasFeaturedCredit('Soft Cell (Live)'), isFalse);
    });

    test('two different titles are not made equal by a stray ft', () {
      // Both titles used to be cut down to "You le" before they were
      // compared, so the credited candidate won over a title belonging to a
      // different song.
      expect(
        preferredTrackTitle('You left me (feat. A)', 'You left home (feat. B)'),
        'You left me (feat. A)',
      );
    });
  });

  group('hasGenericReleaseArtist', () {
    test('flags empty and placeholder credits only', () {
      Track track(String id, List<String> artists) => Track(
        videoId: id,
        title: 'T',
        artists: artists.map(ArtistRef.new).toList(),
      );
      expect(hasGenericReleaseArtist(track('a', [])), isTrue);
      expect(hasGenericReleaseArtist(track('b', ['Release'])), isTrue);
      expect(hasGenericReleaseArtist(track('c', ['Boom Kitty'])), isFalse);
      expect(
        hasGenericReleaseArtist(track('d', ['Boom Kitty', 'Release'])),
        isFalse,
      );
    });
  });
}
