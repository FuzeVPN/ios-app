import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/core/amneziawg.dart';
import 'package:fuzevpn_ios/core/connection_timing.dart';
import 'package:fuzevpn_ios/core/models.dart';
import 'package:fuzevpn_ios/native_vpn_bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel('fuzevpn.amneziawg.contract.test');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final calls = <MethodCall>[];
  final responses = <String, Object?>{};
  final native = NativeVpnBridge(channel: channel);
  final AmneziaNativeGateway bridge = native;
  final PreparedVpnGateway prepared = native;
  final OfflinePreparedGateway offline = native;
  const target = {
    'account_id': 'user-a',
    'device_id': 'device-a',
    'location_id': 'test-01',
    'location_name': 'Paris 01',
  };
  final clientKey = base64Encode(List<int>.filled(32, 250));
  final replacementKey = base64Encode(List<int>.filled(32, 8));
  final serverKey = base64Encode(List<int>.filled(32, 3));
  final headerKey = base64Encode(List<int>.filled(32, 5));
  const location = Location(
    id: 'test-01',
    city: 'Paris',
    countryCode: 'FR',
    displayName: 'Paris 01',
    supportedProtocols: {VpnProtocol.wireGuard, VpnProtocol.amneziaWg},
    supportsAmneziaIpv6: true,
  );
  final configuration = DeviceConfiguration(
    deviceId: 'device-a',
    address: '10.100.0.2/32',
    dns: const ['10.100.0.1'],
    serverPublicKey: serverKey,
    endpoint: '192.0.2.10:51820',
    allowedIps: const ['0.0.0.0/0'],
  );
  const pending = <String, dynamic>{
    'schema_version': 1,
    'protocol': 'amneziawg',
    'protocol_version': '3.1',
    'device_id': 'device-a',
    'location_id': 'test-01',
    'state': 'activating',
  };
  final ready = <String, dynamic>{
    ...pending,
    'state': 'ready',
    'endpoint': '192.0.2.10:51821',
    'server_public_key': serverKey,
    'ip_families': ['ipv4', 'ipv6'],
    'addresses': ['10.240.0.2/32', 'fd0d:295d:995b:1234::2/128'],
    'allowed_ips': ['0.0.0.0/0', '::/0'],
    'dns': ['10.240.0.1'],
    'mtu': 1280,
    'persistent_keepalive_seconds': 25,
    'parameters': {
      for (var i = 1; i <= 4; i++) 'S$i': 16,
      for (var i = 1; i <= 4; i++) 'H$i': '$i',
      'HeaderProtectionKey': headerKey,
      'RandomTrailers': true,
      'DisableCookies': false,
    },
  };

  setUp(() {
    calls.clear();
    responses.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return responses[call.method];
    });
  });
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test(
    'a separate native key and the full direct dual-stack profile',
    () async {
      responses['getOrCreateAmneziaPublicKey'] = clientKey;
      expect(
        await bridge.getOrCreateAmneziaPublicKey(accountId: 'user-a'),
        clientKey,
      );
      expect(calls.single.method, 'getOrCreateAmneziaPublicKey');
      expect(calls.single.arguments, {'account_id': 'user-a'});
      await bridge.connectAmneziaWg(
        accountId: 'user-a',
        profile: AmneziaProfile.fromJson(ready),
        location: location,
      );
      expect(calls, hasLength(2));
      expect(calls.last.method, 'connectAmneziaWg');
      expect(calls.last.arguments, {
        ...ready,
        'account_id': 'user-a',
        'location_name': 'Paris 01',
      });
    },
  );

  test('revoked WireGuard renewal identifies the old device and key', () async {
    responses['renewRevokedWireGuardKey'] = replacementKey;
    final result = await bridge.renewRevokedWireGuardKey(
      accountId: 'user-a',
      deviceId: 'device-a',
      publicKey: clientKey,
    );
    expect(result, replacementKey);
    expect(calls.single.method, 'renewRevokedWireGuardKey');
    expect(calls.single.arguments, {
      'account_id': 'user-a',
      'device_id': 'device-a',
      'public_key': clientKey,
    });
  });

  test('WireGuard renewal rejects malformed and unchanged keys', () async {
    Future<String> renew(String key) => bridge.renewRevokedWireGuardKey(
      accountId: 'user-a',
      deviceId: 'device-a',
      publicKey: key,
    );

    final failure = throwsA(
      isA<NativeVpnException>().having(
        (e) => e.code,
        'code',
        'key_generation_failed',
      ),
    );
    final zeroKey = base64Encode(List<int>.filled(32, 0));
    for (final invalid in ['', zeroKey, clientKey.substring(1)]) {
      await expectLater(renew(invalid), failure);
    }
    expect(calls, isEmpty);
    for (final invalid in [null, 1, '', zeroKey, clientKey]) {
      responses['renewRevokedWireGuardKey'] = invalid;
      await expectLater(renew(clientKey), failure);
    }
    expect(calls, hasLength(5));
  });

  test('malformed public keys never reach registration', () async {
    for (final value in <Object?>[
      null,
      1,
      '',
      clientKey.replaceAll('=', ''),
      base64UrlEncode(List<int>.filled(32, 250)),
      base64Encode(List<int>.filled(32, 0)),
      base64Encode(List<int>.filled(31, 4)),
      base64Encode(List<int>.filled(33, 4)),
      '!' * 44,
    ]) {
      responses['getOrCreateAmneziaPublicKey'] = value;
      await expectLater(
        bridge.getOrCreateAmneziaPublicKey(accountId: 'user-a'),
        throwsA(
          isA<NativeVpnException>().having(
            (e) => e.code,
            'code',
            'key_generation_failed',
          ),
        ),
      );
    }
  });

  test('only a ready profile for the selected capable node is sent', () async {
    const unsupported = Location(
      id: 'test-01',
      city: 'Paris',
      countryCode: 'FR',
      displayName: 'Paris 01',
      supportedProtocols: {VpnProtocol.wireGuard},
    );
    for (final (profile, node) in [
      (AmneziaProfile.fromJson(pending), location),
      (AmneziaProfile.fromJson({...ready, 'location_id': 'test-02'}), location),
      (AmneziaProfile.fromJson(ready), unsupported),
    ]) {
      await expectLater(
        bridge.connectAmneziaWg(
          accountId: 'user-a',
          profile: profile,
          location: node,
        ),
        throwsA(isA<NativeVpnException>()),
      );
    }
    expect(calls, isEmpty);
  });

  test(
    'revocation targets just this identity, even before enrolment',
    () async {
      for (final id in <String?>['device-a', null]) {
        await bridge.clearAmneziaIdentity(accountId: 'user-a', deviceId: id);
        expect(calls.last.method, 'clearAmneziaIdentity');
        expect(calls.last.arguments, {'account_id': 'user-a', 'device_id': id});
      }
      expect(calls, hasLength(2));
    },
  );

  Future<void> cacheBoth() async {
    await prepared.cacheWireGuardProfile(
      accountId: 'user-a',
      configuration: configuration,
      location: location,
      publicKey: clientKey,
    );
    await prepared.cacheAmneziaProfile(
      accountId: 'user-a',
      profile: AmneziaProfile.fromJson(ready),
      location: location,
      publicKey: replacementKey,
    );
  }

  Future<bool> cached(bool amnezia) => prepared.hasCachedProfile(
    accountId: 'user-a',
    deviceId: 'device-a',
    locationId: location.id,
    amnezia: amnezia,
  );

  Future<void> discard(bool amnezia) => prepared.discardPreparedProfile(
    accountId: 'user-a',
    deviceId: 'device-a',
    locationId: location.id,
    amnezia: amnezia,
  );

  Future<void> connect(ProtocolPreference preference) =>
      prepared.connectPreparedProfile(
        accountId: 'user-a',
        deviceId: 'device-a',
        locationId: location.id,
        preference: preference,
      );

  test(
    'two profiles bind separate keys to one device without a connection',
    () async {
      await cacheBoth();
      expect(calls.map((call) => call.method), [
        'cacheWireGuardProfile',
        'cacheAmneziaProfile',
      ]);
      expect(calls.first.arguments, {
        'account_id': 'user-a',
        'device_id': 'device-a',
        'location_id': 'test-01',
        'location_name': 'Paris 01',
        'public_key': clientKey,
        'server_public_key': serverKey,
        'address': '10.100.0.2/32',
        'addresses': ['10.100.0.2/32'],
        'ip_families': ['ipv4'],
        'allowed_ips': ['0.0.0.0/0'],
        'dns': ['10.100.0.1'],
        'endpoint': '192.0.2.10:51820',
      });
      expect(calls.last.arguments, {
        ...ready,
        'account_id': 'user-a',
        'location_name': 'Paris 01',
        'public_key': replacementKey,
      });
    },
  );

  test(
    'invalid keys and unready or foreign profiles never enter the cache',
    () async {
      final invalid = throwsA(isA<NativeVpnException>());
      await expectLater(
        prepared.cacheWireGuardProfile(
          accountId: 'user-a',
          configuration: configuration,
          location: location,
          publicKey: '',
        ),
        invalid,
      );
      for (final (payload, key) in [
        (ready, ''),
        (pending, replacementKey),
        ({...ready, 'location_id': 'test-02'}, replacementKey),
      ]) {
        await expectLater(
          prepared.cacheAmneziaProfile(
            accountId: 'user-a',
            profile: AmneziaProfile.fromJson(payload),
            location: location,
            publicKey: key,
          ),
          invalid,
        );
      }
      expect(calls, isEmpty);
    },
  );

  test('discard targets only the rejected profile of this device', () async {
    for (final amnezia in [false, true]) {
      await discard(amnezia);
      expect(calls.last.method, 'discardPreparedProfile');
      expect(calls.last.arguments, {
        'account_id': 'user-a',
        'device_id': 'device-a',
        'location_id': 'test-01',
        'amnezia': amnezia,
      });
    }
  });

  test('availability accepts a boolean only, never profile data', () async {
    for (final amnezia in [false, true]) {
      responses['hasCachedProfile'] = amnezia;
      expect(await cached(amnezia), amnezia);
      expect(calls.last.method, 'hasCachedProfile');
      expect(calls.last.arguments, {
        'account_id': 'user-a',
        'device_id': 'device-a',
        'location_id': 'test-01',
        'amnezia': amnezia,
      });
    }
    for (final invalid in [null, 1, 'true', ready]) {
      responses['hasCachedProfile'] = invalid;
      await expectLater(
        cached(true),
        throwsA(
          isA<NativeVpnException>().having(
            (e) => e.code,
            'code',
            'secure_storage_corrupt',
          ),
        ),
      );
    }
  });

  test(
    'connections use identifiers and an explicit choice, excluding OpenVPN',
    () async {
      for (final (preference, wire) in [
        (ProtocolPreference.automatic, 'automatic'),
        (ProtocolPreference.wireGuard, 'wireguard'),
        (ProtocolPreference.amneziaWg, 'amneziawg'),
        (ProtocolPreference.stealth, 'stealth'),
      ]) {
        await connect(preference);
        expect(calls.last.method, 'connectPreparedProfile');
        expect(calls.last.arguments, {
          'account_id': 'user-a',
          'device_id': 'device-a',
          'location_id': 'test-01',
          'preference': wire,
        });
      }
      await expectLater(
        connect(ProtocolPreference.openVpn),
        throwsA(isA<NativeVpnException>()),
      );
      expect(calls, hasLength(4));
    },
  );

  test('offline startup requests only the chosen mode and location', () async {
    expect(
      await offline.readPreparedTarget(preference: ProtocolPreference.openVpn),
      isNull,
    );
    expect(calls, isEmpty);
    expect(
      await offline.readPreparedTarget(
        preference: ProtocolPreference.automatic,
      ),
      isNull,
    );
    expect(calls.single.method, 'readPreparedTarget');
    expect(calls.single.arguments, {'preference': 'automatic'});
    responses['readPreparedTarget'] = target;
    for (final preference in [
      ProtocolPreference.automatic,
      ProtocolPreference.wireGuard,
      ProtocolPreference.amneziaWg,
      ProtocolPreference.stealth,
    ]) {
      final result = await offline.readPreparedTarget(
        preference: preference,
        locationId: 'test-01',
      );
      expect(calls.last.method, 'readPreparedTarget');
      expect(calls.last.arguments, {
        'preference': preference.storageValue,
        'location_id': 'test-01',
      });
      expect(result?.accountId, 'user-a');
      expect(result?.deviceId, 'device-a');
      expect(result?.locationId, 'test-01');
      expect(result?.locationName, 'Paris 01');
    }
  });

  test(
    'offline startup rejects foreign or malformed target metadata',
    () async {
      Future<PreparedTarget?> read(String id) => offline.readPreparedTarget(
        preference: ProtocolPreference.automatic,
        locationId: id,
      );

      await expectLater(read('../other'), throwsA(isA<NativeVpnException>()));
      expect(calls, isEmpty);
      for (final invalid in [
        true,
        {...target}..remove('device_id'),
        {...target, 'account_id': ''},
        {...target, 'device_id': '../other'},
        {...target, 'location_id': 'test-02'},
        {...target, 'location_name': 'Paris\n01'},
        {...target, 'location_name': 1},
        {...target, 'private_key': headerKey},
      ]) {
        responses['readPreparedTarget'] = invalid;
        await expectLater(
          read('test-01'),
          throwsA(
            isA<NativeVpnException>().having(
              (e) => e.code,
              'code',
              'secure_storage_corrupt',
            ),
          ),
        );
      }
    },
  );

  test('a failed cache write never surfaces native profile details', () async {
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'cacheAmneziaProfile') {
        throw PlatformException(
          code: 'secure_storage_write_failed',
          message: headerKey,
          details: ready,
        );
      }
      return null;
    });
    final lines = <String>[];
    await expectLater(
      ConnectionTiming.run('connection', cacheBoth, sink: lines.add),
      throwsA(
        isA<NativeVpnException>().having(
          (e) => e.toString(),
          'redacted error',
          'NativeVpnException(secure_storage_write_failed)',
        ),
      ),
    );
    expect(lines.join('\n'), isNot(contains(headerKey)));
  });

  test('timings contain fixed RPC names and no profile data', () async {
    responses['getOrCreateAmneziaPublicKey'] = clientKey;
    responses['renewRevokedWireGuardKey'] = replacementKey;
    responses['hasCachedProfile'] = true;
    responses['readPreparedTarget'] = target;
    final lines = <String>[];
    await ConnectionTiming.run('connection', () async {
      await cacheBoth();
      await cached(true);
      await offline.readPreparedTarget(
        preference: ProtocolPreference.automatic,
      );
      await connect(ProtocolPreference.automatic);
      await discard(true);
      await bridge.renewRevokedWireGuardKey(
        accountId: 'user-a',
        deviceId: 'device-a',
        publicKey: clientKey,
      );
      await bridge.getOrCreateAmneziaPublicKey(accountId: 'user-a');
      await bridge.connectAmneziaWg(
        accountId: 'user-a',
        profile: AmneziaProfile.fromJson(ready),
        location: location,
      );
      await bridge.clearAmneziaIdentity(
        accountId: 'user-a',
        deviceId: 'device-a',
      );
    }, sink: lines.add);
    final output = lines.join('\n');
    for (final method in [
      'renewRevokedWireGuardKey',
      'getOrCreateAmneziaPublicKey',
      'connectAmneziaWg',
      'cacheWireGuardProfile',
      'cacheAmneziaProfile',
      'hasCachedProfile',
      'readPreparedTarget',
      'discardPreparedProfile',
      'connectPreparedProfile',
      'clearAmneziaIdentity',
    ]) {
      expect(output, contains('rpc.$method'));
    }
    for (final sensitive in [
      'user-a',
      'device-a',
      'test-01',
      '192.0.2.10',
      '10.100.0.2',
      'Paris 01',
      'HeaderProtectionKey',
      clientKey,
      replacementKey,
      serverKey,
      headerKey,
    ]) {
      expect(output, isNot(contains(sensitive)));
    }
  });
}
