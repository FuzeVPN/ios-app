import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/core/location_grouping.dart';
import 'package:fuzevpn_ios/core/location_presentation.dart';
import 'package:fuzevpn_ios/core/models.dart';

void main() {
  for (final (language, country, query, variant) in const [
    ('el', 'CA', 'Καναδάς', 'unchanged'),
    ('el', 'CA', 'ΚΑΝΑΔΆΣ', 'uppercase'),
    ('el', 'US', 'ΗΝΩΜΈΝΕΣ ΠΟΛΙΤΕΊΕΣ', 'uppercase'),
    ('de', 'TR', 'TU\u0308RKEI', 'uppercase + NFD'),
    ('ja', 'DE', 'ドイツ', 'NFC'),
    ('ja', 'DE', 'ト\u3099イツ', 'NFD'),
    ('el', 'FR', 'Γαλλι\u0301α', 'NFD'),
    ('ko', 'US', '\u1106\u1175\u1100\u116E\u11A8', 'NFD'),
  ]) {
    test('audit9 l10n search $language $country $variant', () {
      final city = const {
        'CA': 'Montréal',
        'US': 'New York',
        'TR': 'Istanbul',
        'DE': 'Frankfurt',
        'FR': 'Paris',
      }[country]!;
      final location = Location(
        id: 'server-1',
        city: city,
        countryCode: country,
        displayName: '$city 1',
      );
      final name = countryName(country, language);
      expect(locationMatchesQuery(location, name, language), isTrue);
      expect(
        locationMatchesQuery(location, query, language),
        isTrue,
        reason:
            '$name [${normalizeLocationSearch(name)}] vs '
            '$query [${normalizeLocationSearch(query)}]',
      );
    });
  }
  test('audit9 l10n preserves different kana sounds', () {
    final forms = ['は', 'ば', 'ぱ'].map(normalizeLocationSearch);
    expect(forms.toSet(), hasLength(3));
    expect(normalizeLocationSearch('ぱ'), normalizeLocationSearch('は\u309a'));
  });
  for (final (language, code, name, query) in const [
    ('ko', 'KR', '서울', '\u1109\u1165\u110b\u116e\u11af'),
    ('de', 'DE', 'München', 'Mu\u0308nchen'),
    ('ja', 'JP', 'つくば', 'つくは\u3099'),
  ]) {
    test('audit9 l10n city $language NFC and NFD', () {
      final groups = groupLocations([
        for (final (i, city) in [name, query].indexed)
          Location(
            id: 'server-$i',
            city: city,
            countryCode: code,
            displayName: '$city $i',
          ),
      ], languageCode: language);
      expect(groups.single.cities, hasLength(1));
      expect(groups.single.cities.single.servers, hasLength(2));
    });
  }
}
