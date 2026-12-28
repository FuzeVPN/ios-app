import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/models.dart';
import 'package:fuzevpn_ios/native_vpn_bridge.dart';

import 'session/support/session_harness.dart';

class _Preferences extends SessionPreferences {
  bool failLocation = false;
  bool failProtocol = false;
  int protocolReads = 0;
  int locationReads = 0;
  Completer<void>? readGate;

  @override
  Future<String?> readSelectedProtocol() async {
    protocolReads++;
    if (failProtocol) {
      throw const NativeVpnException('secure_storage_read_failed');
    }
    final saved = protocol;
    await readGate?.future;
    return saved;
  }

  @override
  Future<String?> readSelectedLocation() async {
    locationReads++;
    if (failLocation) {
      throw const NativeVpnException('secure_storage_read_failed');
    }
    return location;
  }
}

void main() {
  for (final manual in [false, true]) {
    test('audit9 persistently unavailable choices, manual=$manual', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final tunnel = SessionTunnel();
      final store = SessionStore(tunnel, nativeModel: true)
        ..activeUser = guestA.userId
        ..accountSessions[guestA.userId] = session('token-a0')
        ..autoResume = true
        ..credential = guestCredential;
      final preferences = _Preferences()
        ..protocol = 'openvpn'
        ..location = frankfurt.id
        ..failLocation = true
        ..failProtocol = true;
      final api = SessionApi()..catalogue = const [paris, frankfurt];
      final controller = VpnAppController(
        api: api,
        sessionStore: store,
        preferences: preferences,
        tunnel: tunnel,
      );
      addTearDown(() async {
        controller.dispose();
        await tunnel.close();
      });
      await controller.initialize();
      if (manual) {
        preferences
          ..failProtocol = false
          ..readGate = Completer<void>();
      }
      final connecting = controller.connect();
      if (manual) {
        await pumpEventQueue();
        await controller.selectProtocol(VpnProtocol.wireGuard);
        await controller.selectLocation(paris);
        preferences.readGate!.complete();
      }
      await connecting;
      await pumpEventQueue();
      if (manual) {
        expect(controller.protocolPreference, ProtocolPreference.wireGuard);
        // A location change cancels the outstanding connection. Only a
        // fresh request may register the newly selected destination.
        expect(api.registered, isEmpty);
        expect(tunnel.connections, isEmpty);
        await controller.connect();
        await pumpEventQueue();
        expect(tunnel.connections, [paris.id]);
        expect(preferences.locationReads, 1);
      } else {
        expect(api.registered, isEmpty);
        expect(tunnel.connections, isEmpty);
        expect(
          controller.notice?.arguments['code'],
          'secure_storage_read_failed',
        );
      }
      expect(tunnel.openVpnConnections, 0);
    });
  }
  for (final (failed, location, protocol, choice) in [
    (false, false, false, 'openvpn'),
    (true, false, false, 'openvpn'),
    (false, false, true, 'openvpn'),
    (true, true, true, 'openvpn'),
    (false, false, false, 'wireguard'),
    (false, true, false, 'wireguard'),
  ]) {
    test(
      'audit9 $choice read failures session=$failed location=$location protocol=$protocol',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        final tunnel = SessionTunnel();
        final store = SessionStore(tunnel, nativeModel: true)
          ..activeUser = guestA.userId
          ..accountSessions[guestA.userId] = session('token-a0')
          ..autoResume = true
          ..credential = guestCredential
          ..readFailure = failed
              ? const NativeVpnException('secure_storage_read_failed')
              : null;
        final preferences = _Preferences()
          ..protocol = choice
          ..location = frankfurt.id
          ..failLocation = location
          ..failProtocol = protocol;
        final api = SessionApi()..catalogue = const [paris, frankfurt];
        api.onDevices = (token) async => DeviceList(
          limit: 2,
          devices: [
            if (api.registered.isNotEmpty)
              VpnDevice(
                deviceId: 'device-a',
                name: 'FuzeVPN',
                location: api.registered.last.$2 == frankfurt.id
                    ? frankfurt
                    : paris,
                createdAt: null,
                profiles: const [
                  VpnProfile(protocol: VpnProtocol.wireGuard, status: 'active'),
                ],
              ),
          ],
        );
        final controller = VpnAppController(
          api: api,
          sessionStore: store,
          preferences: preferences,
          tunnel: tunnel,
        );
        addTearDown(() async {
          controller.dispose();
          await tunnel.close();
        });

        await controller.initialize();
        preferences
          ..failProtocol = false
          ..failLocation = false;
        if (failed) {
          expect(controller.hasPendingAccountRestoration, isTrue);
          await controller.retryAccountRestoration();
        }
        await pumpEventQueue();
        expect(controller.isSignedIn, isTrue);
        await controller.connect();
        await pumpEventQueue();
        if (!failed && (location || protocol)) {
          // A10-011: the first tap revealed a different saved selection.
          // Require a fresh tap, then check the original registration and
          // tunnel assertions for that choice.
          expect(controller.selectedLocation?.id, frankfurt.id);
          expect(controller.protocolPreference.storageValue, choice);
          expect(api.registered, isEmpty);
          expect(tunnel.connections, isEmpty);
          expect(tunnel.openVpnConnections, 0);
          await controller.connect();
          await pumpEventQueue();
        }
        final observed = {
          'location': controller.selectedLocation?.id,
          'protocol': controller.protocolPreference.storageValue,
          'registration': api.registered.map((entry) => entry.$2).toList(),
          'wg': tunnel.connections,
          'openvpn': tunnel.openVpnConnections,
        };
        debugPrint(
          'audit9 saved=${preferences.location}/${preferences.protocol} '
          'reads=${preferences.locationReads}/${preferences.protocolReads} '
          'observed=$observed',
        );
        expect(observed, {
          'location': frankfurt.id,
          'protocol': choice,
          'registration': [frankfurt.id],
          'wg': <String>[if (choice == 'wireguard') frankfurt.id],
          'openvpn': choice == 'openvpn' ? 1 : 0,
        });
      },
    );
  }
}
