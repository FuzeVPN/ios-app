import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/core/location_grouping.dart';
import 'package:fuzevpn_ios/core/location_presentation.dart';
import 'package:fuzevpn_ios/core/models.dart';
import 'package:fuzevpn_ios/l10n/translated_countries.dart';

import 'support/audit10_l10n_nfd.dart' show decompositions;

void main() {
  test('audit10 picker country exact and decomposed', () {
    int total = 0, changed = 0, misses = 0;
    final failures = <String, int>{};
    final samples = <String, String>{};
    final missingCodes = <String>{};
    for (final pack in translatedCountryNames.entries) {
      for (final entry in pack.value.entries) {
        final name = entry.value;
        final nfd = name.split('').map((ch) => decompositions[ch] ?? ch).join();
        total++;
        final row = Location(
          id: 'test-01',
          city: 'Centre',
          countryCode: entry.key,
          displayName: 'Centre 1',
        );
        if (!locationMatchesQuery(row, name, pack.key)) misses++;
        if (nfd == name) continue;
        changed++;
        if (!locationMatchesQuery(row, nfd, pack.key)) {
          failures.update(pack.key, (v) => v + 1, ifAbsent: () => 1);
          samples.putIfAbsent(pack.key, () => '${entry.key} $name');
          missingCodes.add(entry.key);
        }
      }
    }
    expect(total, greaterThanOrEqualTo(18480));
    expect(changed, greaterThanOrEqualTo(3220));
    expect(missingCodes, isEmpty, reason: samples.toString());
    expect(misses, 0);
    expect(failures, isEmpty);
  });
  for (final (lang, code, city) in const [
    ('fr', 'FR', 'Orléans'),
    ('uk', 'UA', 'Київ'),
    ('ru', 'RU', 'Майкоп'),
    ('ar', 'AE', 'أبو ظبي'),
    ('ta', 'IN', 'கோவை'),
  ]) {
    test('audit10 picker city $lang $city', () {
      final nfd = city.split('').map((ch) => decompositions[ch] ?? ch).join();
      expect(city, isNot(nfd));
      final places = [
        for (final (i, s) in [city, nfd].indexed)
          Location(
            id: 'node-$i',
            city: s,
            countryCode: code,
            displayName: '$s $i',
          ),
      ];
      final groups = groupLocations(places, languageCode: lang);
      expect(
        (
          groups.single.cities.length,
          locationMatchesQuery(places.first, nfd, lang),
        ),
        (1, true),
      );
    });
  }
}
