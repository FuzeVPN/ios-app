import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/core/amneziawg.dart';
import 'package:fuzevpn_ios/core/models.dart';

import 'amneziawg_fixtures.dart';

Map<String, dynamic> _location({
  bool announced = true,
  Object? versions = const ['3.1'],
  Object? families = const ['ipv4'],
  List<String> historicalFamilies = const ['ipv4', 'ipv6'],
}) => <String, dynamic>{
  'id': 'test-01',
  'display_name': 'Test',
  'city': 'Ville de test',
  'country_code': 'FR',
  'supported_protocols': ['wireguard', 'openvpn', if (announced) 'amneziawg'],
  'supported_ip_families': historicalFamilies,
  'protocol_capabilities': {
    'amneziawg': {
      'protocol_versions': versions,
      'supported_ip_families': families,
    },
  },
};

void _reject(Map<String, dynamic> json, String field) {
  expect(
    () => AmneziaProfile.fromJson(json),
    throwsA(
      isA<FormatException>().having(
        (e) => e.toString(),
        'message',
        isNot(anyOf(contains(headerKey), contains(serverKey))),
      ),
    ),
    reason: field,
  );
}

void main() {
  group('AmneziaWG 3.1', () {
    test('le choix enregistré identifie le moteur direct', () {
      const protocol = VpnProtocol.amneziaWg;
      const choice = ProtocolPreference.amneziaWg;
      expect(VpnProtocol.fromApi('amneziawg'), protocol);
      expect(protocol.apiValue, 'amneziawg');
      expect(ProtocolPreference.fromStorage('amneziawg'), choice);
      expect(choice.storageValue, 'amneziawg');
      expect(choice.engine, protocol);
      expect(ProtocolPreference.ofEngine(protocol), choice);
    });

    test('les capacités IPv6 sont propres à chaque protocole', () {
      final single = Location.fromJson(_location());
      expect(single.supports(VpnProtocol.amneziaWg), isTrue);
      expect(single.supportsAmneziaIpv6, isFalse);
      expect(single.supportsIpv6, isTrue);
      final dual = Location.fromJson(
        _location(
          versions: ['3.0', '3.1'],
          families: ['ipv6', 'ipv4'],
          historicalFamilies: ['ipv4'],
        ),
      );
      expect(dual.supports(VpnProtocol.amneziaWg), isTrue);
      expect(dual.supportsAmneziaIpv6, isTrue);
      expect(dual.supportsIpv6, isFalse);
    });

    test('une annonce incomplète laisse les autres protocoles intacts', () {
      for (final json in [
        _location(announced: false, families: ['ipv4', 'ipv6']),
        _location()..remove('protocol_capabilities'),
        _location(versions: null),
        _location(versions: '3.1'),
        _location(versions: [3.1]),
        _location(versions: ['3.0', '3.2'], families: ['ipv4', 'ipv6']),
        _location(families: null),
        _location(families: ['ipv6']),
      ]) {
        final location = Location.fromJson(json);
        expect(location.supportedProtocols, {
          VpnProtocol.wireGuard,
          VpnProtocol.openVpn,
        });
        expect(location.supports(VpnProtocol.amneziaWg), isFalse);
        expect(location.supportsAmneziaIpv6, isFalse);
      }
    });

    test(
      'les listes acceptent un appareil AmneziaWG seul sans date du profil',
      () {
        final metadata = <String, dynamic>{
          'device_id': 'dev-test-01',
          'name': 'Android',
          'kind': 'vpn',
          'location': _location(),
          'profiles': [
            {'protocol': 'future_protocol', 'status': 'active'},
            {'protocol': 'amneziawg', 'status': 'active'},
          ],
        };
        for (final profiles in [
          VpnDevice.fromJson(metadata).profiles,
          DeviceProfiles.fromJson(metadata).profiles,
        ]) {
          expect(profiles.single.protocol, VpnProtocol.amneziaWg);
          expect(profiles.single.status, 'active');
          expect(profiles.single.createdAt, isNull);
        }
      },
    );

    test('un profil en attente ne fournit aucun tunnel prêt', () {
      final profile = AmneziaProfile.fromJson(
        activatingProfile(),
        retryAfterSeconds: 2,
      );
      expect(profile.deviceId, 'dev-test-01');
      expect(profile.locationId, 'test-01');
      expect(profile.isReady, isFalse);
      expect(profile.retryAfterSeconds, 2);
      expect(profile.toWire, throwsStateError);
      _reject(
        activatingProfile()..['parameters'] = awgParameters(),
        'parameters',
      );
      _reject(readyProfile()..['extra'] = 1, 'extra');
      _reject(
        activatingProfile()..['state'] = 'ready',
        'ready sans paramètres',
      );
    });

    for (final dual in [false, true]) {
      test('transmission complète au moteur, double pile = $dual', () {
        final profile = AmneziaProfile.fromJson(readyProfile(dual: dual));
        expect(profile.isReady, isTrue);
        expect(profile.dualStack, dual);
        expect(profile.toWire(), readyProfile(dual: dual));
        expect(profile.toString(), isNot(contains(headerKey)));
        expect(profile.toString(), isNot(contains(serverKey)));
      });
    }

    test('la modification du JSON reçu ne change pas le profil validé', () {
      final params = awgParameters();
      final servers = <String>['10.240.0.1'];
      final profile = AmneziaProfile.fromJson({
        ...readyProfile(),
        'parameters': params,
        'dns': servers,
      });
      params['H1'] = '4';
      servers.clear();
      expect(profile.toWire(), readyProfile());
    });

    test('chaque champ du profil prêt est obligatoire', () {
      for (final field in readyProfile().keys) {
        _reject(readyProfile()..remove(field), field);
      }
      for (final field in awgParameters().keys) {
        _reject(
          readyProfile()..['parameters'] = (awgParameters()..remove(field)),
          field,
        );
      }
    });

    test('refus des identités, versions et destinations invalides', () {
      for (final entry in <String, Object>{
        'schema_version': 2,
        'protocol_version': '3.0',
        'protocol': 'wireguard',
        'device_id': '',
        'location_id': 'bad/location',
        'state': 'unknown',
        'mtu': 1420,
        'addresses': ['192.0.2.10/32'],
        'persistent_keepalive_seconds': -1,
        'server_public_key': base64Encode(List<int>.filled(31, 13)),
        'dns': ['127.0.0.1'],
      }.entries) {
        _reject(readyProfile()..[entry.key] = entry.value, entry.key);
      }
      for (final endpoint in [
        '192.0.2.10:51820',
        '192.0.2.256:51821',
        '192.0.2.010:51821',
        'vpn.example:51821',
        '[2001:db8::1]:51821',
      ]) {
        _reject(readyProfile()..['endpoint'] = endpoint, endpoint);
      }
    });

    test(
      'les adresses et routes doivent couvrir les deux familles demandées',
      () {
        for (final entry in <String, Object>{
          'ip_families': ['ipv4'],
          'addresses': ['10.240.0.2/32'],
          'allowed_ips': ['0.0.0.0/0'],
        }.entries) {
          _reject(
            readyProfile(dual: true)..[entry.key] = entry.value,
            entry.key,
          );
        }
        for (final entry in <String, Object>{
          'ip_families': ['ipv4', 'ipv4'],
          'addresses': ['10.240.0.2/24'],
          'allowed_ips': ['10.240.0.0/16'],
        }.entries) {
          _reject(readyProfile()..[entry.key] = entry.value, entry.key);
        }
      },
    );

    test('les paramètres du moteur doivent suivre le schéma commun', () {
      for (final entry in <String, Object>{
        'Jc': 1,
        'S1': 15,
        'S4': '16',
        'H1': 1,
        'H4': '1',
        'RandomTrailers': false,
        'DisableCookies': true,
        'HeaderProtectionKey': base64Encode(List<int>.filled(31, 29)),
      }.entries) {
        _reject(
          readyProfile()
            ..['parameters'] = {...awgParameters(), entry.key: entry.value},
          entry.key,
        );
      }
    });
  });
}
