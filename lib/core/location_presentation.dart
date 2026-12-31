import 'package:flutter/foundation.dart' show visibleForTesting;

import '../l10n/app_languages.dart';
import '../l10n/translated_countries.dart';
import 'country_data.dart';
import 'models.dart';
import 'unicode_nfd.dart';

final localizedCountryNames = Map<String, Map<String, String>>.unmodifiable({
  for (final tag in const ['fr', 'en', 'de', 'es'])
    tag: translatedCountryNames[tag]!,
  ...translatedCountryNames,
});

/// Canonical catalogue code shared by grouping, labels and local search.
String normalizeLocationCountryCode(String value) {
  final code = value.trim().toUpperCase();
  return code == 'UK' ? 'GB' : code;
}

String countryName(String countryCode, String languageCode) {
  final code = countryCode.trim().toUpperCase();
  final normalized = normalizeLocationCountryCode(code);
  final names =
      localizedCountryNames[languageCode] ??
      localizedCountryNames[AppLanguages.parse(languageCode)?.toLanguageTag()];
  return names?[normalized] ??
      translatedCountryNames['en']?[normalized] ??
      code;
}

String locationCountryName(Location location, String languageCode) =>
    countryName(location.countryCode, languageCode);

/// Keep catalogue order within each tier, including multi-word searches.
List<Location> searchLocations(
  Iterable<Location> catalogue,
  String query,
  String languageCode,
) {
  if (query.isEmpty) return catalogue.toList(growable: false);
  final code = normalizeLocationCountryCode(query);
  final terms = _searchTerms(query);
  final exact = <Location>[];
  final partial = <Location>[];
  for (final location in catalogue) {
    if (normalizeLocationCountryCode(location.countryCode) == code) {
      exact.add(location);
    } else if (_matchesTerms(location, terms, languageCode)) {
      partial.add(location);
    }
  }
  return exact..addAll(partial);
}

/// Search uses only the downloaded catalogue and bundled translations.
/// Multiple words can match both a city and its country, in any order.
@visibleForTesting
bool locationMatchesQuery(
  Location location,
  String query,
  String languageCode,
) => _matchesTerms(location, _searchTerms(query), languageCode);

List<String> _searchTerms(String query) => normalizeLocationSearch(
  query,
).split(' ').where((s) => s.isNotEmpty).toList(growable: false);

bool _matchesTerms(Location location, List<String> terms, String languageCode) {
  if (terms.isEmpty) return true;
  final countryCode = normalizeLocationCountryCode(location.countryCode);
  final ownText = normalizeLocationSearch(
    [
      location.city,
      location.displayName,
      location.countryCode,
      countryCode,
      locationCountryName(location, languageCode),
    ].join(' '),
  );
  final haystack = '$ownText ${_countrySearchText(countryCode)}';
  return terms.every((term) => _containsTerm(haystack, term));
}

/// Country names in every bundled language, normalized once per country:
/// they do not depend on the location or the query.
final _countrySearchCache = <String, String>{};

String _countrySearchText(String countryCode) =>
    _countrySearchCache.putIfAbsent(
      countryCode,
      () => normalizeLocationSearch(
        [
          for (final language in localizedCountryNames.keys)
            countryName(countryCode, language),
          if (countryCode == 'GB') 'UK Britain',
          if (countryCode == 'US') 'USA United States America',
        ].join(' '),
      ),
    );

// Remove combining accents only on Latin and Greek letters. The same
// combining diaeresis distinguishes Cyrillic е from ё, and і from ї.
final _searchAccents = RegExp(
  r'([\p{Script=Latin}\p{Script=Greek}])[\u0300-\u036f]+',
  unicode: true,
);
final _searchSeparators = RegExp(r'[^\p{L}\p{M}\p{N}]+', unicode: true);
// A decomposed Hangul syllable can also end in a trailing jamo (각 vs 가).
final _continuation = RegExp(r'[\p{M}\u11a8-\u11c2]', unicode: true);

/// Shared by the query, every catalogue field and the country-local city key.
String normalizeLocationSearch(String value) {
  final canonical = unicodeNfd(value).toLowerCase();
  final text = canonical.replaceAllMapped(_searchAccents, (match) => match[1]!);
  final buffer = StringBuffer();
  for (final rune in text.runes) {
    final char = String.fromCharCode(rune);
    buffer.write(char == 'ς' ? 'σ' : latinSearchReplacements[char] ?? char);
  }
  return buffer.toString().replaceAll(_searchSeparators, ' ').trim();
}

// A substring may end inside a word, but never just before a voicing,
// vowel or tone mark. In NFD, a plain は would otherwise also match ば.
bool _containsTerm(String text, String term) {
  var offset = text.indexOf(term);
  while (offset != -1) {
    final end = offset + term.length;
    if (_continuation.matchAsPrefix(text, end) == null) return true;
    offset = text.indexOf(term, offset + 1);
  }
  return false;
}
