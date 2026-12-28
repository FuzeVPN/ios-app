part 'unicode_nfd_data.dart';

final _needsDecomposition = RegExp(r'[^\x00-\xbf]');

/// Canonical decomposition for local search (Unicode normalization form D).
/// Compatibility forms (e.g. superscript numbers) remain distinct.
String unicodeNfd(String value) {
  if (!_needsDecomposition.hasMatch(value)) return value;
  final result = StringBuffer();
  final marks = <({int rune, int weight, int position})>[];

  void flushMarks() {
    // Ordering can cross the boundary between two input runes. Equal
    // combining classes retain their original order, even after sorting.
    if (marks.length > 1) {
      marks.sort((a, b) {
        final byWeight = a.weight.compareTo(b.weight);
        return byWeight != 0 ? byWeight : a.position.compareTo(b.position);
      });
    }
    for (final mark in marks) {
      result.writeCharCode(mark.rune);
    }
    marks.clear();
  }

  void append(int rune) {
    final weight = _combiningClasses[rune];
    if (weight != null) {
      marks.add((rune: rune, weight: weight, position: marks.length));
    } else {
      if (marks.isNotEmpty) flushMarks();
      result.writeCharCode(rune);
    }
  }

  for (final rune in value.runes) {
    // Hangul syllables have 21 vowels and 28 finals per leading jamo.
    if (rune >= 0xac00 && rune <= 0xd7a3) {
      final index = rune - 0xac00;
      append(0x1100 + index ~/ (21 * 28));
      append(0x1161 + index ~/ 28 % 21);
      final trailing = index % 28;
      if (trailing != 0) append(0x11a7 + trailing);
    } else {
      final nfd = _decompositions[rune];
      if (nfd == null) {
        append(rune);
      } else {
        for (final part in nfd.runes) {
          append(part);
        }
      }
    }
  }
  if (marks.isNotEmpty) flushMarks();
  return result.toString();
}
