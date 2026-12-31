// The Runner privacy manifest declares what the app collects, no more and no
// less, and the tunnel extension, which parses untrusted traffic, has no
// access to the Keychain group of the app (the key of its store) and keeps no
// file.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/core/platform_features.dart';

/// Data the app can send, including social sign-in and opt-in diagnostics.
const Set<String> _collected = <String>{
  'EmailAddress',
  'Name',
  'UserID',
  'DeviceID',
  'PurchaseHistory',
  'PerformanceData',
  'OtherDiagnosticData',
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
  testWidgets('the iOS manifest follows the diagnostic upload capability', (
    tester,
  ) async {
    final types = _collectedTypes(_read('ios/Runner/PrivacyInfo.xcprivacy'));
    expect(PlatformFeatures.supportsDiagnosticUpload, isTrue);
    for (final name in ['PerformanceData', 'OtherDiagnosticData']) {
      expect(
        types.containsKey(name),
        PlatformFeatures.supportsDiagnosticUpload,
        reason: 'Review $name and docs/IOS.md when enabling iOS uploads.',
      );
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  test('the manifest declares what is collected, linked to the account, '
      'without tracking, for the app functionality', () {
    final Map<String, String> declared = _collectedTypes(
      _read('ios/Runner/PrivacyInfo.xcprivacy'),
    );
    expect(declared.keys.toSet(), _collected);
    for (final MapEntry(key: type, value: entry) in declared.entries) {
      expect(
        entry,
        matches(
          RegExp(r'<key>NSPrivacyCollectedDataTypeLinked</key>\s*<true/>'),
        ),
        reason: type,
      );
      expect(
        entry,
        matches(
          RegExp(r'<key>NSPrivacyCollectedDataTypeTracking</key>\s*<false/>'),
        ),
        reason: type,
      );
      expect(
        entry,
        contains('NSPrivacyCollectedDataTypePurposeAppFunctionality'),
        reason: type,
      );
    }
  });

  // The shared registration form asks for a phone number and an address. To
  // open it is to collect them: the manifest and docs/IOS.md change first.
  test('no page opens the form that asks for a phone number', () {
    final String sources = <String>[
      for (final FileSystemEntity entity in Directory(
        'lib',
      ).listSync(recursive: true))
        if (entity is File && entity.path.endsWith('.dart'))
          entity.readAsStringSync(),
    ].join('\n');
    // Its constructor aside.
    const String opened = r'(?<!\w)AuthenticationPage\((?!\{)';
    final int pages = RegExp(opened).allMatches(sources).length;
    expect(pages, greaterThan(0));
    expect(
      RegExp('$opened[^;]*?loginOnly: true').allMatches(sources),
      hasLength(pages),
    );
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

  test('the extension keeps no connection history and removes the old one', () {
    final Map<String, String> sources = <String, String>{
      for (final FileSystemEntity entity in Directory(
        'ios/PacketTunnel',
      ).listSync(recursive: true))
        if (entity is File &&
            RegExp(r'\.(swift|mm|c|cpp|h|hpp)$').hasMatch(entity.path))
          entity.path: entity.readAsStringSync(),
    };
    expect(sources, isNotEmpty);
    for (final MapEntry(key: path, value: source) in sources.entries) {
      for (final String api in <String>[
        'native_diagnostic.log',
        'O_CREAT',
        'createDirectory(',
        'createFile(',
        'FileHandle',
        '.write(to:',
        'fopen(',
        'ofstream',
      ]) {
        expect(source.contains(api), isFalse, reason: '$path uses $api');
      }
    }
    final String provider = _read(
      'ios/PacketTunnel/Core/PacketTunnelProvider.swift',
    );
    final int start = provider.indexOf(
      'private static func removeConnectionHistory() {',
    );
    expect(start, greaterThanOrEqualTo(0));
    final String removal = provider.substring(
      start,
      provider.indexOf('\n    }\n', start),
    );
    expect(removal, contains('DispatchQueue.global(qos: .utility).async {'));
    expect(
      removal,
      contains('"Library/Application Support/FuzeTunnel", isDirectory: true)'),
    );
    expect('removeItem('.allMatches(removal), hasLength(1));
    // The folder next to it holds the store of the app.
    expect(
      sources.values.where((source) => source.contains('/FuzeVPN')),
      isEmpty,
    );
    expect('removeItem('.allMatches(sources.values.join()), hasLength(1));
  });

  // tools/tests/PacketTunnelTests.swift covers the stage itself.
  test('the end of a stop shows in the system log', () {
    final String provider = _read(
      'ios/PacketTunnel/Core/PacketTunnelProvider.swift',
    );
    final int stage = provider.indexOf(
      'let stage = TunnelShutdown.finalStage(controllers,',
    );
    final int logged = provider.indexOf(
      r'TunnelLog.provider.notice("provider \(stage, privacy: .public)")',
    );
    expect(stage, greaterThanOrEqualTo(0));
    expect(logged, greaterThan(stage));
    expect(provider.indexOf('completionHandler()', logged), greaterThan(logged));
  });
}
