import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/core/location_grouping.dart';
import 'package:fuzevpn_ios/core/location_presentation.dart';
import 'package:fuzevpn_ios/core/models.dart';

import 'package:fuzevpn_ios/l10n/generated/app_localizations.dart';
import 'package:fuzevpn_ios/l10n/translated_countries.dart';

import 'session/support/session_harness.dart';
import 'support/audit10_l10n_nfd.dart';
import 'support/interface_harness.dart';

String nfd(String name) =>
    reorder[name] ??
    name.runes.map((r) {
      final c = String.fromCharCode(r);
      return decompositions[c] ?? c;
    }).join();

void main() {
  setUpAll(loadAppFonts);

  for (final variant in ['exact', 'nfd', 'uppercase']) {
    test('audit10 l10n all countries $variant', () {
      var total = 0, changed = 0, missed = 0, unequal = 0;
      final samples = <String, String>{};
      final failures = <String, int>{};
      for (final lang in translatedCountryNames.keys) {
        for (final entry in translatedCountryNames[lang]!.entries) {
          final code = entry.key, name = entry.value;
          final location = Location(
            id: 'node',
            city: 'Sample',
            countryCode: code,
            displayName: 'Sample 1',
          );
          final query = switch (variant) {
            'nfd' => nfd(name),
            'uppercase' => name.toUpperCase(),
            _ => name,
          };
          total++;
          if (query == name && variant != 'exact') continue;
          if (query != name) changed++;
          if (normalizeLocationSearch(name) != normalizeLocationSearch(query)) {
            unequal++;
          }
          if (!locationMatchesQuery(location, query, lang)) {
            missed++;
            failures[lang] = 1 + (failures[lang] ?? 0);
            samples.putIfAbsent(lang, () => '$code $name vs $query');
          }
        }
      }
      debugPrint(
        'audit10 countries $variant total=$total changed=$changed unequal=$unequal missed=$missed byLanguage=$failures samples=$samples',
        wrapWidth: 1600,
      );
      expect(total, 18480);
      expect(missed, 0, reason: '$variant: $failures');
    });
  }

  for (final (lang, code, city) in [
    ('ru', 'US', 'New York'),
    ('ja', 'DE', 'Berlin'),
  ]) {
    test('audit10 l10n search NFD $lang', () {
      final location = Location(
        id: 'node',
        city: city,
        displayName: '$city 1',
        countryCode: code,
      );
      final label = countryName(code, lang);
      expect(nfd(label), isNot(label));
      expect(locationMatchesQuery(location, label, lang), isTrue);
      expect(
        locationMatchesQuery(location, nfd(label), lang),
        isTrue,
        reason: '$label / ${nfd(label)}',
      );
    });
  }
  for (final (lang, code, city) in [
    ('de', 'DE', 'München'),
    ('uk', 'UA', 'Київ'),
    ('ru', 'RU', 'Йошкар-Ола'),
  ]) {
    test('audit10 l10n one city $lang', () {
      expect(nfd(city), isNot(city));
      final groups = groupLocations([
        for (final (index, label) in [city, nfd(city)].indexed)
          Location(
            id: 'node-$index',
            city: label,
            countryCode: code,
            displayName: '$label $index',
          ),
      ], languageCode: lang);
      expect(groups.single.cities.map((c) => c.key), hasLength(1));
    });
  }
  for (final lang in ['fr', 'ar', 'fa', 'ps', 'ur']) {
    testWidgets('audit10 l10n measure device text $lang', (t) async {
      usePhone(t, phoneMax);
      final h = await InterfaceHarness.account();
      addTearDown(h.close);
      h.api.onDevices = (_) async =>
          const DeviceList(limit: 5, devices: [registeredDevice]);
      await h.controller.refreshDevices();
      final l = lookupAppLocalizations(Locale(lang));
      await h.showHome(t, locale: Locale(lang));
      await t.tap(find.text(l.nav_account));
      await t.pumpAndSettle();
      final label = l.devices_used('1', '5');
      final src = find.text(label);
      await scrollToSee(t, src);
      final r = t.renderObject<RenderParagraph>(src);
      double x(String c) => r
          .getBoxesForSelection(
            TextSelection(
              baseOffset: label.indexOf(c),
              extentOffset: label.indexOf(c) + 1,
            ),
          )
          .single
          .left;
      final positions = [x('1'), x('/'), x('5')];
      debugPrint('audit10 fraction $lang $label $positions');
      await t.pumpWidget(const SizedBox.shrink());
      expect(
        positions.toSet(),
        hasLength(3),
      ); // Observation only, no assumption about reading order.
    }, variant: iosOnly);
  }
}
