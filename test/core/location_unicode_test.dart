import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/core/location_grouping.dart';
import 'package:fuzevpn_ios/core/location_presentation.dart';
import 'package:fuzevpn_ios/core/models.dart';
import 'package:fuzevpn_ios/core/unicode_nfd.dart';
import 'package:fuzevpn_ios/l10n/translated_countries.dart';

import '../support/audit10_l10n_nfd.dart' as fixture;

// An unknown country and an unrelated display name prevent a match via a
// country translation or server alias from hiding an incorrect city key.
Location _city(String city, String id) =>
    Location(id: id, city: city, countryCode: 'XY', displayName: '99');

void main() {
  test('city search and grouping in both directions across all packs', () {
    var changed = 0;
    expect(translatedCountryNames, hasLength(70));
    for (final pack in translatedCountryNames.entries) {
      for (final name in pack.value.values) {
        final nfd =
            fixture.reorder[name] ??
            name.runes.map((rune) {
              final char = String.fromCharCode(rune);
              return fixture.decompositions[char] ?? char;
            }).join();
        expect(unicodeNfd(name), nfd, reason: name);
        if (nfd == name) continue;
        changed++;
        final first = _city(name, '1');
        final second = _city(nfd, '2');
        final grouped = groupLocations([second, first], languageCode: pack.key);
        expect(grouped.single.cities.single.servers, [first, second]);
        expect(
          locationMatchesQuery(first, nfd, pack.key),
          isTrue,
          reason: name,
        );
        expect(
          locationMatchesQuery(second, name, pack.key),
          isTrue,
          reason: name,
        );
        expect(
          locationMatchesQuery(first, nfd.toUpperCase(), pack.key),
          isTrue,
          reason: name,
        );
      }
    }
    expect(changed, 3220);
  });

  test(
    'combining marks reorder across runes but equal classes stay in order',
    () {
      expect(unicodeNfd('ё\u0323'), 'е\u0323\u0308');
      expect(unicodeNfd('\u0308\u0323а'), '\u0323\u0308а');
      expect(unicodeNfd('ё\u0301'), 'е\u0308\u0301');
      expect(unicodeNfd('е\u0301\u0308'), 'е\u0301\u0308');
      expect(unicodeNfd('\u{2f800}'), '\u4e3d');
      expect(unicodeNfd('²'), '²');
      final server = _city('ё\u0323', '1');
      expect(locationMatchesQuery(server, 'е\u0323\u0308', 'ru'), isTrue);
      expect(locationMatchesQuery(server, 'е\u0308\u0323', 'ru'), isTrue);
    },
  );

  for (final words in const [
    ['は', 'ば', 'ぱ'],
    ['ツ', 'ヅ'],
    ['가', '각', '간'],
    ['и', 'й'],
    ['е', 'ё'],
    ['ا', 'أ', 'إ', 'آ'],
    ['கெ', 'கொ', 'கௌ'],
    ['กิ', 'กิ่'],
  ]) {
    test('search and grouping preserve distinct sounds in $words', () {
      final cities = [for (final word in words) _city(word, word)];
      final groups = groupLocations(cities, languageCode: 'en');
      expect(groups.single.cities, hasLength(words.length));
      for (final city in cities) {
        for (final word in words) {
          expect(locationMatchesQuery(city, word, 'en'), city.city == word);
        }
      }
    });
  }

  test(
    'later valid substring, server name and Latin accents remain usable',
    () {
      expect(locationMatchesQuery(_city('ばはな', '1'), 'は', 'ja'), isTrue);
      const server = Location(
        id: 'one',
        city: 'Paris',
        countryCode: 'FR',
        displayName: 'Киі\u0308в 02',
      );
      expect(locationMatchesQuery(server, 'КИЇВ paris 02', 'fr'), isTrue);
      for (final (label, plain) in [
        ('A\u030aland', 'Aland'),
        ('São-Paulo', 'Sao-Paulo'),
        ('Łódź', 'Lodz'),
      ]) {
        final variants = [_city(plain, '1'), _city(label, '2')];
        for (final input in [variants, variants.reversed]) {
          final groups = groupLocations(input, languageCode: 'fr');
          expect(groups.single.cities.single.name, label);
        }
      }
    },
  );
}
