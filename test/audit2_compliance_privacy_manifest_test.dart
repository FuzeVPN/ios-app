// The Runner privacy manifest declares what the registration form sends, and
// the tunnel extension, which parses untrusted traffic, has no access to the
// Keychain group of the app (the key of its store).
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/core/models.dart';

/// Collected data type of each field of the registration request; null for a
/// field that is not personal data.
const Map<String, String?> _registrationDataTypes = <String, String?>{
  'email': 'EmailAddress',
  'password': null,
  'first_name': 'Name',
  'last_name': 'Name',
  'phone': 'PhoneNumber',
  'address_line1': 'PhysicalAddress',
  'address_line2': 'PhysicalAddress',
  'postal_code': 'PhysicalAddress',
  'city': 'PhysicalAddress',
  'country_code': 'PhysicalAddress',
  'terms_accepted': null,
  'privacy_accepted': null,
};

String _read(String path) => File(path).readAsStringSync();

/// The collected data entries of a privacy manifest, by type.
Map<String, String> _collectedTypes(String manifest) {
  final String collected = RegExp(
    r'<key>NSPrivacyCollectedDataTypes</key>\s*<array>(.*?)</array>\s*<key>',
    dotAll: true,
  ).firstMatch(manifest)!.group(1)!;
  return <String, String>{
    for (final RegExpMatch entry in RegExp(
      r'<dict>(.*?)</dict>',
      dotAll: true,
    ).allMatches(collected))
      RegExp(
        r'<string>NSPrivacyCollectedDataType(\w+)</string>',
      ).firstMatch(entry.group(1)!)!.group(1)!: entry.group(
        1,
      )!,
  };
}

void main() {
  test('every personal field sent at registration is declared, linked to the '
      'account, without tracking, for the app functionality', () {
    const request = RegisterAccountRequest(
      email: 'user@example.com',
      password: 'password',
      firstName: 'Ada',
      lastName: 'Lovelace',
      phone: '+33600000000',
      addressLine1: '1 rue Exemple',
      postalCode: '75001',
      city: 'Paris',
      countryCode: 'FR',
      termsAccepted: true,
      privacyAccepted: true,
    );
    final Set<String> fields = request.toJson().keys.toSet();
    expect(
      fields.difference(_registrationDataTypes.keys.toSet()),
      isEmpty,
      reason: 'classify each new registration field',
    );
    final Map<String, String> declared = _collectedTypes(
      _read('ios/Runner/PrivacyInfo.xcprivacy'),
    );
    final Set<String> required = <String>{
      for (final String field in fields) ?_registrationDataTypes[field],
    };
    expect(required, containsAll(<String>['Name', 'PhoneNumber']));
    for (final String type in required) {
      final String? entry = declared[type];
      expect(entry, isNotNull, reason: '$type is not declared');
      expect(
        entry,
        matches(
          RegExp(r'<key>NSPrivacyCollectedDataTypeLinked</key>\s*<true/>'),
        ),
      );
      expect(
        entry,
        matches(
          RegExp(r'<key>NSPrivacyCollectedDataTypeTracking</key>\s*<false/>'),
        ),
      );
      expect(
        entry,
        contains('NSPrivacyCollectedDataTypePurposeAppFunctionality'),
      );
    }
  });

  test('only the app holds the Keychain group of its store', () {
    expect(
      _read('ios/Runner/Runner.entitlements'),
      contains('<key>keychain-access-groups</key>'),
    );
    expect(
      _read('ios/Runner/Info.plist'),
      contains('<key>FuzeKeychainAccessGroup</key>'),
    );
    expect(
      _read('ios/PacketTunnel/PacketTunnel.entitlements'),
      isNot(contains('keychain-access-groups')),
    );
    expect(
      _read('ios/PacketTunnel/Info.plist'),
      isNot(contains('FuzeKeychainAccessGroup')),
    );
    for (final String folder in <String>['ios/PacketTunnel', 'ios/Shared']) {
      for (final FileSystemEntity entity in Directory(
        folder,
      ).listSync(recursive: true)) {
        if (entity is! File ||
            !RegExp(r'\.(swift|m|mm|c|cc|cpp|h|hpp)$').hasMatch(entity.path)) {
          continue;
        }
        final String source = entity.readAsStringSync(encoding: latin1);
        for (final String api in <String>[
          'SecItem',
          'kSecAttrAccessGroup',
          'FuzeKeychainAccessGroup',
        ]) {
          expect(
            source.contains(api),
            isFalse,
            reason: '${entity.path} uses $api',
          );
        }
      }
    }
  });
}
