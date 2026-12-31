import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/core/connection_timing.dart';
import 'package:fuzevpn_ios/core/excluded_apps.dart';
import 'package:fuzevpn_ios/core/models.dart';
import 'package:fuzevpn_ios/core/repositories.dart';
import 'package:fuzevpn_ios/core/stealth.dart';
import 'package:fuzevpn_ios/native_vpn_bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const MethodChannel channel = MethodChannel('fuzevpn.storage.contract.test');
  late List<MethodCall> calls;
  late Map<String, Object?> responses;
  late NativeVpnBridge bridge;
  late NativeSecureStore store;

  setUp(() {
    calls = <MethodCall>[];
    responses = <String, Object?>{};
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async {
          calls.add(call);
          return responses[call.method];
        });
    bridge = NativeVpnBridge(
      channel: channel,
      events: const EventChannel('fuzevpn.storage.contract.events.test'),
    );
    store = NativeSecureStore(bridge);
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  test(
    'favorites persist with typed IDs and no arbitrary storage keys',
    () async {
      expect(await bridge.readFavoriteLocations(), isEmpty);
      responses['storageReadFavoriteLocations'] = ['fr-01', 'de-02', 'fr-01'];
      expect(await bridge.readFavoriteLocations(), {'fr-01', 'de-02'});
      await bridge.writeFavoriteLocations({'fr-01', 'de-02'});
      expect(calls.last.method, 'storageWriteFavoriteLocations');
      expect(calls.last.arguments, {
        'value': ['de-02', 'fr-01'],
      });
      responses['storageReadFavoriteLocations'] = ['../invalid'];
      await expectLater(
        bridge.readFavoriteLocations(),
        throwsA(isA<NativeVpnException>()),
      );
    },
  );

  test('favorites have their own timing stages', () async {
    final List<String> lines = <String>[];
    await ConnectionTiming.run('startup', () async {
      await bridge.readFavoriteLocations();
      await bridge.writeFavoriteLocations({'fr-01'});
    }, sink: lines.add);
    expect(
      lines
          .map(
            (String line) =>
                (jsonDecode(line.substring('FuzeVpnTiming '.length))
                    as Map<String, dynamic>)['stage'],
          )
          .toSet(),
      <String>{
        'startup',
        'rpc.storageReadFavoriteLocations',
        'rpc.storageWriteFavoriteLocations',
      },
    );
    expect(lines.join(), isNot(contains('fr-01')));
  });

  // Split tunneling: package names only cross the channel, sorted; an icon
  // size is bounded; the state names the list a connected tunnel started with.
  test('excluded apps cross the channel as package names only', () async {
    expect(await bridge.readExcludedApps(), isEmpty);
    responses['storageReadExcludedApps'] = [
      'org.example.bank',
      'com.example.game',
    ];
    expect(await bridge.readExcludedApps(), {
      'org.example.bank',
      'com.example.game',
    });
    responses['storageReadExcludedApps'] = ['../invalid'];
    await expectLater(
      bridge.readExcludedApps(),
      throwsA(
        isA<NativeVpnException>().having(
          (NativeVpnException error) => error.code,
          'code',
          'secure_storage_corrupt',
        ),
      ),
    );
    await bridge.writeExcludedApps({'org.example.bank', 'com.example.game'});
    expect(calls.last.method, 'storageWriteExcludedApps');
    expect(calls.last.arguments, {
      'value': ['com.example.game', 'org.example.bank'],
    });
    final int sent = calls.length;
    expect(
      () => bridge.writeExcludedApps({'not a package'}),
      throwsFormatException,
    );
    expect(calls, hasLength(sent));
    _expectNoFreeStorageKeys(calls);
  });

  test('launchable apps and icons are checked before use', () async {
    responses['listLaunchableApps'] = [
      {'package': 'org.example.bank', 'label': 'Bank\napp'},
      {'package': 'com.example.game', 'label': ''},
      {'package': '../x', 'label': 'X'},
      'junk',
    ];
    final List<InstalledApp> apps = await bridge.launchableApps();
    expect(apps.map((InstalledApp app) => app.packageName), [
      'org.example.bank',
      'com.example.game',
    ]);
    expect(apps.map((InstalledApp app) => app.label), [
      'Bank app',
      'com.example.game',
    ]);
    responses['getAppIcon'] = Uint8List.fromList([137, 80, 78, 71]);
    expect(await bridge.appIcon('org.example.bank', 999), hasLength(4));
    expect(calls.last.arguments, {'package': 'org.example.bank', 'size': 256});
    final int sent = calls.length;
    expect(await bridge.appIcon('../x', 48), isNull);
    expect(calls, hasLength(sent));
    responses['getAppIcon'] = null;
    expect(await bridge.appIcon('com.example.game', 8), isNull);
    expect(calls.last.arguments, {'package': 'com.example.game', 'size': 16});
  });

  test('the state names the excluded apps of the connected tunnel', () {
    VpnRuntimeState state(Object? apps) => VpnRuntimeState.fromWire({
      'status': 'connected',
      'protocol': 'wireguard',
      'excluded_apps': apps,
    });
    expect(
      state([
        'org.example.bank',
        'com.example.game',
        'org.example.bank',
      ]).excludedApps,
      ['com.example.game', 'org.example.bank'],
    );
    expect(state(<Object?>[]).excludedApps, isEmpty);
    expect(state(null).excludedApps, isNull);
    expect(state(['org.example.bank', '../x']).excludedApps, isNull);
    expect(state('org.example.bank').excludedApps, isNull);
    final filtered = VpnRuntimeState.fromWire({
      'status': 'connected',
      'excluded_apps': ['org.example.bank'],
      'skipped_exclusions': ['org.example.gone'],
    }).copyWith(systemProtection: const SystemVpnProtection(lockdown: true));
    expect(filtered.excludedApps, ['org.example.bank']);
    expect(filtered.skippedExclusions, ['org.example.gone']);
    expect(
      VpnRuntimeState.fromWire({
        'status': 'connected',
        'skipped_exclusions': ['../x'],
      }).skippedExclusions,
      isEmpty,
    );
    expect(
      state(<String>[])
          .copyWith(systemProtection: const SystemVpnProtection(lockdown: true))
          .excludedApps,
      isEmpty,
    );
  });

  test(
    'diagnostic consent is a typed encrypted preference, disabled by default',
    () async {
      expect(await bridge.readAutomaticDiagnostics(userId: 'owner'), isFalse);
      responses['storageReadAutomaticDiagnostics'] = true;
      expect(await bridge.readAutomaticDiagnostics(userId: 'owner'), isTrue);
      responses['storageReadAutomaticDiagnostics'] = false;
      expect(await bridge.readAutomaticDiagnostics(userId: 'other'), isFalse);
      await bridge.writeAutomaticDiagnostics('owner');
      await bridge.writeAutomaticDiagnostics(null);
      expect(calls.map((call) => call.method), [
        'storageReadAutomaticDiagnostics',
        'storageReadAutomaticDiagnostics',
        'storageReadAutomaticDiagnostics',
        'storageWriteAutomaticDiagnostics',
        'storageWriteAutomaticDiagnostics',
      ]);
      expect(calls[1].arguments, {'account_id': 'owner'});
      expect(calls[2].arguments, {'account_id': 'other'});
      expect(calls[3].arguments, {'value': true, 'account_id': 'owner'});
      expect(calls[4].arguments, {'value': false});
    },
  );

  test(
    'a malformed consent response cannot enable automatic diagnostics',
    () async {
      responses['storageReadAutomaticDiagnostics'] = 'true';
      await expectLater(
        bridge.readAutomaticDiagnostics(userId: 'owner'),
        throwsA(
          isA<NativeVpnException>().having(
            (error) => error.code,
            'code',
            'secure_storage_corrupt',
          ),
        ),
      );
      expect(calls.single.method, 'storageReadAutomaticDiagnostics');
    },
  );

  test(
    'metadata uses its read-only method and keeps real version and build',
    () async {
      responses['getDiagnosticMetadata'] = <String, Object?>{
        'app_version': '1.2.3',
        'app_build': 123,
        'environment': <String, Object?>{
          'os_family': 'android',
          'os_major': 16,
          'android_sdk': 36,
          'architecture': 'arm64',
          'build_mode': 'release',
          'network_type': 'wifi',
        },
      };
      final DiagnosticPlatformGateway platform = bridge;
      expect(
        await platform.diagnosticMetadata(),
        responses['getDiagnosticMetadata'],
      );
      expect(calls.single.method, 'getDiagnosticMetadata');
      expect(calls.single.arguments, isNull);
    },
  );

  test(
    'diagnostic snapshot never invokes the ordinary state polling command',
    () async {
      responses['getDiagnosticSnapshot'] = <String, Object?>{
        'status': 'connected',
        'protocol': 'wireguard',
        'observed_at': 1755123456800,
        'sent_bytes': 0,
        'received_bytes': 31,
        'system_protection': {'always_on': false},
      };
      final state = await bridge.diagnosticSnapshot();
      expect(state.phase, VpnRuntimePhase.connected);
      expect(state.observedAt?.millisecondsSinceEpoch, 1755123456800);
      expect(state.sentBytes, 0);
      expect(state.receivedBytes, 31);
      expect(state.systemProtection.alwaysOn, isFalse);
      expect(state.systemProtection.lockdown, isNull);
      expect(state.locationId, isNull);
      expect(calls.single.method, 'getDiagnosticSnapshot');
      expect(calls.single.arguments, isNull);
    },
  );

  test(
    'absent diagnostic snapshot is not represented as observed idle',
    () async {
      await expectLater(
        bridge.diagnosticSnapshot(),
        throwsA(
          isA<NativeVpnException>().having(
            (error) => error.code,
            'code',
            'diagnostic_snapshot_unavailable',
          ),
        ),
      );
    },
  );

  test(
    'missing metadata fails without inventing version information',
    () async {
      await expectLater(
        bridge.diagnosticMetadata(),
        throwsA(
          isA<NativeVpnException>().having(
            (error) => error.code,
            'code',
            'diagnostic_metadata_unavailable',
          ),
        ),
      );
    },
  );

  test(
    'export passes one JSON object and distinguishes cancellation from success',
    () async {
      const json = '{"schema_version":1}';
      responses['exportDiagnosticReport'] = false;
      expect(await bridge.exportDiagnosticReport(json), isFalse);
      responses['exportDiagnosticReport'] = true;
      expect(await bridge.exportDiagnosticReport(json), isTrue);
      expect(calls.map((call) => call.method), [
        'exportDiagnosticReport',
        'exportDiagnosticReport',
      ]);
      expect(
        calls.every((call) => (call.arguments as Map)['json'] == json),
        isTrue,
      );
    },
  );

  test(
    'an absent export result is a failure, not a reported successful export',
    () async {
      await expectLater(
        bridge.exportDiagnosticReport('{}'),
        throwsA(
          isA<NativeVpnException>().having(
            (error) => error.code,
            'code',
            'diagnostic_export_failed',
          ),
        ),
      );
    },
  );

  for (final malformed in [
    'not-json',
    '{}',
    '{"device_id":"another-device"}',
  ]) {
    test(
      'malformed migration is reported without automatic deletion ($malformed)',
      () async {
        responses['storageReadLocationMigration'] = malformed;
        await expectLater(
          store.readLocationMigration(userId: 'user-a', deviceId: 'device-a'),
          throwsA(isA<CorruptLocationMigration>()),
        );
        expect(calls.map((call) => call.method), [
          'storageReadLocationMigration',
        ]);
        expect(calls.single.arguments, {
          'account_id': 'user-a',
          'device_id': 'device-a',
        });
      },
    );
  }

  test(
    'valid persisted migration keeps the existing wire format and device binding',
    () async {
      const migration = DeviceLocationMigration(
        migrationId: 'migration-a',
        deviceId: 'device-a',
        sourceLocationId: 'frankfurt-01',
        targetLocationId: 'frankfurt-02',
        status: LocationMigrationStatus.blocked,
      );
      responses['storageReadLocationMigration'] = jsonEncode(
        migration.toStorageJson(),
      );
      final result = await store.readLocationMigration(
        userId: 'user-a',
        deviceId: 'device-a',
      );
      expect(result?.migrationId, 'migration-a');
      expect(result?.deviceId, 'device-a');
      expect(result?.status, LocationMigrationStatus.blocked);
      expect(calls, hasLength(1));
      expect(migration.toStorageJson().containsKey('user_id'), isFalse);
    },
  );

  test(
    'session operations never expose a caller-selected storage key',
    () async {
      final AuthSession session = AuthSession(
        accessToken: 'secret-token',
        expiresAt: DateTime.utc(2027, 1, 2, 3, 4, 5),
      );

      await store.writeSession(session);
      await store.writeSession(session, userId: 'user-a');
      responses['storageReadSession'] = jsonEncode(<String, String>{
        'access_token': session.accessToken,
        'expires_at': session.expiresAt.toIso8601String(),
      });
      final AuthSession? restored = await store.readSession();
      await store.clearSession();

      expect(restored?.accessToken, session.accessToken);
      expect(calls.map((MethodCall call) => call.method), <String>[
        'storageWritePendingSession',
        'storageWriteAccountSession',
        'storageReadSession',
        'storageClearSession',
      ]);
      _expectNoFreeStorageKeys(calls);
    },
  );

  test('device and migration use dedicated native operations', () async {
    const DeviceLocationMigration migration = DeviceLocationMigration(
      migrationId: 'migration-a',
      deviceId: 'device-a',
      sourceLocationId: 'frankfurt-01',
      targetLocationId: 'frankfurt-02',
      status: LocationMigrationStatus.draining,
      retryAfterSeconds: 4,
    );

    await store.writeCurrentDeviceId(userId: 'user-a', deviceId: 'device-a');
    await store.writeLocationMigration(userId: 'user-a', migration: migration);
    await store.clearLocationMigration(userId: 'user-a', deviceId: 'device-a');

    expect(calls.map((MethodCall call) => call.method), <String>[
      'storageWriteCurrentDevice',
      'storageWriteLocationMigration',
      'storageClearLocationMigration',
    ]);
    final Map<Object?, Object?> migrationArguments =
        calls[1].arguments as Map<Object?, Object?>;
    expect(migrationArguments['device_id'], 'device-a');
    expect(migrationArguments['payload'], contains('migration-a'));
    _expectNoFreeStorageKeys(calls);
  });

  test(
    'first WireGuard registration is scoped to the account and key',
    () async {
      const location = Location(
        id: 'node-a',
        city: 'Paris',
        displayName: 'Paris A',
        countryCode: 'FR',
      );
      await bridge.rememberWireGuardRegistration(
        accountId: 'user-a',
        publicKey: 'enrolment-key',
        location: location,
      );
      final descriptor = {
        'location_id': 'node-a',
        'location_name': 'Paris A',
        'country_code': 'FR',
        'city': 'Paris',
      };
      responses['readWireGuardRegistration'] = descriptor;
      final result = await bridge.readWireGuardRegistration(
        accountId: 'user-a',
      );
      expect(result?.id, 'node-a');
      expect(result?.displayName, 'Paris A');
      expect(result?.supportedProtocols, {VpnProtocol.wireGuard});
      expect(calls.first.method, 'rememberWireGuardRegistration');
      expect(calls.first.arguments, {
        'account_id': 'user-a',
        'public_key': 'enrolment-key',
        ...descriptor,
      });
      expect(calls.last.arguments, {'account_id': 'user-a'});
      _expectNoFreeStorageKeys(calls);
    },
  );

  test('AmneziaWG enrolment and release cross the channel', () async {
    expect(await store.readAmneziaRelease(userId: 'user-a'), isFalse);
    responses['storageReadAmneziaRelease'] = true;
    expect(await store.readAmneziaRelease(userId: 'user-a'), isTrue);
    await store.writeAmneziaRelease(userId: 'user-a', pending: true);
    await store.writeAmneziaRelease(userId: 'user-a', pending: false);
    await store.writeAmneziaDeviceId(
      userId: 'user-a',
      deviceId: 'device-a',
      publicKey: 'public-key',
    );

    expect(calls.map((call) => call.method), <String>[
      'storageReadAmneziaRelease',
      'storageReadAmneziaRelease',
      'storageWriteAmneziaRelease',
      'storageWriteAmneziaRelease',
      'storageWriteCurrentDevice',
    ]);
    expect(calls[2].arguments, {'account_id': 'user-a', 'pending': true});
    expect(calls[3].arguments, {'account_id': 'user-a', 'pending': false});
    expect(calls[4].arguments, {
      'account_id': 'user-a',
      'device_id': 'device-a',
      'amnezia_public_key': 'public-key',
    });
    _expectNoFreeStorageKeys(calls);
  });

  test('application preferences are compile-time operations', () async {
    final AppPreferenceStore preferences = bridge;
    responses['storageReadThemeMode'] = 'dark';
    responses['storageReadVerificationNeeded'] = true;

    expect(await preferences.readThemeMode(), 'dark');
    await preferences.writeLocale('de');
    await preferences.writeLocale(null);
    await preferences.writeSelectedProtocol('openvpn');
    await preferences.writeSelectedLocation('frankfurt-02');
    expect(await preferences.readVerificationNeeded(userId: 'user-a'), isTrue);
    await preferences.writeVerificationNeeded(userId: 'user-a', value: false);

    expect(calls.map((MethodCall call) => call.method), <String>[
      'storageReadThemeMode',
      'storageWriteLocale',
      'storageWriteLocale',
      'storageWriteProtocol',
      'storageWriteLocation',
      'storageReadVerificationNeeded',
      'storageWriteVerificationNeeded',
    ]);
    expect(calls.map((call) => call.arguments), [
      null,
      {'value': 'de'},
      <String, Object?>{},
      {'value': 'openvpn'},
      {'value': 'frankfurt-02'},
      {'account_id': 'user-a'},
      {'account_id': 'user-a', 'value': false},
    ]);
    _expectNoFreeStorageKeys(calls);
  });

  test('the bridge reads stored choices and writes the theme once', () async {
    final AppPreferenceStore preferences = bridge;
    responses['storageReadLocale'] = 'fr';
    responses['storageReadProtocol'] = 'openvpn';
    responses['storageReadLocation'] = 'paris-01';
    expect(await preferences.readLocale(), 'fr');
    expect(await preferences.readSelectedProtocol(), 'openvpn');
    expect(await preferences.readSelectedLocation(), 'paris-01');
    await preferences.writeThemeMode('light');
    expect(calls.map((call) => call.method), [
      'storageReadLocale',
      'storageReadProtocol',
      'storageReadLocation',
      'storageWriteThemeMode',
    ]);
    expect(calls.last.arguments, {'value': 'light'});
    _expectNoFreeStorageKeys(calls);
  });

  test('certificate lifetime exposes metadata only', () async {
    responses['getOpenVpnCertificateStatus'] = <String, Object?>{
      'status': 'expiring',
      'not_after': '2026-09-03T12:00:00Z',
      'renewal_pending': true,
    };

    final OpenVpnCertificateStatus status = await bridge
        .getOpenVpnCertificateStatus(accountId: 'user-a', deviceId: 'device-a');

    expect(status.phase, OpenVpnCertificatePhase.expiring);
    expect(status.notAfter, DateTime.utc(2026, 9, 3, 12));
    expect(status.renewalPending, isTrue);
    expect(status.requiresRenewal, isTrue);
    expect(calls.single.method, 'getOpenVpnCertificateStatus');
    expect(jsonEncode(calls.single.arguments), isNot(contains('certificate')));
    expect(jsonEncode(calls.single.arguments), isNot(contains('profile')));
  });

  // The API's 429 on an OpenVPN profile request: native code keeps the one
  // deadline that Flutter and the native renewals both respect.
  test('the OpenVPN request deadline crosses the channel', () async {
    responses['getOpenVpnCertificateStatus'] = <String, Object?>{
      'status': 'expiring',
      'not_after': '2026-09-03T12:00:00Z',
      'renewal_pending': true,
      'retry_after_seconds': 1795,
    };
    final OpenVpnCertificateStatus held = await bridge
        .getOpenVpnCertificateStatus(accountId: 'user-a', deviceId: 'device-a');
    expect(held.retryAfterSeconds, 1795);
    for (final Object? value in <Object?>[null, 0, -3, '60', 1.5]) {
      responses['getOpenVpnCertificateStatus'] = <String, Object?>{
        'status': 'valid',
        'retry_after_seconds': value,
      };
      final OpenVpnCertificateStatus open = await bridge
          .getOpenVpnCertificateStatus(
            accountId: 'user-a',
            deviceId: 'device-a',
          );
      expect(open.retryAfterSeconds, isNull, reason: '$value');
    }
    responses['getOpenVpnCertificateStatus'] = <String, Object?>{
      'status': 'valid',
      'retry_after_seconds': 999999,
    };
    expect(
      (await bridge.getOpenVpnCertificateStatus(
        accountId: 'user-a',
        deviceId: 'device-a',
      )).retryAfterSeconds,
      86400,
    );

    calls.clear();
    await bridge.deferOpenVpnProfileRequests(
      accountId: 'user-a',
      deviceId: 'device-a',
      retryAfterSeconds: 1800,
    );
    expect(calls.single.method, 'deferOpenVpnProfileRequests');
    expect(calls.single.arguments, <String, Object?>{
      'account_id': 'user-a',
      'device_id': 'device-a',
      'retry_after_seconds': 1800,
    });

    calls.clear();
    responses['getOrCreateOpenVpnCsr'] = 'new-csr';
    await bridge.getOrCreateOpenVpnCsr(
      accountId: 'user-a',
      deviceId: 'device-a',
      renewal: true,
      replacePending: true,
    );
    await bridge.getOrCreateOpenVpnCsr(
      accountId: 'user-a',
      deviceId: 'device-a',
      renewal: true,
    );
    expect(calls.map((call) => call.arguments), <Object?>[
      <String, Object?>{
        'account_id': 'user-a',
        'device_id': 'device-a',
        'renewal': true,
        'replace_pending': true,
      },
      <String, Object?>{
        'account_id': 'user-a',
        'device_id': 'device-a',
        'renewal': true,
      },
    ]);
  });

  test('a native rate refusal carries its deadline only', () {
    final DateTime at = DateTime.utc(2026, 11, 16, 12, 30);
    VpnRuntimeState state(String code, {String status = 'error'}) =>
        VpnRuntimeState.fromWire(<Object?, Object?>{
          'status': status,
          'message_code': code,
          'retry_at': at.millisecondsSinceEpoch,
        });
    expect(state('openvpn_renewal_rate_limited').retryAt?.toUtc(), at);
    expect(state('openvpn_renewal_required').retryAt, isNull);
    expect(
      VpnRuntimeState.fromWire(<Object?, Object?>{
        'status': 'error',
        'message_code': 'openvpn_renewal_rate_limited',
        'retry_at': 'soon',
      }).retryAt,
      isNull,
    );
  });

  test(
    'cleanup reports stop and erase independently and fails closed',
    () async {
      responses['storageClearSession'] = <String, Object?>{
        'tunnel_stopped': false,
        'session_cleared': true,
        'stop_error': 'openvpn_stop_timeout',
        'in_progress': false,
        'session_expired': true,
      };
      final result = await store.clearSession(expired: true);
      expect((calls.last.arguments as Map)['session_expired'], isTrue);
      expect(result.sessionExpired, isTrue);
      expect(result.isComplete, isFalse);
      expect(result.tunnelStopped, isFalse);
      expect(result.sessionCleared, isTrue);
      expect(result.stopError, 'openvpn_stop_timeout');
      responses['storageClearSession'] = null;
      expect((await store.clearSession()).isComplete, isFalse);
      responses['storageClearSession'] = <String, Object?>{
        'tunnel_stopped': true,
        'session_cleared': true,
      };
      expect((await store.clearSession()).isComplete, isTrue);
    },
  );

  test('an end sends its cause, with the expired flag kept for older '
      'bridges (P1)', () async {
    responses['storageClearSession'] = <String, Object?>{
      'tunnel_stopped': true,
      'session_cleared': true,
    };
    // The reasons are pinned: native code refuses any other one.
    for (final (cause, reason, legacyFlag) in <(SessionEndCause, String, bool)>[
      (SessionEndCause.voluntary, 'voluntary', false),
      (SessionEndCause.expired, 'expired', true),
      (SessionEndCause.abandoned, 'abandoned', true),
      (SessionEndCause.deletedGuest, 'deletedGuest', false),
      (SessionEndCause.deletedAccount, 'deletedAccount', false),
    ]) {
      expect((await store.clearSessionFor(cause)).isComplete, isTrue);
      expect(calls.last.method, 'storageClearSession');
      expect(calls.last.arguments, <String, Object>{
        'session_expired': legacyFlag,
        'reason': reason,
      });
    }
    // The legacy entry point is unchanged: no reason, only the flag.
    await store.clearSession(expired: true);
    expect(calls.last.arguments, <String, Object>{'session_expired': true});
  });

  test(
    'an unreadable session requests common termination in the controller',
    () async {
      responses['storageReadSession'] = 'invalid-json';
      await expectLater(
        store.readSession(),
        throwsA(isA<NativeVpnException>()),
      );
      expect(calls.map((call) => call.method), ['storageReadSession']);
    },
  );

  test(
    'pending cleanup survives a native snapshot and filters unsafe errors',
    () {
      final state = VpnRuntimeState.fromWire(<String, Object?>{
        'phase': 'error',
        'session_termination': <String, Object?>{
          'tunnel_stopped': true,
          'session_cleared': false,
          'storage_error': 'secure_storage_write_failed',
          'stop_error': 'secret detail!',
        },
      });
      expect(state.sessionTermination?.tunnelStopped, isTrue);
      expect(state.sessionTermination?.sessionCleared, isFalse);
      expect(
        state.sessionTermination?.storageError,
        'secure_storage_write_failed',
      );
      expect(state.sessionTermination?.stopError, isNull);
    },
  );

  test('system protection uses dedicated Android calls', () async {
    responses['getSystemVpnProtection'] = <String, Object?>{
      'always_on': true,
      'lockdown': true,
      'resume_state': 'restoring',
    };

    final SystemVpnProtection protection = await bridge
        .getSystemVpnProtection();
    await bridge.openVpnSettings();
    await bridge.disconnectByUser();
    await bridge.prepareTunnelRequest(accountId: 'user-a');

    expect(protection.isActive, isTrue);
    expect(protection.resumeState, SystemProtectionResumeState.restoring);
    expect(calls.map((MethodCall call) => call.method), <String>[
      'getSystemVpnProtection',
      'openVpnSettings',
      'disconnectByUser',
      'prepareTunnelRequest',
    ]);
    expect(calls.last.arguments, <String, Object?>{'account_id': 'user-a'});
  });

  // C4-03: an unscoped registered admission is told from a bound session.
  test('a pending admission is read from the native binding', () async {
    responses['storageReadSessionBinding'] = 'pending';
    expect(await store.readStoredSessionIsPendingAdmission(), isTrue);
    responses['storageReadSessionBinding'] = 'account';
    expect(await store.readStoredSessionIsPendingAdmission(), isFalse);
    responses['storageReadSessionBinding'] = null;
    expect(await store.readStoredSessionIsPendingAdmission(), isFalse);
    expect(calls.map((MethodCall call) => call.method).toSet(), <String>{
      'storageReadSessionBinding',
    });
  });

  test('an older bridge falls back to the marker of pending writes', () async {
    final AuthSession session = AuthSession(
      accessToken: 'secret-token',
      expiresAt: DateTime.utc(2027, 1, 2, 3, 4, 5),
    );
    await store.writeSession(session);
    await store.writeSession(session, userId: 'user-a');
    final Map<String, Object?> pending =
        jsonDecode((calls[0].arguments as Map)['payload'] as String)
            as Map<String, Object?>;
    final Map<String, Object?> bound =
        jsonDecode((calls[1].arguments as Map)['payload'] as String)
            as Map<String, Object?>;
    expect(pending['admission'], 'registered');
    // Bound payloads keep the exact two-key format native code validates.
    expect(bound.keys.toSet(), <String>{'access_token', 'expires_at'});

    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async {
          calls.add(call);
          if (call.method == 'storageReadSessionBinding') {
            throw MissingPluginException();
          }
          return responses[call.method];
        });
    responses['storageReadSession'] = (calls[0].arguments as Map)['payload'];
    expect(await store.readStoredSessionIsPendingAdmission(), isTrue);
    expect((await store.readSession())?.accessToken, 'secret-token');
    responses['storageReadSession'] = (calls[1].arguments as Map)['payload'];
    expect(await store.readStoredSessionIsPendingAdmission(), isFalse);
    responses['storageReadSession'] = null;
    expect(await store.readStoredSessionIsPendingAdmission(), isFalse);
  });

  group('stealth mode', () {
    const String uuid = '3f9a0c4e-5b1d-4e2a-9c7b-0d1e2f3a4b5c';
    const String publicKey = 'Q2hhbmdlTWVDaGFuZ2VNZUNoYW5nZU1lQ2hhbmdlTWU';
    const String shortId = '0a1b2c3d';
    final String body = jsonEncode(<String, Object?>{
      'device_id': 'device-a',
      'wireguard': <String, Object?>{'persistent_keepalive': 25},
      'entries': <Object?>[
        <String, Object?>{
          'entry_id': 'ent_3f9a',
          'address': '203.0.113.24',
          'port': 443,
          'transports': <Object?>[
            <String, Object?>{
              'type': 'vless-reality-raw',
              'uuid': uuid,
              'server_name': 'www.exemple-voisin.test',
              'public_key': publicKey,
              'short_id': shortId,
              'fingerprint': 'chrome',
            },
          ],
        },
      ],
      'policy': <String, Object?>{
        'max_parallel_connections': 3,
        'order': 'as_listed',
      },
      'refresh_after': '2026-12-05T10:00:00Z',
      'valid_until': '2026-12-16T10:00:00Z',
    });
    final int refreshAfter = DateTime.utc(
      2026,
      12,
      5,
      10,
    ).millisecondsSinceEpoch;
    final int validUntil = DateTime.utc(
      2026,
      12,
      16,
      10,
    ).millisecondsSinceEpoch;
    const DeviceConfiguration configuration = DeviceConfiguration(
      deviceId: 'device-a',
      address: '10.10.0.2/32',
      dns: <String>['1.1.1.1'],
      serverPublicKey: 'server-public-key-only',
      endpoint: '198.51.100.10:51820',
      allowedIps: <String>['0.0.0.0/0'],
    );
    const Location location = Location(
      id: 'frankfurt-01',
      city: 'Frankfurt',
      countryCode: 'DE',
      displayName: 'Frankfurt 1',
      supportedProtocols: <VpnProtocol>{VpnProtocol.wireGuard},
    );

    Matcher nativeCode(String code) => isA<NativeVpnException>().having(
      (NativeVpnException error) => error.code,
      'code',
      code,
    );

    test('the bridge offers the optional gateways', () {
      expect(bridge, isA<StealthNativeGateway>());
      expect(bridge, isA<NetworkReachabilityProbe>());
    });

    test('the engine is read from its build constant, checked', () async {
      responses['stealthEngine'] = <String, Object?>{
        'available': true,
        'version': '26.11.9',
      };
      final StealthEngineStatus linked = await bridge.stealthEngine();
      expect(linked.available, isTrue);
      expect(linked.version, StealthEngineVersion.tryParse('26.11.9'));

      responses['stealthEngine'] = <String, Object?>{
        'available': false,
        'version': null,
      };
      expect((await bridge.stealthEngine()).available, isFalse);

      for (final Object? invalid in <Object?>[
        null,
        <String, Object?>{'available': true, 'version': null},
        <String, Object?>{'available': true, 'version': '26.11'},
        <String, Object?>{'available': false, 'version': '26.11.9'},
        <String, Object?>{'available': 'true', 'version': '26.11.9'},
      ]) {
        responses['stealthEngine'] = invalid;
        await expectLater(
          bridge.stealthEngine(),
          throwsA(nativeCode('native_operation_failed')),
          reason: '$invalid',
        );
      }
      expect(calls.first.arguments, isNull);
    });

    test('entries cross the channel once, as the raw body, through a '
        'dedicated operation', () async {
      final StealthEntries entries = StealthEntries.parse(
        body,
        jsonDecode(body) as Map<String, dynamic>,
      );
      responses['storageImportStealthEntries'] = <String, Object?>{
        'refresh_after': refreshAfter,
        'valid_until': validUntil,
        'fingerprint': '0123456789abcdef',
      };

      final StealthCacheStatus status = await bridge.importStealthEntries(
        accountId: 'user-a',
        locationId: 'frankfurt-01',
        destination: '198.51.100.10:51820',
        entries: entries,
      );

      expect(calls.single.method, 'storageImportStealthEntries');
      expect(calls.single.arguments, <String, Object?>{
        'account_id': 'user-a',
        'device_id': 'device-a',
        'location_id': 'frankfurt-01',
        'destination': '198.51.100.10:51820',
        'payload': body,
      });
      expect(status.refreshAfter, DateTime.utc(2026, 12, 5, 10));
      expect(status.validUntil, DateTime.utc(2026, 12, 16, 10));
      expect(status.fingerprint, '0123456789abcdef');
      expect(status.locationId, isNull);
      _expectNoFreeStorageKeys(calls);
    });

    test('an import answer is metadata only', () async {
      final StealthEntries entries = StealthEntries.parse(
        body,
        jsonDecode(body) as Map<String, dynamic>,
      );
      final Map<String, Object?> answer = <String, Object?>{
        'refresh_after': refreshAfter,
        'valid_until': validUntil,
        'fingerprint': '0123456789abcdef',
      };
      for (final Object? invalid in <Object?>[
        null,
        <String, Object?>{...answer, 'uuid': uuid},
        <String, Object?>{...answer, 'location_id': 'frankfurt-01'},
        <String, Object?>{...answer, 'fingerprint': 'ABCDEF0123456789'},
        <String, Object?>{...answer, 'fingerprint': '0123'},
        <String, Object?>{...answer, 'refresh_after': validUntil + 1},
        <String, Object?>{...answer, 'valid_until': '2026-12-16T10:00:00Z'},
      ]) {
        responses['storageImportStealthEntries'] = invalid;
        await expectLater(
          bridge.importStealthEntries(
            accountId: 'user-a',
            locationId: 'frankfurt-01',
            destination: '198.51.100.10:51820',
            entries: entries,
          ),
          throwsA(nativeCode('secure_storage_corrupt')),
          reason: '$invalid',
        );
      }
    });

    test('the cache status names no secret', () async {
      expect(
        await bridge.stealthStatus(accountId: 'user-a', deviceId: 'device-a'),
        isNull,
      );
      final Map<String, Object?> answer = <String, Object?>{
        'location_id': 'frankfurt-01',
        'destination': '198.51.100.10:51820',
        'refresh_after': refreshAfter,
        'valid_until': validUntil,
        'fingerprint': '0123456789abcdef',
      };
      responses['stealthStatus'] = answer;

      final StealthCacheStatus? status = await bridge.stealthStatus(
        accountId: 'user-a',
        deviceId: 'device-a',
      );

      expect(status?.locationId, 'frankfurt-01');
      // The node's public endpoint, never an entry's: exactly five members.
      expect(status?.destination, '198.51.100.10:51820');
      expect(status?.usableAt(DateTime.utc(2026, 12, 16, 9)), isTrue);
      expect(status?.usableAt(DateTime.utc(2026, 12, 16, 10)), isFalse);
      expect(status?.refreshDueAt(DateTime.utc(2026, 12, 5, 9)), isFalse);
      expect(status?.refreshDueAt(DateTime.utc(2026, 12, 5, 10)), isTrue);
      expect(calls.last.arguments, <String, Object?>{
        'account_id': 'user-a',
        'device_id': 'device-a',
      });
      for (final Object? invalid in <Object?>[
        <String, Object?>{...answer, 'short_id': shortId},
        <String, Object?>{...answer, 'entries': <Object?>[]},
        <String, Object?>{...answer}..remove('location_id'),
        <String, Object?>{...answer, 'location_id': '../x'},
        // The answer of an older bridge, without the destination.
        <String, Object?>{...answer}..remove('destination'),
        <String, Object?>{...answer, 'destination': '198.51.100.10:443'},
        <String, Object?>{...answer, 'destination': '198.051.100.10:51820'},
        <String, Object?>{...answer, 'destination': '[2001:db8::1]:51820'},
        <String, Object?>{...answer, 'destination': 51820},
        'frankfurt-01',
      ]) {
        responses['stealthStatus'] = invalid;
        await expectLater(
          bridge.stealthStatus(accountId: 'user-a', deviceId: 'device-a'),
          throwsA(nativeCode('secure_storage_corrupt')),
          reason: '$invalid',
        );
      }

      await bridge.clearStealthEntries(accountId: 'user-a');
      expect(calls.last.method, 'storageClearStealthEntries');
      expect(calls.last.arguments, <String, Object?>{'account_id': 'user-a'});
      _expectNoFreeStorageKeys(calls);
    });

    test('network reachability is one of five fixed answers', () async {
      for (final NetworkReachability value in NetworkReachability.values) {
        responses['networkReachability'] = value.wireValue;
        expect(await bridge.networkReachability(), value);
      }
      for (final Object? other in <Object?>[null, 'ONLINE', 'vpn', 1]) {
        responses['networkReachability'] = other;
        expect(
          await bridge.networkReachability(),
          NetworkReachability.unknown,
          reason: '$other',
        );
      }
      expect(calls.first.arguments, isNull);
    });

    test('a direct WireGuard request is unchanged; the others name their '
        'transport', () async {
      await bridge.connectWireGuard(
        accountId: 'user-a',
        configuration: configuration,
        location: location,
      );
      await bridge.connectWireGuardTransport(
        accountId: 'user-a',
        configuration: configuration,
        location: location,
        transport: WireGuardTransport.direct,
      );
      for (final WireGuardTransport transport in <WireGuardTransport>[
        WireGuardTransport.stealth,
        WireGuardTransport.auto,
      ]) {
        await bridge.connectWireGuardTransport(
          accountId: 'user-a',
          configuration: configuration,
          location: location,
          transport: transport,
        );
      }

      expect(calls.map((MethodCall call) => call.method).toSet(), <String>{
        'connectWireGuard',
      });
      final Map<Object?, Object?> direct =
          calls[0].arguments as Map<Object?, Object?>;
      expect(direct.containsKey('transport'), isFalse);
      expect(calls[1].arguments, direct);
      expect(calls[2].arguments, <Object?, Object?>{
        ...direct,
        'transport': 'stealth',
      });
      expect(calls[3].arguments, <Object?, Object?>{
        ...direct,
        'transport': 'auto',
      });
    });

    test(
      'a cached WireGuard profile is asked for by its identifiers only',
      () async {
        await bridge.connectCachedWireGuard(
          accountId: 'user-a',
          deviceId: 'device-a',
          locationId: 'frankfurt-01',
          transport: WireGuardTransport.auto,
        );

        expect(calls.single.method, 'connectCachedWireGuard');
        expect(calls.single.arguments, <String, Object?>{
          'account_id': 'user-a',
          'device_id': 'device-a',
          'location_id': 'frankfurt-01',
          'transport': 'auto',
        });
      },
    );

    test('the six new operations have their own timing stage', () async {
      responses['stealthEngine'] = <String, Object?>{
        'available': false,
        'version': null,
      };
      responses['storageImportStealthEntries'] = <String, Object?>{
        'refresh_after': refreshAfter,
        'valid_until': validUntil,
        'fingerprint': '0123456789abcdef',
      };
      final List<String> lines = <String>[];
      await ConnectionTiming.run('connection', () async {
        await bridge.stealthEngine();
        await bridge.importStealthEntries(
          accountId: 'user-a',
          locationId: 'frankfurt-01',
          destination: '198.51.100.10:51820',
          entries: StealthEntries.parse(
            body,
            jsonDecode(body) as Map<String, dynamic>,
          ),
        );
        await bridge.stealthStatus(accountId: 'user-a', deviceId: 'device-a');
        await bridge.clearStealthEntries(accountId: 'user-a');
        await bridge.networkReachability();
        await bridge.connectCachedWireGuard(
          accountId: 'user-a',
          deviceId: 'device-a',
          locationId: 'frankfurt-01',
          transport: WireGuardTransport.stealth,
        );
      }, sink: lines.add);

      final Set<Object?> stages = lines
          .map(
            (String line) =>
                (jsonDecode(line.substring('FuzeVpnTiming '.length))
                    as Map<String, dynamic>)['stage'],
          )
          .toSet();
      expect(
        stages,
        containsAll(<String>[
          'rpc.stealthEngine',
          'rpc.storageImportStealthEntries',
          'rpc.stealthStatus',
          'rpc.storageClearStealthEntries',
          'rpc.networkReachability',
          'rpc.connectCachedWireGuard',
        ]),
      );
      final String output = lines.join('\n');
      for (final String secret in <String>[uuid, publicKey, 'user-a']) {
        expect(output, isNot(contains(secret)));
      }
    });
  });

  // C3-01: "system language" is an explicit null code, never an empty map.
  test('notification locale always carries its language code', () async {
    await bridge.setNotificationLocale(null);
    await bridge.setNotificationLocale('de');
    expect(calls.map((MethodCall call) => call.method), <String>[
      'setNotificationLocale',
      'setNotificationLocale',
    ]);
    final Map<Object?, Object?> system =
        calls.first.arguments as Map<Object?, Object?>;
    expect(system.containsKey('language_code'), isTrue);
    expect(system['language_code'], isNull);
    expect(calls.last.arguments, <String, Object?>{'language_code': 'de'});
  });
}

void _expectNoFreeStorageKeys(List<MethodCall> calls) {
  const List<String> forbidden = <String>[
    'session.pending',
    'session.current',
    'session.active_user',
    'device.current',
    'device.location_migration.',
    'preference.',
    'stealth.current',
  ];
  for (final MethodCall call in calls) {
    final String encodedArguments = jsonEncode(call.arguments);
    final Object? arguments = call.arguments;
    expect(arguments is Map && arguments.containsKey('key'), isFalse);
    for (final String key in forbidden) {
      expect(encodedArguments, isNot(contains(key)));
    }
  }
}
