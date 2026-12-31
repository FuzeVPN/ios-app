import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/l10n/app_copy.dart';
import 'package:fuzevpn_ios/l10n/generated/app_localizations.dart';

/// Texts without a visible reader in the sources of this app.
const _unread = {
  // 'protection.guideStep$step'
  'protection.guideStep1',
  'protection.guideStep2',
  'protection.guideStep3',
  // Still read by the Android client.
  'notice.deviceLimit.title',
  'notice.generic.message',
  'notice.permissionDenied.title',
  'notice.sessionExpired.message',
  // Read by no client.
  'billing.choosePlan',
  'connection.prepare',
  'devices.profileStatus',
  'google.cancelled',
  'google.emailSent',
  'google.identityConflict',
  'google.restart',
  'guest.signOutWarning',
  'language.de',
  'language.en',
  'language.es',
  'language.fr',
  'locations.cities',
  'locations.lockedMigration',
  'locations.lockedTunnel',
  'locations.none',
  'locations.results',
  'locations.select',
  'nav.devices',
  'notice.connectionFailed.title',
  'notice.deviceLimit.message',
  'notice.emailVerification.message',
  'notice.emailVerification.title',
  'notice.generic.title',
  'notice.identityRenewal.message',
  'notice.identityRenewal.title',
  'notice.migrationBlocked.message',
  'notice.migrationBlocked.title',
  'notice.migrationPending.message',
  'notice.migrationPending.title',
  'notice.networkUnavailable.message',
  'notice.networkUnavailable.title',
  'notice.openvpnStart.title',
  'notice.rateLimited.title',
  'notice.sessionExpired.title',
  'notice.tlsFailed.message',
  'notice.tlsFailed.title',
  'notice.tunRejected.message',
  'notice.tunRejected.title',
  'notice.wireguardTimeout.message',
  'notice.wireguardTimeout.title',
  'protection.dialogMessage',
  'welcome.viewPlans',
};

/// Steps timed by the diagnostics, named like the texts of a migration.
const _diagnosticSteps = {'migration.total', 'migration.retry_wait'};

/// An unknown key shows its own name on screen, without a compile error, and
/// an unread text is still translated into every language. Both only appear
/// when the sources are compared with the catalogue.
void main() {
  final code = [
    for (final file in Directory('lib').listSync(recursive: true))
      if (file is File &&
          file.path.endsWith('.dart') &&
          !file.uri.path.contains('lib/l10n/'))
        file.readAsStringSync(),
  ].join('\n');
  final resolver = File('lib/l10n/app_copy.dart').readAsStringSync();
  final source = File('lib/l10n/app_en.arb').readAsStringSync();
  final catalogue = jsonDecode(source) as Map<String, Object?>;
  final keys = {
    for (final name in catalogue.keys)
      if (!name.startsWith('@')) name.replaceAll('_', '.'),
  };
  Set<String> find(String pattern, String source) => {
    for (final match in RegExp(pattern).allMatches(source)) match[1]!,
  };
  const literal = r"'([a-z]\w*(?:\.\w+)+)(?<!\.dart)'";
  final written = find(literal, code).difference(_diagnosticSteps);

  test('every text key written in the app exists', () {
    final l10n = lookupAppLocalizations(const Locale('en'));
    final sections = {for (final key in keys) key.split('.').first};
    final used = {
      ...find(r"copy\(\s*'([^'$]+)'", code),
      // Keys kept in a message or a notice before they reach copy().
      ...written.where((key) => sections.contains(key.split('.').first)),
    };
    expect(used, hasLength(greaterThan(400)));
    expect(used.where((key) => AppCopy.resolve(l10n, key) == key), isEmpty);
  });

  test('every text of the catalogue is read by the app', () {
    final getters = find(r'\.(\w+)', '$code\n$resolver');
    final read = {
      ...written,
      for (final name in getters) name.replaceAll('_', '.'),
    };
    // A key that AppCopy resolves itself needs a caller as well.
    final unread = {
      ...keys.difference(read),
      ...find(literal, resolver).difference(written),
    };
    expect(unread.difference(_unread), isEmpty, reason: 'texts without reader');
    expect(_unread.difference(unread), isEmpty, reason: 'needless exceptions');
  });
}
