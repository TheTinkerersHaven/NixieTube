// Title matching for the metadata sources: a catalogue writes `Song (Live)`
// where a video site writes `Song - Live`, and neither spelling is the one
// the other searches for.

/// Lower-cases [value] and drops everything that is not a letter or a
/// digit, so punctuation, spacing and case stop deciding whether two
/// spellings of the same title agree.
String normalizeTitle(String value) =>
    value.toLowerCase().replaceAll(_nonWord, '');

/// Everything a title comparison does not care about.
final _nonWord = RegExp(r'[^\p{L}\p{N}]+', unicode: true);
