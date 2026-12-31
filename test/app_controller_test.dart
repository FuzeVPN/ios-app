import 'dart:async';
import 'dart:convert';
import 'dart:io' show File;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart' show debugDefaultTargetPlatformOverride;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/app_theme.dart';
import 'package:fuzevpn_ios/core/amneziawg.dart';
import 'package:fuzevpn_ios/core/api_client.dart'
    show ApiClient, ApiHttpTransport, ApiHttpRequest, ApiHttpResponse, IoApiHttpTransport;
import 'package:fuzevpn_ios/core/api_exception.dart';
import 'package:fuzevpn_ios/core/connection_timing.dart';
import 'package:fuzevpn_ios/core/device_profile.dart';
import 'package:fuzevpn_ios/core/diagnostics.dart';
import 'package:fuzevpn_ios/core/excluded_apps.dart';
import 'package:fuzevpn_ios/core/google_auth.dart';
import 'package:fuzevpn_ios/core/google_credentials.dart';
import 'package:fuzevpn_ios/core/guest_accounts.dart';
import 'package:fuzevpn_ios/core/hedged_http_open.dart';
import 'package:fuzevpn_ios/core/models.dart';
import 'package:fuzevpn_ios/core/repositories.dart';
import 'package:fuzevpn_ios/core/review_prompt.dart';
import 'package:fuzevpn_ios/core/stealth.dart';
import 'package:fuzevpn_ios/features/home/home_shell.dart';
import 'package:fuzevpn_ios/google_auth_controller.dart';
import 'package:fuzevpn_ios/l10n/app_copy.dart';
import 'package:fuzevpn_ios/l10n/app_localization_delegates.dart';
import 'package:fuzevpn_ios/l10n/generated/app_localizations.dart';
import 'package:fuzevpn_ios/native_vpn_bridge.dart';

import 'support/http_transport_doubles.dart'
    show DelayedHttpOpening, HeldHttpRefusal;

part 'support/audit10_api_cases.dart';
part 'support/audit10_capacite_cases.dart';
part 'support/audit10_certificat_cases.dart';
part 'support/audit10_connexion_cases.dart';
part 'support/audit10_google_cases.dart';
part 'support/audit10_lieux_cases.dart';
part 'support/audit10_modes_cases.dart';
part 'support/audit10_picker_cases.dart';
part 'support/audit10_pont_cases.dart';
part 'support/audit10_preferences_cases.dart';
part 'support/audit10_session_cases.dart';
part 'support/audit9_certificat_cases.dart';
part 'support/audit9_connexion_cases.dart';
part 'support/permission_and_enrollment_cases.dart';
part 'support/audit9_lieux_cases.dart';
part 'support/location_recovery_cases.dart';
part 'support/amneziawg_controller_cases.dart';
part 'support/amneziawg_interface_cases.dart';
part 'support/api_refresh_cases.dart';
part 'support/enrolment_refusal_cases.dart';
part 'support/audit5_openvpn_settings_stop_cases.dart';
part 'support/audit6_tunnel_cases.dart';
part 'support/audit6_lieux_cases.dart';
part 'support/audit6_openvpn_lieux_cases.dart';
part 'support/audit7_openvpn_release_cases.dart';
part 'support/audit_regression_cases.dart';
part 'support/device_doubt_cases.dart';
part 'support/diagnostics_controller_cases.dart';
part 'support/favorite_controller_cases.dart';
part 'support/google_controller_cases.dart';
part 'support/google_claim_race_cases.dart';
part 'support/location_change_controller_cases.dart';
part 'support/location_capacity_controller_cases.dart';
part 'support/offline_restore_cases.dart';
part 'support/openvpn_certificate_cases.dart';
part 'support/openvpn_profile_limit_cases.dart';
part 'support/openvpn_renewal_order_cases.dart';
part 'support/prepared_profiles_controller_cases.dart';
part 'support/profile_preparation_order_cases.dart';
part 'support/split_tunnel_controller_cases.dart';
part 'support/stealth_controller_cases.dart';
part 'support/stealth_interface_cases.dart';
part 'support/wireguard_roaming_cases.dart';

const Location _frankfurt = Location(
  id: 'frankfurt-01',
  city: 'Frankfurt',
  countryCode: 'DE',
  displayName: 'Frankfurt 1',
  supportedProtocols: <VpnProtocol>{VpnProtocol.wireGuard, VpnProtocol.openVpn},
);

const Location _frankfurt02 = Location(
  id: 'frankfurt-02',
  city: 'Frankfurt',
  countryCode: 'DE',
  displayName: 'Frankfurt 2',
  supportedProtocols: <VpnProtocol>{VpnProtocol.wireGuard, VpnProtocol.openVpn},
);

UserProfile _profile(String userId) => UserProfile(
  userId: userId,
  email: '$userId@example.test',
  firstName: 'Client',
  lastName: 'Test',
  phone: '+33600000000',
  addressLine1: '1 rue Exemple',
  addressLine2: '',
  postalCode: '75001',
  city: 'Paris',
  countryCode: 'FR',
  emailVerified: true,
);

AuthSession _session(String token) =>
    AuthSession(accessToken: token, expiresAt: DateTime.utc(2099, 1, 1));

DeviceList _devices(
  String deviceId, {
  Location location = _frankfurt,
  bool openVpn = false,
}) => DeviceList(
  limit: 2,
  devices: <VpnDevice>[
    VpnDevice(
      deviceId: deviceId,
      name: 'FuzeVPN Android',
      location: location,
      createdAt: DateTime.utc(2026, 8, 10),
      profiles: <VpnProfile>[
        const VpnProfile(protocol: VpnProtocol.wireGuard, status: 'active'),
        if (openVpn)
          const VpnProfile(protocol: VpnProtocol.openVpn, status: 'active'),
      ],
    ),
  ],
);

const DeviceConfiguration _wireGuardConfiguration = DeviceConfiguration(
  deviceId: 'device-android',
  address: '10.10.0.2/32',
  dns: <String>['1.1.1.1', '1.0.0.1'],
  serverPublicKey: 'server-public-key-only',
  endpoint: '198.51.100.10:51820',
  allowedIps: <String>['0.0.0.0/0'],
);

DeviceConfiguration _wireGuardConfigurationFor(String deviceId) =>
    DeviceConfiguration(
      deviceId: deviceId,
      address: '10.10.0.2/32',
      dns: const <String>['1.1.1.1', '1.0.0.1'],
      serverPublicKey: 'server-public-key-only',
      endpoint: '198.51.100.10:51820',
      allowedIps: const <String>['0.0.0.0/0'],
    );

OpenVpnActivation _openVpnActivation([String deviceId = 'device-android']) =>
    OpenVpnActivation(
      deviceId: deviceId,
      protocol: 'openvpn',
      certificatePem: 'certificate-response-only',
      caCertificatePem: 'ca-response-only',
      tlsCryptV2ClientKey: 'tls-crypt-response-only',
      endpoint: '198.51.100.10',
      dns: const <String>['1.1.1.1'],
      address: '10.20.0.2/32',
      serverName: 'frankfurt-01.openvpn.fuzevpn.internal',
      remoteCertTlsServer: true,
      ciphers: const <String>['AES-256-GCM', 'CHACHA20-POLY1305'],
      notAfter: DateTime.utc(2027, 1, 1),
    );

DeviceLocationMigration _locationMigration({
  required LocationMigrationStatus status,
  String deviceId = 'device-current',
  String targetLocationId = 'frankfurt-02',
  int? retryAfterSeconds,
}) => DeviceLocationMigration(
  migrationId: 'migration-test',
  deviceId: deviceId,
  sourceLocationId: _frankfurt.id,
  targetLocationId: targetLocationId,
  status: status,
  retryAfterSeconds: retryAfterSeconds,
);

void main() {
  audit10Api();
  audit10Capacite();
  audit10CertificatCases();
  audit10Connexion();
  audit10Google();
  audit10Lieux();
  audit10Modes();
  audit10Picker();
  audit10Pont();
  audit10Preferences();
  audit10Session();
  audit9CertificatCases();
  audit9ConnexionTests();
  permissionAndEnrollmentTests();
  audit9LieuxTests();
  locationRecoveryTests();
  amneziaControllerTests();
  amneziaInterfaceTests();
  locationCapacityControllerTests();
  locationChangeControllerTests();
  favoriteControllerTests();
  diagnosticsControllerTests();
  wireGuardRoamingTests();
  auditRegressionTests();
  apiRefreshTests();
  enrolmentRefusalTests();
  googleControllerTests();
  googleClaimRaceTests();
  offlineRestoreTests();
  openVpnCertificateTests();
  openVpnProfileLimitTests();
  openVpnSettingsStopTests();
  audit6TunnelTests();
  audit6OpenVpnLieuxTests();
  audit7OpenVpnReleaseTests();
  openVpnRenewalOrderTests();
  audit6LieuxTests();
  preparedProfilesControllerTests();
  profilePreparationOrderTests();
  deviceDoubtTests();
  splitTunnelControllerTests();
  stealthControllerTests();
  stealthInterfaceTests();
  group('VPN disclosure cancellation', () {
    test(
      'WireGuard cancellation is silent and leaves identity ready for retry',
      () async {
        final h = await _restoredHarness(events: []);
        addTearDown(h.close);
        h.api.deviceConfiguration = _wireGuardConfigurationFor(
          'device-current',
        );
        final session = h.store.storedSession;
        final devices = Map<String, String>.from(h.store.deviceIds);
        final publicKey = h.tunnel.wireGuardPublicKey;
        final csr = h.tunnel.openVpnCsr;
        final certificate = h.tunnel.openVpnCertificateStatus;
        var disclosureRequests = 0;
        h.tunnel.hooks['requestVpnPermission'] = () async {
          disclosureRequests += 1;
          throw const VpnDisclosureCancelled();
        };

        await h.controller.connect();

        expect(disclosureRequests, 1);
        expect(h.controller.notice, isNull);
        expect(h.controller.isConnecting, isFalse);
        expect(h.controller.isSignedIn, isTrue);
        expect(h.controller.profile?.userId, 'user-a');
        expect(h.controller.currentDeviceId, 'device-current');
        expect(h.store.storedSession, same(session));
        expect(h.store.deviceIds, devices);
        expect(h.store.clearSessionCalls, 0);
        expect(h.tunnel.wireGuardPublicKey, publicKey);
        expect(h.tunnel.openVpnCsr, csr);
        expect(h.tunnel.openVpnCertificateStatus, same(certificate));
        expect(h.tunnel.wireGuardKeyAccounts, isEmpty);
        expect(h.tunnel.openVpnCsrCalls, isEmpty);
        expect(h.tunnel.clearedAccountIds, isEmpty);
        expect(h.tunnel.clearedOpenVpnIdentities, isEmpty);
        expect(h.api.registerDeviceCalls, isEmpty);
        expect(h.api.createOpenVpnCalls, isEmpty);
        expect(h.api.renewOpenVpnCalls, 0);
        expect(h.tunnel.wireGuardConnections, isEmpty);
        expect(h.tunnel.openVpnConnections, isEmpty);

        h.tunnel.hooks.remove('requestVpnPermission');
        await h.controller.connect();

        expect(h.tunnel.wireGuardConnections, hasLength(1));
        expect(h.tunnel.openVpnConnections, isEmpty);
        expect(h.tunnel.wireGuardConnections.single.accountId, 'user-a');
        expect(h.store.deviceIds, devices);
        expect(h.controller.isConnecting, isFalse);
      },
    );

    test(
      'OpenVPN renewal cancellation is silent and preserves its certificate',
      () async {
        final h = await _restoredHarness(
          events: [],
          prepare: (api, store, tunnel) {
            api.openVpnActivation = _openVpnActivation('device-current');
            tunnel.openVpnCertificateStatus = OpenVpnCertificateStatus(
              phase: OpenVpnCertificatePhase.expired,
              notAfter: DateTime.utc(2026, 8, 1),
              renewalPending: false,
            );
          },
        );
        addTearDown(h.close);
        final session = h.store.storedSession;
        final devices = Map<String, String>.from(h.store.deviceIds);
        final publicKey = h.tunnel.wireGuardPublicKey;
        final csr = h.tunnel.openVpnCsr;
        final certificate = h.tunnel.openVpnCertificateStatus;
        var disclosureRequests = 0;
        h.tunnel.hooks['requestVpnPermission'] = () async {
          disclosureRequests += 1;
          throw const VpnDisclosureCancelled();
        };

        await h.controller.renewOpenVpnProfile();

        expect(disclosureRequests, 1);
        expect(h.controller.notice, isNull);
        expect(h.controller.isConnecting, isFalse);
        expect(h.controller.isSignedIn, isTrue);
        expect(h.controller.profile?.userId, 'user-a');
        expect(h.controller.currentDeviceId, 'device-current');
        expect(h.store.storedSession, same(session));
        expect(h.store.deviceIds, devices);
        expect(h.store.clearSessionCalls, 0);
        expect(h.tunnel.wireGuardPublicKey, publicKey);
        expect(h.tunnel.openVpnCsr, csr);
        expect(h.tunnel.openVpnCertificateStatus, same(certificate));
        expect(h.tunnel.openVpnCsrCalls, isEmpty);
        expect(h.tunnel.clearedAccountIds, isEmpty);
        expect(h.tunnel.clearedOpenVpnIdentities, isEmpty);
        expect(h.api.registerDeviceCalls, isEmpty);
        expect(h.api.createOpenVpnCalls, isEmpty);
        expect(h.api.renewOpenVpnCalls, 0);
        expect(h.tunnel.wireGuardConnections, isEmpty);
        expect(h.tunnel.openVpnConnections, isEmpty);

        h.tunnel.hooks.remove('requestVpnPermission');
        await h.controller.renewOpenVpnProfile();

        expect(h.api.renewOpenVpnCalls, 1);
        expect(h.api.createOpenVpnCalls, isEmpty);
        expect(h.tunnel.openVpnCsrCalls, hasLength(1));
        expect(h.tunnel.openVpnCsrCalls.single.renewal, isTrue);
        expect(h.tunnel.openVpnConnections, hasLength(1));
        expect(h.tunnel.openVpnConnections.single.renewal, isTrue);
        expect(h.tunnel.wireGuardConnections, isEmpty);
        expect(h.store.deviceIds, devices);
        expect(h.controller.isConnecting, isFalse);
      },
    );
  });
  // Audit 4, points 03 and 04: a relaunch that finds the extension still in
  // its connect publishes « connecting / tunnel_status_unknown » with the
  // marker's location, while this controller is idle with no attempt of its
  // own. That wait offers its stop, and the stop reaches native code once.
  group('iOS connection found by a relaunch', () {
    VpnRuntimeState pendingAttempt() => VpnRuntimeState.fromWire(const {
      'status': 'connecting',
      'message_code': 'tunnel_status_unknown',
      'protocol': 'openvpn',
      'location_id': 'frankfurt-01',
      'location_name': 'Frankfurt 1',
    });

    for (final (name, stop)
        in <(String, Future<void> Function(VpnAppController))>[
          ('requestUserDisconnect', (c) => c.requestUserDisconnect()),
          ('cancelConnectionAttempt', (c) => c.cancelConnectionAttempt()),
        ]) {
      test('$name stops the attempt native code waits for', () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        final h = await _signedInHarness();
        addTearDown(h.close);
        expect(h.controller.tunnelState.phase, VpnRuntimePhase.idle);
        expect(h.controller.isConnecting, isFalse);

        h.tunnel.emitState(pendingAttempt());
        await pumpEventQueue();
        expect(h.controller.tunnelState.phase, VpnRuntimePhase.connecting);
        expect(h.controller.isTunnelActive, isTrue);
        expect(h.controller.canCancelConnectionAttempt, isTrue);

        await stop(h.controller);

        expect(h.tunnel.disconnectCalls, 1);
        expect(h.tunnel.disconnectByUserCalls, 0);
        expect(h.controller.tunnelState.phase, VpnRuntimePhase.idle);
        expect(h.tunnel.openVpnConnections, isEmpty);
        expect(h.tunnel.wireGuardConnections, isEmpty);
      });
    }

    test('an idle controller without native state stops nothing', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final h = await _signedInHarness();
      addTearDown(h.close);

      await h.controller.requestUserDisconnect();

      expect(h.tunnel.disconnectCalls, 0);
      expect(h.tunnel.disconnectByUserCalls, 0);
      expect(h.controller.tunnelState.phase, VpnRuntimePhase.idle);
    });
  });
  group('system VPN protection handoff', () {
    test(
      'prepares an explicit connection before control-plane activity',
      () async {
        final h = await _signedInHarness();
        addTearDown(h.close);

        await h.controller.connect();

        expect(h.tunnel.preparedTunnelRequests, <String>['user-a']);
        expect(h.api.ipRequests, isNotEmpty);
      },
    );

    test(
      'user disconnect opens Android settings while always-on is unknown',
      () async {
        final h = await _signedInHarness();
        addTearDown(h.close);
        h.tunnel.state = const VpnRuntimeState(
          phase: VpnRuntimePhase.connected,
          protocol: VpnProtocol.wireGuard,
        );
        h.controller.tunnelState = h.tunnel.state;

        await h.controller.requestUserDisconnect();

        expect(h.tunnel.openVpnSettingsCalls, 1);
        expect(h.tunnel.disconnectCalls, 0);
      },
    );

    test('user disconnect stops normally only when always-on is off', () async {
      final h = await _signedInHarness();
      addTearDown(h.close);
      h.tunnel.systemProtection = const SystemVpnProtection(
        alwaysOn: false,
        lockdown: false,
      );
      h.controller.tunnelState = const VpnRuntimeState(
        phase: VpnRuntimePhase.connected,
        protocol: VpnProtocol.wireGuard,
        systemProtection: SystemVpnProtection(alwaysOn: false, lockdown: false),
      );

      await h.controller.requestUserDisconnect();

      expect(h.tunnel.openVpnSettingsCalls, 0);
      expect(h.tunnel.disconnectByUserCalls, 1);
      expect(h.tunnel.disconnectCalls, 1);
    });

    // VM campaign of 11/12/2026 (Android 9, its VPN settings disabled, as on
    // Android TV builds that have none): « Se déconnecter » of a connected
    // tunnel, the permanent VPN unknown, opened nothing and left the tunnel
    // up, a second tap the same. The stop is made in the app, as without a
    // permanent VPN, after one attempt only.
    test(
      'user disconnect stops in the app when Android settings cannot open',
      () async {
        final h = await _signedInHarness();
        addTearDown(h.close);
        h.tunnel.vpnSettingsUnavailable = true;
        h.tunnel.state = const VpnRuntimeState(
          phase: VpnRuntimePhase.connected,
          protocol: VpnProtocol.wireGuard,
        );
        h.controller.tunnelState = h.tunnel.state;
        expect(h.controller.vpnSettingsUnavailable, isFalse);

        await h.controller.requestUserDisconnect();

        expect(h.tunnel.openVpnSettingsCalls, 1);
        expect(h.tunnel.disconnectByUserCalls, 1);
        expect(h.tunnel.disconnectCalls, 1);
        expect(h.controller.tunnelState.phase, VpnRuntimePhase.idle);
        expect(h.controller.tunnelState.messageCode, isNull);
        expect(h.controller.notice, isNull);
        expect(h.controller.vpnSettingsUnavailable, isTrue);
      },
    );

    // Two taps before the first stop began: each tries the settings, the
    // first one that finds them closed stops the tunnel, the other adds
    // nothing to it.
    test(
      'two taps whose Android settings cannot open stop the tunnel once',
      () async {
        final h = await _signedInHarness();
        addTearDown(h.close);
        h.tunnel.vpnSettingsUnavailable = true;
        h.tunnel.state = const VpnRuntimeState(
          phase: VpnRuntimePhase.connected,
          protocol: VpnProtocol.wireGuard,
        );
        h.controller.tunnelState = h.tunnel.state;

        await Future.wait(<Future<void>>[
          h.controller.requestUserDisconnect(),
          h.controller.requestUserDisconnect(),
        ]);

        expect(h.tunnel.openVpnSettingsCalls, 2);
        expect(h.tunnel.disconnectByUserCalls, 1);
        expect(h.tunnel.disconnectCalls, 1);
        expect(h.controller.tunnelState.phase, VpnRuntimePhase.idle);
        expect(h.controller.notice, isNull);
      },
    );

    // A scope that ended while the settings failed to open (the account
    // signed out, another one signed in and connected) stops nothing
    // afterwards: disconnect() alone would stop the new session's tunnel.
    test('an attempt whose scope ended while Android settings failed to open '
        'stops nothing', () async {
      final h = await _signedInHarness();
      addTearDown(h.close);
      h.tunnel.vpnSettingsUnavailable = true;
      h.tunnel.state = const VpnRuntimeState(
        phase: VpnRuntimePhase.connected,
        protocol: VpnProtocol.wireGuard,
      );
      h.controller.tunnelState = h.tunnel.state;
      final Completer<void> entered = Completer<void>();
      final Completer<void> release = Completer<void>();
      h.tunnel.hooks['openVpnSettings'] = () {
        entered.complete();
        return release.future;
      };
      final Future<void> stop = h.controller.requestUserDisconnect();
      await entered.future;
      await h.controller.signOut();
      h.api.loginResult = _session('session-b');
      h.api.profilesByToken['session-b'] = _profile('user-b');
      expect(
        await h.controller.signIn(email: 'b@example.test', password: 'fixture'),
        isTrue,
      );
      h.tunnel.emitConnected(VpnProtocol.wireGuard);
      await pumpEventQueue();
      expect(h.controller.token, 'session-b');
      expect(h.controller.tunnelState.phase, VpnRuntimePhase.connected);
      release.complete();

      await stop;

      expect(h.tunnel.openVpnSettingsCalls, 1);
      expect(h.tunnel.disconnectByUserCalls, 0);
      // The sign-out's own stop only.
      expect(h.tunnel.disconnectCalls, 1);
      expect(h.controller.tunnelState.phase, VpnRuntimePhase.connected);
    });

    // Review of D1 and D2, second pass (27/11): native code publishes the
    // permanent VPN as unknown while a system restore waits (Android answers
    // nothing true before a VPN is established). Cancel then sent the user to
    // Android's settings, where nothing stops that wait (a permanent VPN only
    // switched off there is not seen on Android 12+): the restore went on. The
    // stop ends that wait in the app; with a tunnel, unknown still opens them.
    for (final bool? alwaysOn in <bool?>[null, true]) {
      test('a stop during a system restore wait ends it in the app '
          '(always-on: $alwaysOn)', () async {
        final h = await _signedInHarness();
        addTearDown(h.close);
        final SystemVpnProtection protection = SystemVpnProtection(
          alwaysOn: alwaysOn,
          lockdown: true,
          resumeState: SystemProtectionResumeState.waitingNetwork,
        );
        h.tunnel.systemProtection = protection;
        h.tunnel.state = VpnRuntimeState(
          phase: VpnRuntimePhase.connecting,
          protocol: VpnProtocol.wireGuard,
          messageCode: 'system_vpn_restoring',
          systemProtection: protection,
        );
        h.controller.tunnelState = h.tunnel.state;

        await h.controller.requestUserDisconnect();

        expect(h.tunnel.openVpnSettingsCalls, 0);
        expect(h.tunnel.disconnectByUserCalls, 1);
        expect(h.tunnel.disconnectCalls, 1);
        expect(h.controller.tunnelState.phase, VpnRuntimePhase.idle);
      });
    }

    // Seventh review of D1 and D2 (27/11): native code holds a tunnel's VPN
    // established from its CONNECTED until its stop begins or its interface
    // is gone, and publishes the permanent VPN its settings tell, unknown on
    // Android 12+, otherwise. An OpenVPN recovery without the interface it
    // keeps then read as unknown: « Annuler » opened Android's settings with
    // no permanent VPN. A tunnel recovery goes to native code, which decides
    // from Android's own answer for the service.
    for (final (VpnProtocol protocol, String code) in <(VpnProtocol, String)>[
      (VpnProtocol.openVpn, 'openvpn_reconnecting'),
      (VpnProtocol.wireGuard, 'wireguard_waiting_network'),
      // A stealth recovery without usable entries: the tunnel native code
      // keeps is stopped like any recovery.
      (VpnProtocol.wireGuard, 'stealth_recovery_stalled'),
    ]) {
      for (final bool? alwaysOn in <bool?>[null, true, false]) {
        test('a stop during a tunnel recovery lets native code decide '
            '($code, always-on: $alwaysOn)', () async {
          final h = await _signedInHarness();
          addTearDown(h.close);
          final SystemVpnProtection protection = SystemVpnProtection(
            alwaysOn: alwaysOn,
            lockdown: false,
          );
          h.tunnel.systemProtection = protection;
          h.tunnel.state = VpnRuntimeState(
            phase: VpnRuntimePhase.connecting,
            protocol: protocol,
            messageCode: code,
            systemProtection: protection,
          );
          h.controller.tunnelState = h.tunnel.state;
          expect(h.controller.tunnelState.isReconnecting, isTrue);

          await h.controller.requestUserDisconnect();

          expect(h.tunnel.openVpnSettingsCalls, 0);
          expect(h.tunnel.disconnectByUserCalls, 1);
          expect(h.tunnel.disconnectCalls, 1);
          expect(h.controller.tunnelState.phase, VpnRuntimePhase.idle);
        });
      }
    }

    test('native code still sends the stop of a tunnel recovery to Android '
        'settings', () async {
      final h = await _signedInHarness();
      addTearDown(h.close);
      h.tunnel.state = const VpnRuntimeState(
        phase: VpnRuntimePhase.connecting,
        protocol: VpnProtocol.openVpn,
        messageCode: 'openvpn_reconnecting',
      );
      h.controller.tunnelState = h.tunnel.state;
      h.tunnel.userDisconnectOpensSettings = true;

      await h.controller.requestUserDisconnect();

      expect(h.tunnel.disconnectByUserCalls, 1);
      expect(h.tunnel.openVpnSettingsCalls, 1);
      expect(h.tunnel.disconnectCalls, 0);
      expect(h.controller.tunnelState.phase, VpnRuntimePhase.connecting);
      expect(h.controller.tunnelState.messageCode, 'openvpn_reconnecting');
    });

    // Fourth review of D1 and D2 (27/11): a restore that failed for good
    // keeps its service for Android's permanent VPN. Native code now publishes
    // the permanent VPN of that error as Android 8 to 11's settings say it, or
    // unknown, never Android's false for a service with no VPN: an unknown
    // value sent the stop to Android's settings, where nothing stops that
    // restore's service. An error that left no tunnel goes to native code,
    // which ends a restore's state in the app.
    for (final bool? alwaysOn in <bool?>[null, true, false]) {
      test('a stop of an error that left no tunnel lets native code decide '
          '(always-on: $alwaysOn)', () async {
        final h = await _signedInHarness();
        addTearDown(h.close);
        final SystemVpnProtection protection = SystemVpnProtection(
          alwaysOn: alwaysOn,
          lockdown: true,
          resumeState: SystemProtectionResumeState.blocked,
          resumeError: 'wireguard_identity_invalid',
        );
        h.tunnel.systemProtection = protection;
        h.tunnel.state = VpnRuntimeState(
          phase: VpnRuntimePhase.error,
          protocol: VpnProtocol.wireGuard,
          messageCode: 'wireguard_identity_invalid',
          systemProtection: protection,
          noTunnelLeft: true,
        );
        h.controller.tunnelState = h.tunnel.state;

        await h.controller.requestUserDisconnect();

        expect(h.tunnel.openVpnSettingsCalls, 0);
        expect(h.tunnel.disconnectByUserCalls, 1);
        expect(h.tunnel.disconnectCalls, 1);
        expect(h.controller.tunnelState.phase, VpnRuntimePhase.idle);
      });
    }

    test('native code still sends the stop of an error that left no tunnel '
        'and holds no restore to Android settings', () async {
      final h = await _signedInHarness();
      addTearDown(h.close);
      h.tunnel.state = const VpnRuntimeState(
        phase: VpnRuntimePhase.error,
        protocol: VpnProtocol.wireGuard,
        messageCode: 'wireguard_identity_invalid',
        noTunnelLeft: true,
      );
      h.controller.tunnelState = h.tunnel.state;
      h.tunnel.userDisconnectOpensSettings = true;

      await h.controller.requestUserDisconnect();

      expect(h.tunnel.disconnectByUserCalls, 1);
      expect(h.tunnel.openVpnSettingsCalls, 1);
      expect(h.tunnel.disconnectCalls, 0);
      expect(h.controller.tunnelState.phase, VpnRuntimePhase.error);
    });

    // Sixth review of D1 and D2 (27/11), point 6: a frame still showing
    // « Annuler » once the IDLE that ended a wait was read sent the stop to
    // Android's settings while the permanent VPN read as unknown, though native
    // code would have ended that restore in the app. An idle state this
    // controller is not connecting from goes to native code, which follows
    // Android's answer for any other IDLE.
    for (final bool? alwaysOn in <bool?>[null, true, false]) {
      test('a stop of an idle state lets native code decide '
          '(always-on: $alwaysOn)', () async {
        final h = await _signedInHarness();
        addTearDown(h.close);
        final SystemVpnProtection protection = SystemVpnProtection(
          alwaysOn: alwaysOn,
          lockdown: true,
        );
        h.tunnel.systemProtection = protection;
        h.tunnel.state = VpnRuntimeState(
          phase: VpnRuntimePhase.idle,
          systemProtection: protection,
        );
        h.controller.tunnelState = h.tunnel.state;

        await h.controller.requestUserDisconnect();

        expect(h.tunnel.openVpnSettingsCalls, 0);
        expect(h.tunnel.disconnectByUserCalls, 1);
        expect(h.tunnel.disconnectCalls, 1);
        expect(h.controller.tunnelState.phase, VpnRuntimePhase.idle);
      });
    }

    test('native code still sends the stop of an ordinary idle state to '
        'Android settings', () async {
      final h = await _signedInHarness();
      addTearDown(h.close);
      h.tunnel.state = const VpnRuntimeState(phase: VpnRuntimePhase.idle);
      h.controller.tunnelState = h.tunnel.state;
      h.tunnel.userDisconnectOpensSettings = true;

      await h.controller.requestUserDisconnect();

      expect(h.tunnel.disconnectByUserCalls, 1);
      expect(h.tunnel.openVpnSettingsCalls, 1);
      expect(h.tunnel.disconnectCalls, 0);
      expect(h.controller.tunnelState.phase, VpnRuntimePhase.idle);
    });

    // Same review, constat 1: before Android established a VPN (a restore's
    // attempt, a tile's connection), native code publishes the permanent VPN
    // its settings tell, or unknown, no longer Android's false for the
    // service. Its stop (the account restoration page) goes to native code,
    // which decides from Android's own answer and ends a restore in the app.
    for (final bool? alwaysOn in <bool?>[null, true]) {
      test('a stop during a connection native code started lets native code '
          'decide (always-on: $alwaysOn)', () async {
        final h = await _signedInHarness();
        addTearDown(h.close);
        final SystemVpnProtection protection = SystemVpnProtection(
          alwaysOn: alwaysOn,
          lockdown: true,
        );
        h.tunnel.systemProtection = protection;
        h.tunnel.state = VpnRuntimeState(
          phase: VpnRuntimePhase.connecting,
          protocol: VpnProtocol.openVpn,
          systemProtection: protection,
        );
        h.controller.tunnelState = h.tunnel.state;
        expect(h.controller.canCancelConnectionAttempt, isTrue);

        await h.controller.requestUserDisconnect();

        expect(h.tunnel.openVpnSettingsCalls, 0);
        expect(h.tunnel.disconnectByUserCalls, 1);
        expect(h.tunnel.disconnectCalls, 1);
        expect(h.controller.tunnelState.phase, VpnRuntimePhase.idle);
      });
    }

    // Controls of the above: the controller's own connection, still idle for
    // native code, keeps its decision (always-on off: the attempt is
    // cancelled, nothing is sent to native code or Android's settings).
    test('a stop while the app itself connects keeps the app decision', () async {
      final h = await _signedInHarness();
      addTearDown(h.close);
      h.tunnel.systemProtection = const SystemVpnProtection(
        alwaysOn: false,
        lockdown: false,
      );
      final Completer<void> entered = Completer<void>();
      final Completer<void> release = Completer<void>();
      h.tunnel.hooks['prepareTunnelRequest'] = () {
        entered.complete();
        return release.future;
      };
      final Future<void> connect = h.controller.connect();
      await entered.future;
      expect(h.controller.tunnelState.phase, VpnRuntimePhase.idle);
      expect(h.controller.canCancelConnectionAttempt, isTrue);

      await h.controller.requestUserDisconnect();
      release.complete();
      await connect;

      expect(h.tunnel.disconnectByUserCalls, 0);
      expect(h.tunnel.openVpnSettingsCalls, 0);
      expect(h.tunnel.wireGuardConnections, isEmpty);
      expect(h.tunnel.openVpnConnections, isEmpty);
      expect(h.controller.isConnecting, isFalse);
    });

    // Same review: after a stop its engine did not confirm, native code keeps
    // that engine with its error and no longer holds its VPN established (the
    // interface may be gone): the permanent VPN reads as unknown on Android
    // 12+, and « Se déconnecter » of that error (the account restoration page)
    // opened Android's settings instead of trying the stop again, with no
    // permanent VPN. An error that may leave a tunnel goes to native code too.
    for (final String code in <String>[
      'wireguard_stop_timeout',
      'openvpn_stop_timeout',
    ]) {
      for (final bool? alwaysOn in <bool?>[null, true, false]) {
        test('a stop of an error that may leave a tunnel lets native code '
            'decide ($code, always-on: $alwaysOn)', () async {
          final h = await _signedInHarness();
          addTearDown(h.close);
          final SystemVpnProtection protection = SystemVpnProtection(
            alwaysOn: alwaysOn,
            lockdown: false,
          );
          h.tunnel.systemProtection = protection;
          h.tunnel.state = VpnRuntimeState(
            phase: VpnRuntimePhase.error,
            protocol: code.startsWith('openvpn')
                ? VpnProtocol.openVpn
                : VpnProtocol.wireGuard,
            messageCode: code,
            systemProtection: protection,
          );
          h.controller.tunnelState = h.tunnel.state;
          expect(h.controller.tunnelState.noTunnelLeft, isFalse);

          await h.controller.requestUserDisconnect();

          expect(h.tunnel.openVpnSettingsCalls, 0);
          expect(h.tunnel.disconnectByUserCalls, 1);
          expect(h.tunnel.disconnectCalls, 1);
          expect(h.controller.tunnelState.phase, VpnRuntimePhase.idle);
        });
      }
    }

    test('native code still sends the stop of an error that may leave a '
        'tunnel to Android settings', () async {
      final h = await _signedInHarness();
      addTearDown(h.close);
      h.tunnel.state = const VpnRuntimeState(
        phase: VpnRuntimePhase.error,
        protocol: VpnProtocol.wireGuard,
        messageCode: 'wireguard_stop_timeout',
      );
      h.controller.tunnelState = h.tunnel.state;
      h.tunnel.userDisconnectOpensSettings = true;

      await h.controller.requestUserDisconnect();

      expect(h.tunnel.disconnectByUserCalls, 1);
      expect(h.tunnel.openVpnSettingsCalls, 1);
      expect(h.tunnel.disconnectCalls, 0);
      expect(h.controller.tunnelState.phase, VpnRuntimePhase.error);
      expect(h.controller.tunnelState.messageCode, 'wireguard_stop_timeout');
    });

    // Same review: the Disconnect button is disabled only once the frame is
    // rebuilt. A second tap on the frame still on screen read the permanent
    // VPN again while native code was stopping the tunnel, whose VPN it no
    // longer holds established: unknown on Android 12+, so Android's settings
    // opened during an ordinary stop. A stop under way takes no second one.
    for (final bool? duringStop in <bool?>[null, false]) {
      test('a second stop while the first is stopping changes nothing '
          '(always-on read during the stop: $duringStop)', () async {
        final h = await _signedInHarness();
        addTearDown(h.close);
        const SystemVpnProtection connected = SystemVpnProtection(
          alwaysOn: false,
          lockdown: false,
        );
        h.tunnel.systemProtection = connected;
        h.tunnel.state = const VpnRuntimeState(
          phase: VpnRuntimePhase.connected,
          protocol: VpnProtocol.wireGuard,
          systemProtection: connected,
        );
        h.controller.tunnelState = h.tunnel.state;
        final Completer<void> entered = Completer<void>();
        final Completer<void> release = Completer<void>();
        h.tunnel.hooks['disconnect'] = () {
          if (!entered.isCompleted) entered.complete();
          return release.future;
        };
        final Future<void> first = h.controller.requestUserDisconnect();
        await entered.future;
        expect(h.controller.isDisconnecting, isTrue);
        expect(h.controller.tunnelState.phase, VpnRuntimePhase.disconnecting);
        h.tunnel.systemProtection = SystemVpnProtection(
          alwaysOn: duringStop,
          lockdown: false,
        );

        await h.controller.requestUserDisconnect();
        await pumpEventQueue();

        expect(h.tunnel.openVpnSettingsCalls, 0);
        expect(h.tunnel.disconnectByUserCalls, 1);
        release.complete();
        await first;
        expect(h.tunnel.openVpnSettingsCalls, 0);
        expect(h.tunnel.disconnectByUserCalls, 1);
        expect(h.tunnel.disconnectCalls, 1);
        expect(h.controller.tunnelState.phase, VpnRuntimePhase.idle);
      });
    }

    test('a stop of a tunnel native code is stopping changes nothing', () async {
      final h = await _signedInHarness();
      addTearDown(h.close);
      h.tunnel.state = const VpnRuntimeState(
        phase: VpnRuntimePhase.disconnecting,
        protocol: VpnProtocol.openVpn,
      );
      h.controller.tunnelState = h.tunnel.state;
      expect(h.controller.isDisconnecting, isFalse);

      await h.controller.requestUserDisconnect();

      expect(h.tunnel.openVpnSettingsCalls, 0);
      expect(h.tunnel.disconnectByUserCalls, 0);
      expect(h.tunnel.disconnectCalls, 0);
      expect(h.controller.tunnelState.phase, VpnRuntimePhase.disconnecting);
    });

    test('user stop failure keeps the native stop error actionable', () async {
      final h = await _signedInHarness();
      addTearDown(h.close);
      h.tunnel.systemProtection = const SystemVpnProtection(
        alwaysOn: false,
        lockdown: false,
      );
      h.controller.tunnelState = const VpnRuntimeState(
        phase: VpnRuntimePhase.connected,
        protocol: VpnProtocol.wireGuard,
      );
      h.tunnel.disconnectFailure = const NativeVpnException(
        'wireguard_stop_timeout',
      );
      await h.controller.requestUserDisconnect();
      expect(h.controller.tunnelState.phase, VpnRuntimePhase.error);
      expect(h.controller.tunnelState.messageCode, 'wireguard_stop_timeout');
      expect(h.controller.notice, isNotNull);
    });

    // 26/11/2026 review: an error may say the traffic is not protected only
    // once no tunnel is left. A failure before the running tunnel's stop
    // (Android's preparation, the location steps) leaves that tunnel up.
    for (final Object failure in <Object>[
      const NativeVpnException('native_operation_failed'),
      StateError('unexpected'),
    ]) {
      for (final bool connected in <bool>[true, false]) {
        test('a failure before the previous tunnel stops leaves no tunnel '
            'only without one (${failure.runtimeType}, connected: '
            '$connected)', () async {
          final h = await _signedInHarness();
          addTearDown(h.close);
          if (connected) {
            h.tunnel.emitConnected(VpnProtocol.wireGuard);
            await pumpEventQueue();
          }
          h.tunnel.hooks['prepareTunnelRequest'] = () async => throw failure;
          await h.controller.connect();
          expect(h.tunnel.disconnectCalls, 0);
          expect(h.tunnel.wireGuardConnections, isEmpty);
          expect(h.controller.tunnelState.phase, VpnRuntimePhase.error);
          expect(h.controller.tunnelState.noTunnelLeft, !connected);
        });
      }
    }

    test(
      'a failure once the previous tunnel stopped leaves no tunnel',
      () async {
        final h = await _signedInHarness();
        addTearDown(h.close);
        h.tunnel.emitConnected(VpnProtocol.wireGuard);
        await pumpEventQueue();
        h.tunnel.permissionGranted = false;
        await h.controller.connect();
        expect(h.tunnel.disconnectCalls, 1);
        expect(h.tunnel.permissionCalls, 1);
        expect(h.controller.tunnelState.phase, VpnRuntimePhase.error);
        expect(h.controller.tunnelState.noTunnelLeft, isTrue);
      },
    );

    // VM campaign of 28/11/2026, E2: an error native code published while it
    // keeps a VPN host without a tunnel (`host_without_tunnel`) offers « Se
    // déconnecter », decided by native code; an ordinary error never does.
    test('only an error that keeps a VPN host offers its stop', () async {
      final h = await _signedInHarness();
      addTearDown(h.close);
      h.tunnel.emitState(
        const VpnRuntimeState(
          phase: VpnRuntimePhase.error,
          messageCode: 'system_vpn_resume_unavailable',
          noTunnelLeft: true,
          hostWithoutTunnel: true,
        ),
      );
      await pumpEventQueue();
      expect(h.controller.canStopHostWithoutTunnel, isTrue);
      h.tunnel.emitState(
        const VpnRuntimeState(
          phase: VpnRuntimePhase.error,
          messageCode: 'system_vpn_resume_unavailable',
          noTunnelLeft: true,
        ),
      );
      await pumpEventQueue();
      expect(h.controller.canStopHostWithoutTunnel, isFalse);
      for (final VpnRuntimePhase phase in <VpnRuntimePhase>[
        VpnRuntimePhase.idle,
        VpnRuntimePhase.connecting,
        VpnRuntimePhase.connected,
      ]) {
        h.tunnel.emitState(
          VpnRuntimeState(phase: phase, hostWithoutTunnel: true),
        );
        await pumpEventQueue();
        expect(h.controller.canStopHostWithoutTunnel, isFalse, reason: '$phase');
      }
    });

    for (final bool settings in <bool>[false, true]) {
      test('the stop of a kept VPN host is native code\'s '
          '(Android ${settings ? '8 and 9' : '10+'})', () async {
        final h = await _signedInHarness();
        addTearDown(h.close);
        h.tunnel.systemProtection = const SystemVpnProtection(lockdown: true);
        h.tunnel.emitState(
          const VpnRuntimeState(
            phase: VpnRuntimePhase.error,
            messageCode: 'system_vpn_resume_unavailable',
            noTunnelLeft: true,
            hostWithoutTunnel: true,
          ),
        );
        await pumpEventQueue();
        h.tunnel.userDisconnectOpensSettings = settings;

        await h.controller.requestUserDisconnect();

        expect(h.tunnel.disconnectByUserCalls, 1);
        expect(h.tunnel.openVpnSettingsCalls, settings ? 1 : 0);
        expect(h.tunnel.disconnectCalls, settings ? 0 : 1);
      });
    }

    // « Se connecter » from that error, failing before any engine (here the
    // preparation of the request): the host native code keeps is still there,
    // and so is its stop. Without a kept host, none appears.
    for (final Object failure in <Object>[
      const NativeVpnException('native_operation_failed'),
      StateError('unexpected'),
    ]) {
      for (final bool kept in <bool>[true, false]) {
        test('a failed connection keeps the stop of a kept VPN host only with '
            'one (${failure.runtimeType}, kept: $kept)', () async {
          final h = await _signedInHarness();
          addTearDown(h.close);
          h.tunnel.emitState(
            VpnRuntimeState(
              phase: VpnRuntimePhase.error,
              messageCode: 'system_vpn_resume_unavailable',
              noTunnelLeft: true,
              hostWithoutTunnel: kept,
            ),
          );
          await pumpEventQueue();
          h.tunnel.hooks['prepareTunnelRequest'] = () async => throw failure;
          await h.controller.connect();
          expect(h.controller.tunnelState.phase, VpnRuntimePhase.error);
          expect(h.controller.tunnelState.noTunnelLeft, isTrue);
          expect(h.controller.tunnelState.hostWithoutTunnel, kept);
          expect(h.controller.canStopHostWithoutTunnel, kept);
        });
      }
    }

    // A stop refused before it began (a newer command, a failed resume
    // write) leaves the tunnel running.
    for (final String code in <String>[
      'session_operation_cancelled',
      'native_operation_failed',
    ]) {
      test('a stop refused before it began ($code) keeps its tunnel', () async {
        final h = await _signedInHarness();
        addTearDown(h.close);
        h.tunnel.systemProtection = const SystemVpnProtection(
          alwaysOn: false,
          lockdown: false,
        );
        h.tunnel.emitConnected(VpnProtocol.wireGuard);
        await pumpEventQueue();
        h.tunnel.disconnectFailure = NativeVpnException(code);
        await h.controller.requestUserDisconnect();
        expect(h.tunnel.disconnectByUserCalls, 1);
        expect(h.controller.tunnelState.phase, VpnRuntimePhase.error);
        expect(h.controller.tunnelState.messageCode, code);
        expect(h.controller.tunnelState.noTunnelLeft, isFalse);
      });
    }

    test(
      'native always-on change during user stop cannot publish idle',
      () async {
        final h = await _signedInHarness();
        addTearDown(h.close);
        h.tunnel.systemProtection = const SystemVpnProtection(
          alwaysOn: false,
          lockdown: false,
        );
        h.tunnel.state = const VpnRuntimeState(
          phase: VpnRuntimePhase.connected,
          protocol: VpnProtocol.wireGuard,
        );
        h.controller.tunnelState = h.tunnel.state;
        h.tunnel.userDisconnectOpensSettings = true;
        await h.controller.requestUserDisconnect();
        expect(h.controller.tunnelState.phase, VpnRuntimePhase.connected);
        expect(h.tunnel.disconnectCalls, 0);
        expect(h.tunnel.openVpnSettingsCalls, 1);
      },
    );

    test('resume refreshes protection locally without connecting', () async {
      final h = await _signedInHarness();
      addTearDown(h.close);
      h.tunnel.systemProtection = const SystemVpnProtection(
        alwaysOn: true,
        lockdown: true,
        resumeState: SystemProtectionResumeState.ready,
      );

      await h.controller.onAppResumed();

      expect(h.controller.systemProtection.isActive, isTrue);
      expect(h.tunnel.wireGuardConnections, isEmpty);
      expect(h.tunnel.openVpnConnections, isEmpty);
      expect(h.api.ipRequests, isEmpty);
    });
  });
  const dualLocation = Location(
    id: 'frankfurt-01',
    city: 'Frankfurt',
    countryCode: 'DE',
    displayName: 'Frankfurt 1',
    supportedProtocols: {VpnProtocol.wireGuard, VpnProtocol.openVpn},
    supportsIpv6: true,
  );
  const unavailable6 = ApiException(
    statusCode: 503,
    errorCode: 'ipv6_unavailable',
  );
  group('IPv6 explicit activation', () {
    for (final protocol in dualLocation.supportedProtocols) {
      test(
        'refreshes public catalog for $protocol despite device projection',
        () async {
          final h = await _signedInHarness();
          addTearDown(h.close);
          h.api.locationsResult = [dualLocation];
          await h.controller.selectProtocol(protocol);
          await h.controller.connect();
          expect(h.api.ipRequests.first, ('registerDevice', true));
          if (protocol == VpnProtocol.openVpn) {
            expect(h.api.ipRequests.last, ('createOpenVpnProfile', true));
          }
          expect(
            h.tunnel.wireGuardConnections.length +
                h.tunnel.openVpnConnections.length,
            1,
          );
        },
      );
    }
    for (final capability in ['absent', 'unavailable']) {
      test('catalog $capability omits ip_families', () async {
        final h = await _signedInHarness();
        addTearDown(h.close);
        if (capability == 'unavailable') {
          h.api.locationsFailure = const ApiException(
            statusCode: 503,
            errorCode: 'target_unavailable',
          );
        }
        await h.controller.connect();
        expect(h.api.ipRequests, [('registerDevice', false)]);
        expect(h.tunnel.wireGuardConnections, hasLength(1));
      });
    }
    test(
      'enrollment fallback remains omitted during OpenVPN creation',
      () async {
        final h = await _signedInHarness();
        addTearDown(h.close);
        h.api.locationsResult = [dualLocation];
        h.api.registerDeviceFailures.add(unavailable6);
        await h.controller.selectProtocol(VpnProtocol.openVpn);
        await h.controller.connect();
        expect(h.api.ipRequests, [
          ('registerDevice', true),
          ('registerDevice', false),
          ('createOpenVpnProfile', false),
        ]);
        expect(
          h.api.registerDeviceCalls.map((v) => v.publicKey).toSet(),
          hasLength(1),
        );
        expect(h.tunnel.openVpnConnections, hasLength(1));
        expect(h.controller.notice?.messageKey, 'network.ipv4Fallback');
      },
    );
    for (final renewal in [false, true]) {
      test(
        'OpenVPN ${renewal ? "renewal" : "creation"} fallback preserves CSR',
        () async {
          final h = await _signedInHarness();
          addTearDown(h.close);
          await h.controller.selectProtocol(VpnProtocol.openVpn);
          if (renewal) {
            await h.controller.connect();
            h.api.deviceListResult = _devices('device-android');
          }
          h.api.ipRequests.clear();
          h.api.locationsResult = [dualLocation];
          final method = renewal
              ? 'renewOpenVpnProfile'
              : 'createOpenVpnProfile';
          h.api.ipFailures[method] = [unavailable6];
          if (renewal) {
            await h.controller.renewOpenVpnProfile();
          } else {
            await h.controller.connect();
          }
          expect(
            h.api.ipRequests.where((v) => v.$1 == method).map((v) => v.$2),
            [true, false],
          );
          expect(
            h.api.csrRequests
                .where((v) => v.$1 == method)
                .map((v) => v.$2)
                .toSet(),
            hasLength(1),
          );
          expect(h.tunnel.openVpnConnections, hasLength(renewal ? 2 : 1));
        },
      );
    }
    for (final stage in [
      'prepareTunnelRequest',
      'locations',
      'registerDevice',
      'createOpenVpnProfile',
      'getOrCreateOpenVpnCsr',
      'requestVpnPermission',
    ]) {
      for (final action in ['disconnect', 'userDisconnect', 'signOut']) {
        test('$action during $stage prevents subsequent preparation', () async {
          final h = await _signedInHarness();
          addTearDown(h.close);
          h.api.locationsResult = [dualLocation];
          h.tunnel.systemProtection = const SystemVpnProtection(
            alwaysOn: false,
            lockdown: false,
          );
          await h.controller.selectProtocol(VpnProtocol.openVpn);
          final entered = Completer<void>(), release = Completer<void>();
          Future<void> pause() {
            entered.complete();
            return release.future;
          }

          if (stage == 'prepareTunnelRequest' ||
              stage == 'getOrCreateOpenVpnCsr' ||
              stage == 'requestVpnPermission') {
            h.tunnel.hooks[stage] = pause;
          } else {
            h.api.hooks[stage] = pause;
          }
          h.api.ipFailures['createOpenVpnProfile'] = [unavailable6];
          h.api.registerDeviceFailures.add(unavailable6);
          final connect = h.controller.connect();
          await entered.future;
          if (action == 'disconnect') {
            await h.controller.disconnect();
          } else if (action == 'userDisconnect') {
            await h.controller.requestUserDisconnect();
          } else {
            await h.controller.signOut();
          }
          final before = h.api.ipRequests.length;
          release.complete();
          await connect;
          expect(h.api.ipRequests.length, lessThanOrEqualTo(before + 1));
          expect(h.tunnel.openVpnConnections, isEmpty);
          expect(h.tunnel.wireGuardConnections, isEmpty);
          expect(h.controller.isConnecting, isFalse);
        });
      }
    }
    test(
      'late fallback response after changing location cannot start tunnel',
      () async {
        final h = await _signedInHarness();
        addTearDown(h.close);
        h.api.locationsResult = [dualLocation];
        h.api.registerDeviceFailures.add(unavailable6);
        final entered = Completer<void>(), release = Completer<void>();
        var calls = 0;
        h.api.hooks['registerDevice'] = () {
          if (++calls == 2) {
            entered.complete();
            return release.future;
          }
          return Future<void>.value();
        };
        final connecting = h.controller.connect();
        await entered.future;
        await h.controller.disconnect();
        await h.controller.selectLocation(_frankfurt02);
        release.complete();
        await connecting;
        expect(h.tunnel.wireGuardConnections, isEmpty);
        expect(h.controller.currentDeviceId, isNull);
        expect(h.controller.selectedLocation?.id, 'frankfurt-02');
      },
    );
  });

  group('OpenVPN profile revocation', () {
    for (final mode in [
      'create',
      'automatic-renewal',
      'pending-renewal',
      'explicit-renewal',
    ]) {
      test(
        'A4 $mode removes only the revoked identity and the next explicit connection uses a fresh CSR',
        () async {
          final h = await _restoredHarness(events: []);
          addTearDown(h.close);
          h.api.deviceConfiguration = _wireGuardConfigurationFor(
            'device-current',
          );
          h.api.openVpnActivation = _openVpnActivation('device-current');
          // Listed when the connection starts, revoked before its request.
          h.api.deviceListResult = _devices('device-current', openVpn: true);
          await h.controller.selectProtocol(VpnProtocol.openVpn);
          h.tunnel.openVpnCertificateStatus = OpenVpnCertificateStatus(
            phase: mode == 'automatic-renewal'
                ? OpenVpnCertificatePhase.expiring
                : OpenVpnCertificatePhase.valid,
            renewalPending: mode == 'pending-renewal',
          );
          const refusal = ApiException(
            statusCode: 409,
            errorCode: 'openvpn_profile_revoked',
          );
          h.api.createOpenVpnFailure = refusal;
          h.api.renewOpenVpnFailure = refusal;
          final originalCsr = h.tunnel.openVpnCsr;
          final originalWireGuardKey = h.tunnel.wireGuardPublicKey;
          final otherMigration = _locationMigration(
            deviceId: 'other-device',
            status: LocationMigrationStatus.blocked,
          );
          h.store.migrations['user-a/other-device'] = otherMigration;
          if (mode == 'explicit-renewal') {
            await h.controller.renewOpenVpnProfile();
          } else {
            await h.controller.connect();
          }
          expect(h.api.createOpenVpnCalls.length + h.api.renewOpenVpnCalls, 1);
          expect(h.tunnel.openVpnConnections, isEmpty);
          expect(h.tunnel.clearedOpenVpnIdentities, ['user-a/device-current']);
          expect(h.tunnel.clearedAccountIds, isEmpty);
          expect(h.tunnel.wireGuardPublicKey, originalWireGuardKey);
          expect(h.controller.currentDeviceId, 'device-current');
          expect(h.controller.token, 'session-a');
          expect(
            h.store.migrations['user-a/other-device'],
            same(otherMigration),
          );
          expect(h.api.revokeOpenVpnProfileIds, isEmpty);
          expect(h.controller.notice?.messageKey, 'openvpnCleanup.complete');
          expect(h.controller.openVpnRevocation, isNull);
          h.api.createOpenVpnFailure = null;
          h.api.renewOpenVpnFailure = null;
          await h.controller.connect();
          expect(h.api.createOpenVpnCalls.last.csrPem, isNot(originalCsr));
          expect(h.tunnel.openVpnCsrCalls.last.renewal, isFalse);
          expect(h.tunnel.openVpnConnections, hasLength(1));
        },
      );
    }

    test(
      'a network failure after cleanup preserves the new CSR for idempotent retry',
      () async {
        final h = await _restoredHarness(events: []);
        addTearDown(h.close);
        h.api.deviceConfiguration = _wireGuardConfigurationFor(
          'device-current',
        );
        h.api.openVpnActivation = _openVpnActivation('device-current');
        await h.controller.selectProtocol(VpnProtocol.openVpn);
        h.api.createOpenVpnFailure = const ApiException(
          statusCode: 409,
          errorCode: 'openvpn_profile_revoked',
        );
        await h.controller.connect();
        h.api.createOpenVpnFailure = const ApiNetworkException();
        await h.controller.connect();
        h.api.createOpenVpnFailure = null;
        await h.controller.connect();
        expect(h.api.createOpenVpnCalls, hasLength(3));
        expect(
          h.api.createOpenVpnCalls[0].csrPem,
          isNot(h.api.createOpenVpnCalls[1].csrPem),
        );
        expect(
          h.api.createOpenVpnCalls[1].csrPem,
          h.api.createOpenVpnCalls[2].csrPem,
        );
        expect(h.tunnel.revocationCleanupCalls, hasLength(1));
      },
    );

    for (final replacement in [
      'same-account',
      'another-account',
      'device',
      'csr',
    ]) {
      test(
        'late revocation cannot remove a replacement $replacement',
        () async {
          final h = await _restoredHarness(events: []);
          addTearDown(h.close);
          h.api.deviceConfiguration = _wireGuardConfigurationFor(
            'device-current',
          );
          await h.controller.selectProtocol(VpnProtocol.openVpn);
          final entered = Completer<void>();
          final release = Completer<void>();
          h.api.hooks['createOpenVpnProfile'] = () async {
            entered.complete();
            await release.future;
            throw const ApiException(
              statusCode: 409,
              errorCode: 'openvpn_profile_revoked',
            );
          };
          final connecting = h.controller.connect();
          await entered.future;
          if (replacement.endsWith('account')) {
            await h.controller.signOut();
            h.api.loginResult = _session('session-next');
            h.api.profilesByToken['session-next'] = _profile(
              replacement == 'same-account' ? 'user-a' : 'user-b',
            );
            await h.controller.signIn(
              email: 'next@example.test',
              password: 'fixture',
            );
          } else if (replacement == 'device') {
            h.controller.currentDeviceId = 'device-new';
          } else {
            h.tunnel.openVpnCsr = 'newer-csr-not-revoked';
          }
          release.complete();
          await connecting;
          expect(h.tunnel.clearedOpenVpnIdentities, isEmpty);
          expect(h.controller.openVpnRevocation, isNull);
          expect(h.controller.isSignedIn, isTrue);
          expect(h.tunnel.openVpnConnections, isEmpty);
          if (replacement != 'csr') {
            expect(h.tunnel.revocationCleanupCalls, isEmpty);
          }
        },
      );
    }

    for (final stopped in [false, true]) {
      test(
        'incomplete cleanup (stopped=$stopped) blocks profile calls and can be restored then retried',
        () async {
          final h = await _restoredHarness(events: []);
          addTearDown(h.close);
          h.api.deviceConfiguration = _wireGuardConfigurationFor(
            'device-current',
          );
          await h.controller.selectProtocol(VpnProtocol.openVpn);
          h.tunnel.cleanupResult = OpenVpnRevocationResult(
            accountId: 'user-a',
            deviceId: 'device-current',
            csrSha256: sha256
                .convert(utf8.encode(h.tunnel.openVpnCsr))
                .toString(),
            tunnelStopped: stopped,
            stopError: stopped ? null : 'openvpn_stop_timeout',
            storageError: stopped ? 'openvpn_identity_clear_failed' : null,
          );
          h.api.createOpenVpnFailure = const ApiException(
            statusCode: 409,
            errorCode: 'openvpn_profile_revoked',
          );
          await h.controller.connect();
          expect(h.controller.openVpnRevocation?.tunnelStopped, stopped);
          await h.controller.connect();
          await h.controller.renewOpenVpnProfile();
          expect(h.api.createOpenVpnCalls, hasLength(1));
          expect(h.api.renewOpenVpnCalls, 0);
          await h.controller.initialize();
          expect(h.controller.openVpnRevocation?.tunnelStopped, stopped);
          h.tunnel.cleanupResult = null;
          await h.controller.retryOpenVpnRevocation();
          expect(h.controller.openVpnRevocation, isNull);
          expect(h.controller.notice?.messageKey, 'openvpnCleanup.complete');
          expect(h.tunnel.openVpnConnections, isEmpty);
          expect(h.api.createOpenVpnCalls, hasLength(1));
        },
      );
    }

    test(
      'simultaneous retries share cleanup and a late completion cannot update another account',
      () async {
        final h = await _restoredHarness(events: []);
        addTearDown(h.close);
        h.tunnel.pendingRevocation = OpenVpnRevocationResult(
          accountId: 'user-a',
          deviceId: 'device-current',
          csrSha256: sha256
              .convert(utf8.encode(h.tunnel.openVpnCsr))
              .toString(),
        );
        await h.controller.initialize();
        final entered = Completer<void>();
        final release = Completer<void>();
        h.tunnel.hooks['cleanRevokedOpenVpnIdentity'] = () async {
          entered.complete();
          await release.future;
        };
        final first = h.controller.retryOpenVpnRevocation();
        await entered.future;
        await h.controller.retryOpenVpnRevocation();
        expect(h.tunnel.revocationCleanupCalls, hasLength(1));
        await h.controller.signOut();
        h.api.loginResult = _session('session-b');
        h.api.profilesByToken['session-b'] = _profile('user-b');
        await h.controller.signIn(email: 'b@example.test', password: 'fixture');
        release.complete();
        await first;
        expect(h.controller.openVpnRevocation, isNull);
        expect(h.controller.notice, isNull);
        expect(h.controller.token, 'session-b');
      },
    );

    test(
      'a cleanup left behind by a cancelled migration does not block its retry',
      () async {
        final h = await _restoredHarness(events: []);
        addTearDown(h.close);
        h.api.deviceConfiguration = _wireGuardConfigurationFor(
          'device-current',
        );
        h.api.migrationStartResult = _locationMigration(
          status: LocationMigrationStatus.ready,
        );
        h.api.listDeviceResults.addAll([
          _devices('device-current'),
          _devices('device-current', location: _frankfurt02),
        ]);
        h.api.locationsResult = const [_frankfurt, _frankfurt02];
        await h.controller.refreshLocations();
        await h.controller.selectLocation(_frankfurt02);
        await h.controller.selectProtocol(VpnProtocol.openVpn);
        h.tunnel.cleanupResult = OpenVpnRevocationResult(
          accountId: 'user-a',
          deviceId: 'device-current',
          csrSha256: sha256
              .convert(utf8.encode(h.tunnel.openVpnCsr))
              .toString(),
          tunnelStopped: true,
          storageError: 'openvpn_identity_clear_failed',
        );
        h.api.createOpenVpnFailure = const ApiException(
          statusCode: 409,
          errorCode: 'openvpn_profile_revoked',
        );
        final entered = Completer<void>();
        final release = Completer<void>();
        h.tunnel.hooks['cleanRevokedOpenVpnIdentity'] = () async {
          entered.complete();
          await release.future;
        };
        final connecting = h.controller.connect();
        await entered.future;
        // Ends the migration scope of the cleanup, not its device or session.
        await h.controller.disconnect();
        release.complete();
        await connecting;
        h.tunnel.hooks.remove('cleanRevokedOpenVpnIdentity');
        expect(h.controller.currentDeviceId, 'device-current');
        expect(h.controller.token, 'session-a');
        expect(h.tunnel.revocationCleanupCalls, hasLength(1));
        await h.controller.initialize();
        expect(
          h.controller.openVpnRevocation?.storageError,
          'openvpn_identity_clear_failed',
        );
        h.tunnel.cleanupResult = null;
        await h.controller.retryOpenVpnRevocation();
        expect(h.tunnel.revocationCleanupCalls, hasLength(2));
        expect(h.controller.openVpnRevocation, isNull);
        expect(h.controller.notice?.messageKey, 'openvpnCleanup.complete');
      },
    );

    for (final failure in <ApiFailure>[
      const ApiException(statusCode: 409, errorCode: 'openvpn_profile_exists'),
      const ApiException(
        statusCode: 503,
        errorCode: 'openvpn_signer_unavailable',
      ),
      const ApiException(statusCode: 503, errorCode: 'openvpn_profile_revoked'),
      const ApiNetworkException(),
    ]) {
      test(
        'unconfirmed refusal ${failure.code}/${failure.statusCode} preserves OpenVPN identity',
        () async {
          final h = await _signedInHarness();
          addTearDown(h.close);
          await h.controller.selectProtocol(VpnProtocol.openVpn);
          h.api.createOpenVpnFailure = failure;
          await h.controller.connect();
          expect(h.tunnel.revocationCleanupCalls, isEmpty);
          expect(h.tunnel.clearedOpenVpnIdentities, isEmpty);
        },
      );
    }
  });
  group('migration account isolation', () {
    for (final errorCode in [
      'device_location_locked',
      'device_identity_revoked',
    ]) {
      test(
        'device replacement cancels delayed $errorCode cleanup after migration',
        () async {
          final h = await _restoredHarness(events: []);
          addTearDown(h.close);
          h.api.locationsResult = const [_frankfurt, _frankfurt02];
          await h.controller.refreshLocations();
          await h.controller.selectLocation(_frankfurt02);
          h.store.migrations['user-a/device-current'] = _locationMigration(
            status: LocationMigrationStatus.ready,
          );
          h.api.listDeviceResults.addAll([
            _devices('device-current'),
            _devices('device-current', location: _frankfurt02),
          ]);
          h.api.registerDeviceFailures.add(
            ApiException(statusCode: 409, errorCode: errorCode),
          );
          final entered = Completer<void>();
          final release = Completer<void>();
          final hooks = errorCode == 'device_location_locked'
              ? h.api.hooks
              : h.tunnel.hooks;
          final boundary = errorCode == 'device_location_locked'
              ? 'revokeOpenVpnProfile'
              : 'clearAccountIdentity';
          hooks[boundary] = () async {
            entered.complete();
            await release.future;
          };
          final connecting = h.controller.connect();
          await entered.future;
          h.controller.currentDeviceId = 'device-new';
          h.store.deviceIds['user-a'] = 'device-new';
          final newMigration = _locationMigration(
            deviceId: 'device-new',
            status: LocationMigrationStatus.blocked,
          );
          h.store.migrations['user-a/device-new'] = newMigration;
          final previousClears = List<String>.of(h.store.clearedMigrations);
          release.complete();
          await connecting;
          expect(h.controller.currentDeviceId, 'device-new');
          expect(h.store.deviceIds['user-a'], 'device-new');
          expect(h.store.migrations['user-a/device-new'], same(newMigration));
          expect(h.store.clearedMigrations, previousClears);
          expect(h.tunnel.clearedOpenVpnIdentities, isEmpty);
          expect(h.tunnel.wireGuardConnections, isEmpty);
          expect(h.api.registerDeviceCalls, hasLength(1));
          expect(h.controller.isConnecting, isFalse);
        },
      );
    }

    for (final boundary in ['requestVpnPermission', 'createOpenVpnProfile']) {
      test(
        'device replacement after a ready migration invalidates delayed $boundary',
        () async {
          final h = await _restoredHarness(events: []);
          addTearDown(h.close);
          h.api.deviceConfiguration = _wireGuardConfigurationFor(
            'device-current',
          );
          h.api.openVpnActivation = _openVpnActivation('device-current');
          h.api.migrationStartResult = _locationMigration(
            status: LocationMigrationStatus.ready,
          );
          h.api.listDeviceResults.addAll([
            _devices('device-current'),
            _devices('device-current', location: _frankfurt02),
          ]);
          h.api.locationsResult = const [_frankfurt, _frankfurt02];
          await h.controller.refreshLocations();
          await h.controller.selectLocation(_frankfurt02);
          await h.controller.selectProtocol(VpnProtocol.openVpn);
          final entered = Completer<void>();
          final release = Completer<void>();
          final hooks = boundary == 'requestVpnPermission'
              ? h.tunnel.hooks
              : h.api.hooks;
          hooks[boundary] = () async {
            entered.complete();
            await release.future;
          };
          final connecting = h.controller.connect();
          await entered.future;
          h.controller.currentDeviceId = 'device-new';
          release.complete();
          await connecting;
          expect(h.tunnel.openVpnConnections, isEmpty);
          expect(h.controller.currentDeviceId, 'device-new');
          expect(h.controller.isConnecting, isFalse);
          expect(
            h.controller.notice?.arguments['code'],
            isNot('tunnel_start_unexpected'),
          );
        },
      );
    }

    for (final bState in ['no-device', 'device-only', 'own-migration']) {
      test(
        'A3 normal blocked migration cannot contaminate B ($bState), and A can return',
        () async {
          final h = await _restoredHarness(events: []);
          addTearDown(h.close);
          h.api.locationsResult = [_frankfurt, _frankfurt02];
          await h.controller.refreshLocations();
          h.api.migrationStartResult = _locationMigration(
            status: LocationMigrationStatus.blocked,
          );
          await h.controller.selectProtocol(VpnProtocol.openVpn);
          await h.controller.selectLocation(_frankfurt02);
          await h.controller.connect();
          final aMigration = h.controller.locationMigration!;
          expect(aMigration.status, LocationMigrationStatus.blocked);
          expect(h.api.startMigrationCalls, hasLength(1));
          await h.controller.signOut();
          h.api.loginResult = _session('session-b');
          h.api.profilesByToken['session-b'] = _profile('user-b');
          h.api.deviceListResult = const DeviceList(limit: 2, devices: []);
          if (bState != 'no-device') {
            h.store.deviceIds['user-b'] = 'device-b';
            h.api.deviceListResult = _devices('device-b');
          }
          final bMigration = _locationMigration(
            deviceId: 'device-b',
            status: LocationMigrationStatus.blocked,
            targetLocationId: _frankfurt.id,
          );
          if (bState == 'own-migration') {
            h.store.migrations['user-b/device-b'] = bMigration;
          }
          expect(
            await h.controller.signIn(
              email: 'b@example.test',
              password: 'fixture',
            ),
            isTrue,
          );
          expect(
            h.controller.locationMigration,
            bState == 'own-migration' ? same(bMigration) : isNull,
          );
          expect(
            h.controller.isLocationMigrationLocked,
            bState == 'own-migration',
          );
          if (bState != 'own-migration') {
            await h.controller.selectLocation(_frankfurt);
            await h.controller.selectProtocol(VpnProtocol.wireGuard);
            expect(h.controller.selectedLocation, _frankfurt);
            expect(h.controller.selectedProtocol, VpnProtocol.wireGuard);
            expect(h.controller.notice, isNull);
          }
          expect(h.api.migrationPollCalls, isEmpty);
          expect(h.store.migrations['user-a/device-current'], same(aMigration));
          await h.controller.signOut();
          h.api.loginResult = _session('session-a-new');
          h.api.profilesByToken['session-a-new'] = _profile('user-a');
          h.api.deviceListResult = _devices('device-current');
          await h.controller.signIn(
            email: 'a@example.test',
            password: 'fixture',
          );
          expect(h.controller.locationMigration, same(aMigration));
          expect(h.tunnel.clearedAccountIds, isEmpty);
          expect(h.tunnel.clearedOpenVpnIdentities, isEmpty);
        },
      );
    }

    for (final noDevice in [false, true]) {
      test(
        'restoration clears previous memory with ${noDevice ? "no device" : "no saved migration"}',
        () async {
          final h = await _blockedMigrationHarness();
          addTearDown(h.close);
          expect(h.controller.isLocationMigrationLocked, isTrue);
          if (noDevice) {
            h.store.deviceIds.remove('user-a');
          } else {
            h.store.migrations.remove('user-a/device-current');
          }
          await h.controller.initialize();
          expect(h.controller.locationMigration, isNull);
          expect(h.controller.isLocationMigrationLocked, isFalse);
          expect(h.api.migrationPollCalls, isEmpty);
        },
      );
    }

    for (final nextUser in ['user-a', 'user-b']) {
      for (final corrupt in [false, true]) {
        test(
          'late ${corrupt ? "malformed" : "valid"} read cannot alter a new session of $nextUser',
          () async {
            final h = await _blockedMigrationHarness();
            addTearDown(h.close);
            final entered = Completer<void>();
            final release = Completer<void>();
            h.store.hooks['readLocationMigration'] = () async {
              h.store.hooks.remove('readLocationMigration');
              entered.complete();
              await release.future;
              if (corrupt) throw const CorruptLocationMigration();
            };
            final restoring = h.controller.initialize();
            await entered.future;
            expect(h.controller.locationMigration, isNull);
            await h.controller.signOut();
            final nextMigration = _locationMigration(
              deviceId: 'device-current',
              targetLocationId: _frankfurt.id,
              status: LocationMigrationStatus.blocked,
            );
            h.api.loginResult = _session('session-next');
            h.api.profilesByToken['session-next'] = _profile(nextUser);
            h.store.deviceIds[nextUser] = 'device-current';
            h.store.migrations['$nextUser/device-current'] = nextMigration;
            await h.controller.signIn(
              email: 'next@example.test',
              password: 'fixture',
            );
            release.complete();
            await restoring;
            expect(h.controller.locationMigration, same(nextMigration));
            expect(
              h.store.migrations['$nextUser/device-current'],
              same(nextMigration),
            );
            expect(h.store.clearedMigrations, isEmpty);
            expect(h.controller.notice, isNull);
            expect(h.controller.token, 'session-next');
          },
        );
      }
    }

    for (final outcome in ['success', '401', 'network']) {
      test('late migration $outcome cannot affect another account', () async {
        final h = await _blockedMigrationHarness();
        addTearDown(h.close);
        final entered = Completer<void>();
        final release = Completer<void>();
        h.api.hooks['getLocationMigration'] = () async {
          h.api.hooks.remove('getLocationMigration');
          entered.complete();
          await release.future;
          if (outcome == '401') {
            throw const ApiException(
              statusCode: 401,
              errorCode: 'unauthorized',
            );
          }
          if (outcome == 'network') throw const ApiNetworkException();
        };
        final following = h.controller.resumeLocationMigration();
        await entered.future;
        await h.controller.signOut();
        h.api.loginResult = _session('session-b');
        h.api.profilesByToken['session-b'] = _profile('user-b');
        await h.controller.signIn(email: 'b@example.test', password: 'fixture');
        final currentNotice = h.controller.notice;
        release.complete();
        await following;
        expect(h.controller.token, 'session-b');
        expect(h.controller.locationMigration, isNull);
        expect(h.controller.notice, currentNotice);
        expect(h.store.clearSessionCalls, 1);
        expect(h.store.clearedMigrations, isEmpty);
        expect(
          h.api.migrationPollCalls.every((call) => call.token == 'session-a'),
          isTrue,
        );
      });
    }

    test(
      'following a server migration alone never presents a connection',
      () async {
        final delayEntered = Completer<void>();
        final delay = Completer<void>();
        final h = await _blockedMigrationHarness(
          migrationDelay: (_) {
            if (!delayEntered.isCompleted) delayEntered.complete();
            return delay.future;
          },
        );
        addTearDown(h.close);
        h.api.migrationPollResults.add(
          _locationMigration(status: LocationMigrationStatus.draining),
        );
        final following = h.controller.resumeLocationMigration();
        await delayEntered.future;
        expect(h.controller.isConnecting, isTrue);
        // No tunnel follows this work: the card keeps the native phase.
        expect(h.controller.presentedTunnelPhase, VpnRuntimePhase.idle);
        delay.complete();
        await following;
        expect(h.tunnel.openVpnConnections, isEmpty);
      },
    );

    test(
      'device replacement cancels the wait and preserves a new connection busy flag',
      () async {
        final delayEntered = Completer<void>();
        final delay = Completer<void>();
        final h = await _blockedMigrationHarness(
          migrationDelay: (_) {
            delayEntered.complete();
            return delay.future;
          },
        );
        addTearDown(h.close);
        h.api.migrationPollResults.add(
          _locationMigration(status: LocationMigrationStatus.draining),
        );
        final following = h.controller.resumeLocationMigration();
        await delayEntered.future;
        h.controller.currentDeviceId = 'device-new';
        expect(h.controller.locationMigration, isNull);
        expect(h.controller.isConnecting, isFalse);
        final connectEntered = Completer<void>();
        final connectRelease = Completer<void>();
        h.api.hooks['registerDevice'] = () async {
          connectEntered.complete();
          await connectRelease.future;
        };
        final connecting = h.controller.connect();
        await connectEntered.future;
        await following.timeout(const Duration(seconds: 1));
        expect(h.controller.isConnecting, isTrue);
        expect(h.api.migrationPollCalls, hasLength(1));
        expect(h.store.migrations['user-a/device-current'], isNotNull);
        delay.complete();
        connectRelease.complete();
        await connecting;
        expect(h.tunnel.wireGuardConnections, hasLength(1));
      },
    );

    test(
      'device change during migration 401 cannot invalidate the account',
      () async {
        final h = await _blockedMigrationHarness();
        addTearDown(h.close);
        final entered = Completer<void>();
        final release = Completer<void>();
        h.api.hooks['getLocationMigration'] = () async {
          entered.complete();
          await release.future;
          throw const ApiException(statusCode: 401, errorCode: 'unauthorized');
        };
        final following = h.controller.resumeLocationMigration();
        await entered.future;
        h.controller.currentDeviceId = 'device-new';
        release.complete();
        await following;
        expect(h.controller.isSignedIn, isTrue);
        expect(h.store.clearSessionCalls, 0);
        expect(h.controller.notice, isNull);
      },
    );

    for (final mismatch in ['device', 'migration', 'target', 'source']) {
      test(
        'rejects a migration response with mismatched $mismatch before publication or storage',
        () async {
          final h = await _blockedMigrationHarness();
          addTearDown(h.close);
          final original = h.controller.locationMigration!;
          h.api.migrationPollResults.add(
            DeviceLocationMigration(
              migrationId: mismatch == 'migration'
                  ? 'foreign-migration'
                  : original.migrationId,
              deviceId: mismatch == 'device'
                  ? 'foreign-device'
                  : original.deviceId,
              sourceLocationId: mismatch == 'source'
                  ? 'foreign-source'
                  : original.sourceLocationId,
              targetLocationId: mismatch == 'target'
                  ? 'foreign-target'
                  : original.targetLocationId,
              status: LocationMigrationStatus.ready,
            ),
          );
          await h.controller.resumeLocationMigration();
          expect(h.controller.locationMigration, same(original));
          expect(h.store.migrations['user-a/device-current'], same(original));
          expect(h.store.clearedMigrations, isEmpty);
          expect(
            h.controller.notice?.arguments['code'],
            'location_migration_conflict',
          );
        },
      );
    }

    test('malformed current record only clears its own slot', () async {
      final h = await _blockedMigrationHarness();
      addTearDown(h.close);
      final other = _locationMigration(
        deviceId: 'device-b',
        status: LocationMigrationStatus.blocked,
      );
      h.store.migrations['user-b/device-b'] = other;
      h.store.hooks['readLocationMigration'] = () async {
        throw const CorruptLocationMigration();
      };
      await h.controller.initialize();
      expect(h.controller.locationMigration, isNull);
      expect(h.store.clearedMigrations, ['user-a/device-current']);
      expect(h.store.migrations['user-b/device-b'], same(other));
      expect(h.controller.isSignedIn, isTrue);
      expect(h.tunnel.clearedAccountIds, isEmpty);
    });
  });

  group('session lifecycle regression', () {
    for (final VpnProtocol protocol in VpnProtocol.values) {
      test('A1 unauthorized stops $protocol and clears the session', () async {
        final h = await _signedInHarness();
        addTearDown(h.close);
        h.tunnel.emitConnected(protocol);
        await Future<void>.delayed(Duration.zero);
        h.api.listDevicesFailure = const ApiException(
          statusCode: 401,
          errorCode: 'unauthorized',
        );
        await h.controller.refreshDevices();
        expect(h.tunnel.disconnectCalls, 1);
        expect(h.store.storedSession, isNull);
        expect(h.controller.sessionTermination, isNull);
        expect(h.controller.isSignedIn, isFalse);
        expect(h.api.logoutTokens, isEmpty);
        expect(h.controller.notice?.arguments['code'], 'unauthorized');
      });
    }

    for (final boundary in <String>[
      'listDevices',
      'registerDevice',
      'createOpenVpnProfile',
      'requestVpnPermission',
      'getOrCreateWireGuardPublicKey',
      'getOrCreateOpenVpnCsr',
    ]) {
      test('A2 logout invalidates the delayed $boundary result', () async {
        final h = await _signedInHarness();
        addTearDown(h.close);
        if (boundary.contains('OpenVpn')) {
          await h.controller.selectProtocol(VpnProtocol.openVpn);
        }
        final entered = Completer<void>();
        final release = Completer<void>();
        final hooks =
            boundary.startsWith('getOr') || boundary == 'requestVpnPermission'
            ? h.tunnel.hooks
            : h.api.hooks;
        hooks[boundary] = () async {
          entered.complete();
          await release.future;
        };
        final connecting = h.controller.connect();
        await entered.future;
        await h.controller.signOut();
        final savedDevice = h.store.deviceIds['user-a'];
        release.complete();
        await connecting;
        expect(h.tunnel.wireGuardConnections, isEmpty);
        expect(h.tunnel.openVpnConnections, isEmpty);
        expect(h.store.deviceIds['user-a'], savedDevice);
        expect(h.store.storedSession, isNull);
        expect(h.controller.isConnecting, isFalse);
        expect(h.controller.notice, isNull);
      });
    }

    test('user disconnect during access rotation cancels a manual OpenVPN '
        'renewal and its restart', () async {
      final store = _HeldRenewalSessionStore();
      final h = await _restoredHarness(
        events: [],
        withStore: store,
        prepare: (api, _, tunnel) {
          api.openVpnActivation = _openVpnActivation('device-current');
          tunnel.systemProtection = const SystemVpnProtection(
            alwaysOn: false,
            lockdown: false,
          );
        },
      );
      addTearDown(h.close);
      h.tunnel.emitConnected(VpnProtocol.openVpn);
      await pumpEventQueue();
      expect(h.controller.isConnected, isTrue);
      final renewal = h.controller.renewOpenVpnProfile();
      await pumpEventQueue();
      expect(store.refreshing, isTrue);
      expect(h.controller.canCancelConnectionAttempt, isTrue);
      expect(h.tunnel.disconnectCalls, 0);

      await h.controller.requestUserDisconnect();
      expect(h.tunnel.disconnectByUserCalls, 1);
      expect(h.controller.isIdentityBusy, isFalse);
      store.release.complete();
      await renewal;

      expect(h.controller.token, 'rotated');
      expect(h.controller.tunnelState.phase, VpnRuntimePhase.idle);
      expect(h.controller.notice, isNull);
      expect(h.tunnel.openVpnCsrCalls, isEmpty);
      expect(h.api.renewOpenVpnCalls, 0);
      expect(h.tunnel.openVpnConnections, isEmpty);

      // Only a new explicit command can reconnect the device.
      await h.controller.renewOpenVpnProfile();
      expect(h.api.renewOpenVpnCalls, 1);
      expect(h.tunnel.openVpnConnections.single.renewal, isTrue);
    });

    test('late renewal activation cannot restart after logout', () async {
      final h = await _restoredHarness(events: []);
      addTearDown(h.close);
      final entered = Completer<void>();
      final release = Completer<void>();
      h.api.hooks['renewOpenVpnProfile'] = () async {
        entered.complete();
        await release.future;
      };
      final renewal = h.controller.renewOpenVpnProfile();
      await entered.future;
      await h.controller.signOut();
      release.complete();
      await renewal;
      expect(h.tunnel.openVpnConnections, isEmpty);
      expect(h.controller.notice, isNull);
    });

    for (final user in ['user-a', 'user-b']) {
      for (final unauthorized in [false, true]) {
        test(
          'old result (401=$unauthorized) cannot affect a new session of $user',
          () async {
            final h = await _signedInHarness();
            addTearDown(h.close);
            final entered = Completer<void>();
            final release = Completer<void>();
            h.api.hooks['listDevices'] = () async {
              h.api.hooks.remove('listDevices');
              entered.complete();
              await release.future;
              if (unauthorized) {
                throw const ApiException(
                  statusCode: 401,
                  errorCode: 'unauthorized',
                );
              }
            };
            final oldRefresh = h.controller.refreshDevices();
            await entered.future;
            await h.controller.signOut();
            h.api.loginResult = _session('session-new');
            h.api.profilesByToken['session-new'] = _profile(user);
            expect(
              await h.controller.signIn(
                email: 'new@example.test',
                password: 'fixture',
              ),
              isTrue,
            );
            final currentDevices = h.controller.deviceList;
            h.api.deviceListResult = _devices('obsolete-device');
            release.complete();
            await oldRefresh;
            expect(h.controller.profile?.userId, user);
            expect(h.controller.token, 'session-new');
            expect(h.controller.deviceList, same(currentDevices));
            expect(h.store.clearSessionCalls, 1);
            expect(h.controller.notice, isNull);
          },
        );
      }
    }

    test(
      'stop failure clears the token but blocks login until retry succeeds',
      () async {
        final h = await _signedInHarness();
        addTearDown(h.close);
        h.tunnel.emitConnected(VpnProtocol.openVpn);
        await Future<void>.delayed(Duration.zero);
        h.tunnel.disconnectFailure = const NativeVpnException(
          'openvpn_stop_timeout',
        );
        await h.controller.signOut();
        expect(h.controller.sessionTermination?.tunnelStopped, isFalse);
        expect(h.controller.sessionTermination?.sessionCleared, isTrue);
        expect(h.store.storedSession, isNull);
        expect(
          await h.controller.signIn(
            email: 'new@example.test',
            password: 'fixture',
          ),
          isFalse,
        );
        h.tunnel.disconnectFailure = null;
        await h.controller.retrySessionTermination();
        expect(h.controller.sessionTermination, isNull);
        expect(h.api.logoutTokens, ['session-a']);
      },
    );

    test(
      'storage failure does not prevent native shutdown and can be retried',
      () async {
        final h = await _signedInHarness();
        addTearDown(h.close);
        h.store.failClear = true;
        await h.controller.signOut();
        expect(h.tunnel.disconnectCalls, 1);
        expect(h.controller.sessionTermination?.tunnelStopped, isTrue);
        expect(h.controller.sessionTermination?.sessionCleared, isFalse);
        expect(h.controller.token, isNull);
        h.store.failClear = false;
        await h.controller.retrySessionTermination();
        expect(h.store.storedSession, isNull);
        expect(h.controller.sessionTermination, isNull);
      },
    );

    test('concurrent 401 and logout share one local termination', () async {
      final h = await _signedInHarness();
      addTearDown(h.close);
      h.store.clearEntered = Completer<void>();
      h.store.clearRelease = Completer<void>();
      h.api.listDevicesFailure = const ApiException(
        statusCode: 401,
        errorCode: 'unauthorized',
      );
      final first = h.controller.refreshDevices();
      final second = h.controller.refreshDevices();
      await h.store.clearEntered!.future;
      final logout = h.controller.signOut();
      expect(h.controller.isConnected, isFalse);
      expect(h.store.clearSessionCalls, 1);
      h.store.clearRelease!.complete();
      await Future.wait([first, second, logout]);
      expect(h.store.clearSessionCalls, 1);
      expect(h.api.logoutTokens, isEmpty);
    });

    test(
      'a late login response cannot restore an explicitly ended session',
      () async {
        final h = await _signedInHarness();
        addTearDown(h.close);
        await h.controller.signOut();
        final entered = Completer<void>();
        final release = Completer<void>();
        h.api.hooks['login'] = () async {
          entered.complete();
          await release.future;
        };
        final login = h.controller.signIn(
          email: 'client@example.test',
          password: 'fixture',
        );
        await entered.future;
        await h.controller.signOut();
        release.complete();
        expect(await login, isFalse);
        expect(h.store.storedSession, isNull);
      },
    );

    test('session cleanup drains an already submitted session write', () async {
      final h = await _signedInHarness();
      addTearDown(h.close);
      await h.controller.signOut();
      final entered = Completer<void>();
      final release = Completer<void>();
      h.store.beforeWrite = () async {
        entered.complete();
        await release.future;
      };
      final login = h.controller.signIn(
        email: 'client@example.test',
        password: 'fixture',
      );
      await entered.future;
      final ending = h.controller.signOut();
      release.complete();
      await ending;
      expect(await login, isFalse);
      expect(h.store.storedSession, isNull);
      expect(h.controller.sessionTermination, isNull);
    });

    test(
      'logout cancels migration polling and drops account migration memory',
      () async {
        final h = await _restoredHarness(events: []);
        addTearDown(h.close);
        h.store.migrations['user-a/device-current'] = _locationMigration(
          status: LocationMigrationStatus.blocked,
        );
        await h.controller.initialize();
        final entered = Completer<void>();
        final release = Completer<void>();
        h.api.hooks['getLocationMigration'] = () async {
          entered.complete();
          await release.future;
        };
        final migrating = h.controller.resumeLocationMigration();
        await entered.future;
        await h.controller.signOut();
        release.complete();
        await migrating;
        expect(h.controller.locationMigration, isNull);
        expect(h.tunnel.openVpnConnections, isEmpty);
      },
    );

    test(
      'HTTP 401 without the expected error body still ends the session',
      () async {
        final h = await _signedInHarness();
        addTearDown(h.close);
        h.api.hooks['resendVerification'] = () async {
          throw const ApiException(statusCode: 401, errorCode: 'api_error');
        };
        await h.controller.resendVerification();
        expect(h.tunnel.disconnectCalls, 1);
        expect(h.controller.isSignedIn, isFalse);
      },
    );

    for (final corrupt in [false, true]) {
      test(
        'restored ${corrupt ? "unreadable" : "expired"} session stops an active tunnel',
        () async {
          final h = await _restoredHarness(
            events: [],
            prepare: (api, store, tunnel) {
              store.storedSession = AuthSession(
                accessToken: 'obsolete',
                expiresAt: DateTime.utc(2000),
              );
              if (corrupt) {
                store.readFailure = const NativeVpnException(
                  'secure_storage_corrupt',
                );
              }
              tunnel.state = const VpnRuntimeState(
                phase: VpnRuntimePhase.connected,
                protocol: VpnProtocol.openVpn,
              );
            },
          );
          addTearDown(h.close);
          expect(h.controller.isSignedIn, isFalse);
          expect(h.controller.isInitializing, isFalse);
          expect(h.store.storedSession, isNull);
          expect(h.tunnel.disconnectCalls, 1);
          expect(h.api.logoutTokens, isEmpty);
        },
      );
    }

    for (final boundary in ['me', 'readCurrentDevice', 'readSession']) {
      test(
        'late $boundary restoration cannot replace a newly authenticated account',
        () async {
          final h = await _signedInHarness();
          addTearDown(h.close);
          final entered = Completer<void>();
          final release = Completer<void>();
          final hooks = boundary == 'me' ? h.api.hooks : h.store.hooks;
          hooks[boundary] = () async {
            hooks.remove(boundary);
            entered.complete();
            await release.future;
          };
          final oldRestore = h.controller.initialize();
          await entered.future;
          await h.controller.signOut();
          h.api.loginResult = _session('session-new');
          h.api.profilesByToken['session-new'] = _profile('user-b');
          h.store.deviceIds['user-b'] = 'device-b';
          expect(
            await h.controller.signIn(
              email: 'b@example.test',
              password: 'fixture',
            ),
            isTrue,
          );
          release.complete();
          await oldRestore;
          expect(h.controller.profile?.userId, 'user-b');
          expect(h.controller.currentDeviceId, 'device-b');
          expect(h.controller.token, 'session-new');
          expect(h.store.clearSessionCalls, 1);
        },
      );
    }

    test('late revocation cannot delete identities after logout', () async {
      final h = await _restoredHarness(events: []);
      addTearDown(h.close);
      final entered = Completer<void>();
      final release = Completer<void>();
      h.api.hooks['revokeDevice'] = () async {
        entered.complete();
        await release.future;
      };
      final revoking = h.controller.revokeDevice(h.controller.currentDevice!);
      await entered.future;
      await h.controller.signOut();
      release.complete();
      await revoking;
      expect(h.tunnel.clearedAccountIds, isEmpty);
      expect(h.store.deviceIds['user-a'], 'device-current');
      expect(h.controller.notice, isNull);
    });

    test('old connection finalization leaves a new connection busy', () async {
      final h = await _signedInHarness();
      addTearDown(h.close);
      final entered = Completer<void>();
      final release = Completer<void>();
      h.tunnel.hooks['requestVpnPermission'] = () async {
        h.tunnel.hooks.remove('requestVpnPermission');
        entered.complete();
        await release.future;
      };
      final oldConnect = h.controller.connect();
      await entered.future;
      await h.controller.signOut();
      await h.controller.signIn(email: 'a@example.test', password: 'fixture');
      final newEntered = Completer<void>();
      final newRelease = Completer<void>();
      h.api.hooks['registerDevice'] = () async {
        newEntered.complete();
        await newRelease.future;
      };
      final newConnect = h.controller.connect();
      await newEntered.future;
      release.complete();
      await oldConnect;
      expect(h.controller.isConnecting, isTrue);
      newRelease.complete();
      await newConnect;
      expect(h.tunnel.wireGuardConnections, hasLength(1));
    });

    test(
      'migration delay is cancellable without making another HTTP request',
      () async {
        final entered = Completer<void>();
        final delay = Completer<void>();
        final h = await _restoredHarness(
          events: [],
          migrationDelay: (_) {
            entered.complete();
            return delay.future;
          },
        );
        addTearDown(h.close);
        h.store.migrations['user-a/device-current'] = _locationMigration(
          status: LocationMigrationStatus.blocked,
        );
        await h.controller.initialize();
        h.api.migrationPollResults.add(
          _locationMigration(status: LocationMigrationStatus.draining),
        );
        final migrating = h.controller.resumeLocationMigration();
        await entered.future;
        final polls = h.api.migrationPollCalls.length;
        await h.controller.signOut();
        await migrating.timeout(const Duration(seconds: 1));
        expect(h.api.migrationPollCalls, hasLength(polls));
        expect(h.controller.locationMigration, isNull);
        delay.complete();
      },
    );

    test('a stalled remote logout does not hold local termination', () async {
      final h = await _signedInHarness();
      addTearDown(h.close);
      final remote = Completer<void>();
      h.api.hooks['logout'] = () => remote.future;
      await h.controller.signOut().timeout(const Duration(seconds: 1));
      expect(h.store.storedSession, isNull);
      expect(h.controller.sessionTermination, isNull);
      expect(h.api.logoutTokens, ['session-a']);
      remote.completeError(
        const ApiException(statusCode: 503, errorCode: 'unavailable'),
      );
      await Future<void>.delayed(Duration.zero);
      expect(h.controller.notice, isNull);
    });
  });

  group('VpnAppController account scope', () {
    test(
      'restaure uniquement l appareil du compte de la session active',
      () async {
        final List<String> events = <String>[];
        final _FakeApi api = _FakeApi(events: events)
          ..profilesByToken['token-b'] = _profile('user-b')
          ..deviceListResult = _devices('device-b');
        final _FakeSessionStore store = _FakeSessionStore(events: events)
          ..storedSession = _session('token-b')
          ..deviceIds['user-a'] = 'device-a'
          ..deviceIds['user-b'] = 'device-b';
        final _FakePreferences preferences = _FakePreferences();
        final _FakeTunnel tunnel = _FakeTunnel(events: events);
        final VpnAppController controller = _controller(
          api: api,
          store: store,
          preferences: preferences,
          tunnel: tunnel,
        );
        addTearDown(() async {
          controller.dispose();
          await tunnel.close();
        });

        await controller.initialize();

        expect(controller.isSignedIn, isTrue);
        expect(controller.token, 'token-b');
        expect(controller.profile?.userId, 'user-b');
        expect(controller.currentDeviceId, 'device-b');
        expect(controller.currentDevice?.deviceId, 'device-b');
        expect(store.readDeviceUsers, <String>['user-b']);
        expect(store.sessionWriteUsers, <String?>['user-b']);
        expect(api.meTokens, <String>['token-b']);
        expect(store.clearSessionCalls, 0);
      },
    );

    test('efface une session expirée sans restaurer un autre compte', () async {
      final _FakeApi api = _FakeApi();
      final _FakeSessionStore store = _FakeSessionStore()
        ..storedSession = AuthSession(
          accessToken: 'expired-token',
          expiresAt: DateTime.utc(2020, 1, 1),
        )
        ..deviceIds['user-a'] = 'device-a';
      final _FakeTunnel tunnel = _FakeTunnel();
      final VpnAppController controller = _controller(
        api: api,
        store: store,
        preferences: _FakePreferences(),
        tunnel: tunnel,
      );
      addTearDown(() async {
        controller.dispose();
        await tunnel.close();
      });

      await controller.initialize();

      expect(controller.isSignedIn, isFalse);
      expect(controller.currentDeviceId, isNull);
      expect(store.clearSessionCalls, 1);
      expect(api.meTokens, isEmpty);
      expect(store.readDeviceUsers, isEmpty);
    });
  });

  group('VpnAppController protocol hand-off', () {
    test(
      'sélectionne WireGuard et remet toute la configuration au tunnel natif',
      () async {
        final _SignedInHarness harness = await _signedInHarness();
        addTearDown(harness.close);

        await harness.controller.connect();

        expect(harness.api.registerDeviceCalls, hasLength(1));
        final _RegisterDeviceCall enrollment =
            harness.api.registerDeviceCalls.single;
        expect(enrollment.token, 'session-a');
        expect(enrollment.name, 'FuzeVPN — Android');
        expect(enrollment.publicKey, 'wireguard-public-key-only');
        expect(enrollment.locationId, _frankfurt.id);
        expect(harness.tunnel.wireGuardConnections, hasLength(1));
        final _WireGuardConnection connection =
            harness.tunnel.wireGuardConnections.single;
        expect(connection.accountId, 'user-a');
        expect(connection.configuration.deviceId, 'device-android');
        expect(connection.configuration.address, '10.10.0.2/32');
        expect(connection.configuration.dns, <String>['1.1.1.1', '1.0.0.1']);
        expect(
          connection.configuration.serverPublicKey,
          'server-public-key-only',
        );
        expect(connection.configuration.endpoint, '198.51.100.10:51820');
        expect(connection.configuration.allowedIps, <String>['0.0.0.0/0']);
        expect(harness.tunnel.openVpnConnections, isEmpty);
        expect(harness.store.deviceIds['user-a'], 'device-android');
        expect(harness.store.sessionWriteUsers, <String?>[null, 'user-a']);
      },
    );

    test(
      'sélectionne OpenVPN et transmet le CSR et l activation au tunnel natif',
      () async {
        final _SignedInHarness harness = await _signedInHarness();
        addTearDown(harness.close);

        await harness.controller.selectProtocol(VpnProtocol.openVpn);
        await harness.controller.connect();

        expect(harness.tunnel.wireGuardConnections, isEmpty);
        expect(harness.api.registerDeviceCalls, hasLength(1));
        expect(
          harness.api.registerDeviceCalls.single.locationId,
          _frankfurt.id,
        );
        expect(harness.tunnel.openVpnCsrCalls, hasLength(1));
        final _OpenVpnCsrCall csrCall = harness.tunnel.openVpnCsrCalls.single;
        expect(csrCall.accountId, 'user-a');
        expect(csrCall.deviceId, 'device-android');
        expect(csrCall.renewal, isFalse);
        expect(harness.api.createOpenVpnCalls, hasLength(1));
        final _OpenVpnProfileCall profileCall =
            harness.api.createOpenVpnCalls.single;
        expect(profileCall.token, 'session-a');
        expect(profileCall.deviceId, 'device-android');
        expect(profileCall.csrPem, 'public-p256-csr-only');
        expect(harness.tunnel.openVpnConnections, hasLength(1));
        final _OpenVpnConnection connection =
            harness.tunnel.openVpnConnections.single;
        expect(connection.accountId, 'user-a');
        expect(connection.activation.deviceId, 'device-android');
        expect(connection.activation.endpoint, '198.51.100.10');
        expect(connection.activation.address, '10.20.0.2/32');
        expect(
          connection.activation.serverName,
          'frankfurt-01.openvpn.fuzevpn.internal',
        );
        expect(connection.activation.remoteCertTlsServer, isTrue);
        expect(connection.activation.ciphers, <String>[
          'AES-256-GCM',
          'CHACHA20-POLY1305',
        ]);
      },
    );

    test(
      'renouvelle directement un certificat OpenVPN expiré sans appeler create',
      () async {
        final _SignedInHarness harness = await _signedInHarness();
        addTearDown(harness.close);
        harness.tunnel.openVpnCertificateStatus = OpenVpnCertificateStatus(
          phase: OpenVpnCertificatePhase.expired,
          notAfter: DateTime.utc(2026, 8, 1),
          renewalPending: false,
        );

        await harness.controller.selectProtocol(VpnProtocol.openVpn);
        await harness.controller.connect();

        expect(harness.api.createOpenVpnCalls, isEmpty);
        expect(harness.api.renewOpenVpnCalls, 1);
        expect(harness.tunnel.openVpnCsrCalls, hasLength(1));
        expect(harness.tunnel.openVpnCsrCalls.single.renewal, isTrue);
        expect(harness.tunnel.openVpnConnections, hasLength(1));
        expect(harness.tunnel.openVpnConnections.single.renewal, isTrue);
      },
    );

    test(
      'reprend une transaction de renouvellement avec le CSR déjà préparé',
      () async {
        final _SignedInHarness harness = await _signedInHarness();
        addTearDown(harness.close);
        harness.tunnel.openVpnCertificateStatus = OpenVpnCertificateStatus(
          phase: OpenVpnCertificatePhase.valid,
          notAfter: DateTime.utc(2027, 1, 1),
          renewalPending: true,
        );

        await harness.controller.selectProtocol(VpnProtocol.openVpn);
        await harness.controller.connect();

        expect(harness.api.createOpenVpnCalls, isEmpty);
        expect(harness.api.renewOpenVpnCalls, 1);
        expect(harness.tunnel.openVpnCsrCalls.single.renewal, isTrue);
        expect(harness.tunnel.openVpnConnections.single.renewal, isTrue);
      },
    );

    test(
      'refuse de démarrer sans actualiser les appareils avant la connexion',
      () async {
        final _SignedInHarness harness = await _signedInHarness();
        addTearDown(harness.close);
        final int deviceReadsBeforeConnect =
            harness.api.listDeviceTokens.length;
        harness.api.listDevicesFailure = const ApiNetworkException(
          code: 'network_timeout',
        );

        await harness.controller.connect();

        expect(harness.tunnel.wireGuardConnections, isEmpty);
        expect(
          harness.api.listDeviceTokens,
          hasLength(deviceReadsBeforeConnect + 1),
        );
        expect(harness.controller.isConnecting, isFalse);
        expect(harness.controller.notice?.titleKey, 'notice.api.title');
        expect(
          harness.controller.notice?.arguments['code'],
          'network_unavailable',
        );
      },
    );

    test(
      'affiche la cause native OpenVPN au lieu d une erreur générique',
      () async {
        final _SignedInHarness harness = await _signedInHarness();
        addTearDown(harness.close);
        harness.tunnel.openVpnFailure = const NativeVpnException(
          'tls_handshake_failed',
        );

        await harness.controller.selectProtocol(VpnProtocol.openVpn);
        await harness.controller.connect();

        expect(
          harness.controller.tunnelState.messageCode,
          'tls_handshake_failed',
        );
        expect(harness.controller.notice?.titleKey, 'notice.native.title');
        expect(
          harness.controller.notice?.arguments['code'],
          'tls_handshake_failed',
        );
        expect(
          harness.controller.notice?.diagnosticCode,
          'OVPN-TLS · tls_handshake_failed',
        );
      },
    );

    // The error state of a failed start keeps the protection Android last
    // reported: under lockdown, the status does not claim unprotected traffic.
    test('a failed start keeps the last known Android protection', () async {
      final _SignedInHarness harness = await _signedInHarness();
      addTearDown(harness.close);
      harness.tunnel.emitState(
        const VpnRuntimeState(
          phase: VpnRuntimePhase.idle,
          systemProtection: SystemVpnProtection(alwaysOn: true, lockdown: true),
        ),
      );
      await pumpEventQueue();
      harness.tunnel.openVpnFailure = const NativeVpnException(
        'tls_handshake_failed',
      );

      await harness.controller.selectProtocol(VpnProtocol.openVpn);
      await harness.controller.connect();

      expect(harness.controller.tunnelState.phase, VpnRuntimePhase.error);
      expect(harness.controller.tunnelState.systemProtection.lockdown, isTrue);
    });

    test(
      'conserve la cause native et le protocole lors d un echec d arret',
      () async {
        final _SignedInHarness harness = await _signedInHarness();
        addTearDown(harness.close);
        harness.tunnel.emitConnected(VpnProtocol.wireGuard);
        await Future<void>.delayed(Duration.zero);
        harness.tunnel.disconnectFailure = const NativeVpnException(
          'wireguard_stop_timeout',
        );

        await harness.controller.disconnect();

        expect(
          harness.controller.tunnelState.messageCode,
          'wireguard_stop_timeout',
        );
        expect(harness.controller.notice?.titleKey, 'notice.native.title');
        expect(
          harness.controller.notice?.arguments['code'],
          'wireguard_stop_timeout',
        );
        expect(
          harness.controller.notice?.diagnosticCode,
          'WG-STOP · wireguard_stop_timeout',
        );
      },
    );

    test(
      'remplace automatiquement une identité révoquée sans afficher d erreur',
      () async {
        final _SignedInHarness harness = await _signedInHarness();
        addTearDown(harness.close);
        harness.api.registerDeviceFailures.add(
          const ApiException(
            statusCode: 409,
            errorCode: 'device_identity_revoked',
          ),
        );

        await harness.controller.connect();

        expect(harness.api.registerDeviceCalls, hasLength(2));
        expect(
          harness.api.registerDeviceCalls.map((call) => call.publicKey),
          <String>[
            'wireguard-public-key-only',
            'replacement-wireguard-public-key-only',
          ],
        );
        expect(harness.tunnel.clearedAccountIds, <String>['user-a']);
        expect(harness.store.clearedDeviceUsers, <String>['user-a']);
        expect(harness.tunnel.wireGuardConnections, hasLength(1));
        expect(harness.controller.notice, isNull);
        expect(harness.controller.currentDeviceId, 'device-android');
      },
    );

    test(
      'explique la limite après suppression automatique de l identité révoquée',
      () async {
        final _SignedInHarness harness = await _signedInHarness();
        addTearDown(harness.close);
        harness.api.registerDeviceFailures.addAll(<ApiFailure>[
          const ApiException(
            statusCode: 409,
            errorCode: 'device_identity_revoked',
          ),
          const ApiException(statusCode: 409, errorCode: 'device_limit'),
        ]);

        await harness.controller.connect();

        expect(harness.api.registerDeviceCalls, hasLength(2));
        expect(harness.tunnel.clearedAccountIds, <String>['user-a']);
        expect(harness.store.clearedDeviceUsers, <String>['user-a']);
        expect(harness.tunnel.wireGuardConnections, isEmpty);
        expect(harness.controller.currentDeviceId, isNull);
        expect(harness.controller.notice?.titleKey, 'notice.controller.title');
        expect(
          harness.controller.notice?.arguments['code'],
          'revoked_identity_device_limit',
        );
      },
    );

    test(
      'autorise WireGuard à se reconnecter après un arrêt confirmé',
      () async {
        final _SignedInHarness harness = await _signedInHarness();
        addTearDown(harness.close);

        await harness.controller.connect();
        harness.tunnel.emitConnected(VpnProtocol.wireGuard);
        await Future<void>.delayed(Duration.zero);
        await harness.controller.disconnect();
        await harness.controller.connect();

        expect(harness.tunnel.disconnectCalls, 1);
        expect(harness.tunnel.wireGuardConnections, hasLength(2));
        expect(harness.controller.notice, isNull);
      },
    );

    test('autorise OpenVPN à se reconnecter après un arrêt confirmé', () async {
      final _SignedInHarness harness = await _signedInHarness();
      addTearDown(harness.close);

      await harness.controller.selectProtocol(VpnProtocol.openVpn);
      await harness.controller.connect();
      harness.tunnel.emitConnected(VpnProtocol.openVpn);
      await Future<void>.delayed(Duration.zero);
      await harness.controller.disconnect();
      await harness.controller.connect();

      expect(harness.tunnel.disconnectCalls, 1);
      expect(harness.tunnel.openVpnConnections, hasLength(2));
      expect(harness.controller.notice, isNull);
    });
  });

  group('VpnAppController location migrations', () {
    test('même emplacement : ne lance aucune migration', () async {
      final _RestoredHarness harness = await _restoredHarness(
        events: <String>[],
      );
      addTearDown(harness.close);
      harness.api.deviceConfiguration = _wireGuardConfigurationFor(
        'device-current',
      );

      await harness.controller.connect();

      expect(harness.api.startMigrationCalls, isEmpty);
      expect(harness.api.migrationPollCalls, isEmpty);
      expect(harness.tunnel.wireGuardConnections, hasLength(1));
    });

    test(
      'déplace WireGuard directement sans migration après arrêt confirmé',
      () async {
        final List<String> events = <String>[];
        final _FakeApi api = _FakeApi(events: events)
          ..profilesByToken['session-a'] = _profile('user-a')
          ..locationsResult = const <Location>[_frankfurt, _frankfurt02]
          ..deviceListResult = _devices('device-current')
          ..deviceConfiguration = _wireGuardConfigurationFor('device-current')
          ..migrationStartResult = _locationMigration(
            deviceId: 'device-current',
            targetLocationId: _frankfurt02.id,
            status: LocationMigrationStatus.draining,
          )
          ..migrationPollResults.add(
            _locationMigration(
              deviceId: 'device-current',
              targetLocationId: _frankfurt02.id,
              status: LocationMigrationStatus.ready,
            ),
          );
        final _FakeSessionStore store = _FakeSessionStore()
          ..storedSession = _session('session-a')
          ..deviceIds['user-a'] = 'device-current';
        final _FakeTunnel tunnel = _FakeTunnel(events: events)
          ..state = const VpnRuntimeState(
            phase: VpnRuntimePhase.connected,
            protocol: VpnProtocol.wireGuard,
          );
        final VpnAppController controller = _controller(
          api: api,
          store: store,
          preferences: _FakePreferences(),
          tunnel: tunnel,
          migrationDelay: (_) => Future<void>.value(),
        );
        addTearDown(() async {
          controller.dispose();
          await tunnel.close();
        });
        await controller.initialize();
        controller.tunnelState = tunnel.state;
        events.clear();
        api.listDeviceResults.add(_devices('device-current'));
        await controller.selectLocation(_frankfurt02);

        await controller.connect();

        expect(tunnel.disconnectCalls, 1);
        expect(events, <String>['tunnel.disconnect']);
        expect(api.startMigrationCalls, isEmpty);
        expect(api.migrationPollCalls, isEmpty);
        expect(api.registerDeviceCalls.single.locationId, _frankfurt02.id);
        expect(api.revokeDeviceIds, isEmpty);
        expect(tunnel.clearedAccountIds, isEmpty);
        expect(
          tunnel.wireGuardConnections.single.configuration.deviceId,
          'device-current',
        );
        expect(controller.currentDeviceId, 'device-current');
        expect(controller.locationMigration, isNull);
      },
    );

    test(
      'préserve CSR, certificat et appareil lors d une migration OpenVPN',
      () async {
        final _FakeApi api = _FakeApi()
          ..profilesByToken['session-a'] = _profile('user-a')
          ..locationsResult = const <Location>[_frankfurt, _frankfurt02]
          ..deviceListResult = _devices('device-current')
          ..deviceConfiguration = _wireGuardConfigurationFor('device-current')
          ..openVpnActivation = _openVpnActivation('device-current')
          ..migrationStartResult = _locationMigration(
            deviceId: 'device-current',
            targetLocationId: _frankfurt02.id,
            status: LocationMigrationStatus.ready,
          );
        final _FakeSessionStore store = _FakeSessionStore()
          ..storedSession = _session('session-a')
          ..deviceIds['user-a'] = 'device-current';
        final _FakeTunnel tunnel = _FakeTunnel();
        final VpnAppController controller = _controller(
          api: api,
          store: store,
          preferences: _FakePreferences(),
          tunnel: tunnel,
          migrationDelay: (_) => Future<void>.value(),
        );
        addTearDown(() async {
          controller.dispose();
          await tunnel.close();
        });
        await controller.initialize();
        api.listDeviceResults.addAll(<DeviceList>[
          _devices('device-current'),
          _devices('device-current', location: _frankfurt02),
        ]);
        await controller.selectLocation(_frankfurt02);
        await controller.selectProtocol(VpnProtocol.openVpn);

        await controller.connect();

        expect(tunnel.openVpnCsrCalls.single.deviceId, 'device-current');
        expect(tunnel.openVpnCsrCalls.single.renewal, isFalse);
        expect(api.createOpenVpnCalls.single.deviceId, 'device-current');
        expect(api.renewOpenVpnCalls, 0);
        expect(
          tunnel.openVpnConnections.single.preserveExistingCertificate,
          isTrue,
        );
        expect(
          tunnel.openVpnConnections.single.activation.certificatePem,
          'certificate-response-only',
        );
        expect(api.revokeDeviceIds, isEmpty);
        expect(tunnel.clearedAccountIds, isEmpty);
      },
    );

    test(
      'sans délai du serveur, la migration est revérifiée après 0,5 s, 1 s puis 2 s',
      () async {
        final List<Duration> waits = <Duration>[];
        final _FakeApi api = _FakeApi()
          ..profilesByToken['session-a'] = _profile('user-a')
          ..locationsResult = const <Location>[_frankfurt, _frankfurt02]
          ..deviceListResult = _devices('device-current')
          ..deviceConfiguration = _wireGuardConfigurationFor('device-current')
          ..openVpnActivation = _openVpnActivation('device-current')
          ..migrationStartResult = _locationMigration(
            status: LocationMigrationStatus.draining,
          );
        api.migrationPollResults.addAll(<DeviceLocationMigration>[
          _locationMigration(status: LocationMigrationStatus.draining),
          _locationMigration(status: LocationMigrationStatus.draining),
          // A server hint always wins.
          _locationMigration(
            status: LocationMigrationStatus.activating,
            retryAfterSeconds: 3,
          ),
          _locationMigration(status: LocationMigrationStatus.ready),
        ]);
        final _FakeSessionStore store = _FakeSessionStore()
          ..storedSession = _session('session-a')
          ..deviceIds['user-a'] = 'device-current';
        final _FakeTunnel tunnel = _FakeTunnel();
        final VpnAppController controller = _controller(
          api: api,
          store: store,
          preferences: _FakePreferences(),
          tunnel: tunnel,
          migrationDelay: (Duration wait) async => waits.add(wait),
        );
        addTearDown(() async {
          controller.dispose();
          await tunnel.close();
        });
        await controller.initialize();
        api.listDeviceResults.addAll(<DeviceList>[
          _devices('device-current'),
          _devices('device-current', location: _frankfurt02),
        ]);
        await controller.selectLocation(_frankfurt02);
        await controller.selectProtocol(VpnProtocol.openVpn);

        await controller.connect();

        expect(waits, const <Duration>[
          Duration(milliseconds: 500),
          Duration(seconds: 1),
          Duration(seconds: 2),
          Duration(seconds: 3),
        ]);
        expect(api.migrationPollCalls, hasLength(4));
        expect(tunnel.openVpnConnections, hasLength(1));
        expect(controller.locationMigration, isNull);
      },
    );

    test('conserve la migration bloquée, sans boucle ni révocation', () async {
      final _RestoredHarness harness = await _restoredHarness(
        events: <String>[],
      );
      addTearDown(harness.close);
      harness.api.locationsResult = const <Location>[_frankfurt, _frankfurt02];
      await harness.controller.refreshLocations();
      harness.api.deviceConfiguration = _wireGuardConfigurationFor(
        'device-current',
      );
      harness.api.migrationStartResult = _locationMigration(
        deviceId: 'device-current',
        targetLocationId: _frankfurt02.id,
        status: LocationMigrationStatus.blocked,
      );
      await harness.controller.selectLocation(_frankfurt02);
      await harness.controller.selectProtocol(VpnProtocol.openVpn);

      await harness.controller.connect();

      expect(harness.api.migrationPollCalls, isEmpty);
      expect(harness.api.revokeDeviceIds, isEmpty);
      expect(harness.tunnel.wireGuardConnections, isEmpty);
      expect(
        harness.controller.locationMigration?.status,
        LocationMigrationStatus.blocked,
      );
      expect(harness.controller.notice?.titleKey, 'notice.controller.title');
      expect(
        harness.controller.notice?.arguments['code'],
        'location_migration_blocked',
      );
    });

    test('a confirmed ready migration releases both selectors on restart '
        'even when the saved protocol is no longer offered', () async {
      const destination = Location(
        id: 'frankfurt-02',
        city: 'Frankfurt',
        countryCode: 'DE',
        displayName: 'Frankfurt 2',
        supportedProtocols: <VpnProtocol>{VpnProtocol.wireGuard},
      );
      final h = await _restoredHarness(
        events: [],
        preferences: _FakePreferences()
          ..selectedLocation = destination.id
          ..selectedProtocol = VpnProtocol.openVpn.apiValue,
        prepare: (api, store, tunnel) {
          api.locationsResult = const [_frankfurt, destination];
          api.deviceListResult = _devices(
            'device-current',
            location: destination,
          );
          store.migrations['user-a/device-current'] = _locationMigration(
            status: LocationMigrationStatus.ready,
          );
        },
      );
      addTearDown(h.close);
      expect(h.controller.selectedLocation?.id, destination.id);
      expect(h.controller.currentDevice?.location?.id, destination.id);
      expect(h.controller.locationMigration, isNull);
      expect(h.store.migrations, isEmpty);
      expect(h.controller.selectedProtocol, VpnProtocol.openVpn);
      await h.controller.connect();
      expect(
        h.controller.notice?.arguments['code'],
        'protocol_unavailable_at_location',
      );
      expect(h.controller.canSelectProtocol, isTrue);
      expect(h.controller.canChangeLocation, isTrue);
      await h.controller.selectProtocol(VpnProtocol.wireGuard);
      expect(h.controller.selectedProtocol, VpnProtocol.wireGuard);
      expect(h.api.listDeviceTokens, hasLength(1));
      expect(h.api.startMigrationCalls, isEmpty);
      expect(h.api.migrationPollCalls, isEmpty);
      expect(h.api.registerDeviceCalls, isEmpty);
      expect(h.tunnel.openVpnConnections, isEmpty);
      expect(h.tunnel.wireGuardConnections, isEmpty);
    });

    for (final failure in ['list', 'other device', 'clear']) {
      test('ready migration after a failed $failure check stays retryable '
          'without disconnecting a running tunnel', () async {
        final h = await _restoredHarness(
          events: [],
          prepare: (api, store, tunnel) {
            tunnel.state = const VpnRuntimeState(
              phase: VpnRuntimePhase.connected,
              protocol: VpnProtocol.wireGuard,
            );
            store.migrations['user-a/device-current'] = _locationMigration(
              status: LocationMigrationStatus.ready,
            );
            api.deviceListResult = _devices(
              failure == 'other device' ? 'device-other' : 'device-current',
              location: _frankfurt02,
            );
            if (failure == 'list') {
              api.listDevicesFailure = const ApiNetworkException();
            } else if (failure == 'clear') {
              store.hooks['clearLocationMigration'] = () async {
                throw const NativeVpnException('secure_storage_write_failed');
              };
            }
          },
        );
        addTearDown(h.close);
        expect(h.controller.isSignedIn, isTrue);
        expect(h.controller.isLocationMigrationLocked, isTrue);
        expect(h.store.migrations, hasLength(1));
        expect(h.store.clearedMigrations, isEmpty);
        expect(h.api.listDeviceTokens, hasLength(1));
        h.store.hooks.remove('clearLocationMigration');
        h.api.listDevicesFailure = null;
        h.api.deviceListResult = _devices(
          'device-current',
          location: _frankfurt02,
        );
        await h.controller.resumeLocationMigration();
        expect(h.controller.isLocationMigrationLocked, isFalse);
        expect(h.store.migrations, isEmpty);
        expect(h.api.listDeviceTokens, hasLength(2));
        expect(h.api.migrationPollCalls, isEmpty);
        expect(h.api.startMigrationCalls, isEmpty);
        expect(h.tunnel.disconnectCalls, 0);
        expect(h.controller.isConnected, isTrue);
      });
    }

    test('reprend une migration mémorisée après redémarrage', () async {
      final _FakeApi api = _FakeApi()
        ..profilesByToken['session-a'] = _profile('user-a')
        ..listDeviceResults.addAll(<DeviceList>[
          _devices('device-current'),
          _devices('device-current', location: _frankfurt02),
        ])
        ..migrationPollResults.add(
          _locationMigration(
            deviceId: 'device-current',
            targetLocationId: _frankfurt02.id,
            status: LocationMigrationStatus.ready,
          ),
        );
      final _FakeSessionStore store = _FakeSessionStore()
        ..storedSession = _session('session-a')
        ..deviceIds['user-a'] = 'device-current'
        ..migrations['user-a/device-current'] = _locationMigration(
          deviceId: 'device-current',
          targetLocationId: _frankfurt02.id,
          status: LocationMigrationStatus.activating,
          retryAfterSeconds: 0,
        );
      final _FakeTunnel tunnel = _FakeTunnel();
      final VpnAppController controller = _controller(
        api: api,
        store: store,
        preferences: _FakePreferences(),
        tunnel: tunnel,
        migrationDelay: (_) => Future<void>.value(),
      );
      addTearDown(() async {
        controller.dispose();
        await tunnel.close();
      });

      await controller.initialize();
      await Future<void>.delayed(Duration.zero);

      expect(api.migrationPollCalls, hasLength(1));
      expect(controller.currentDevice?.location?.id, _frankfurt02.id);
      expect(controller.locationMigration, isNull);
      expect(store.migrations, isEmpty);
      expect(tunnel.wireGuardConnections, isEmpty);
    });

    // Un tunnel qui tourne au redémarrage (la tuile, par exemple, rejoue le
    // dernier profil prouvé sans lire la migration) : le suivi lancé de
    // lui-même ne le coupe jamais. La carte et « Reprendre » restent ; ce
    // bouton l arrête. Une erreur sans tunnel restant est suivie, même avec
    // le service VPN de l app gardé sans tunnel ; celle d OpenVPN passe
    // d abord par l arrêt A09-01, qui ne coupe rien.
    for (final (String name, VpnRuntimeState running, bool followed, int stops)
        in const <(String, VpnRuntimeState, bool, int)>[
          (
            'OpenVPN connecté',
            VpnRuntimeState(
              phase: VpnRuntimePhase.connected,
              protocol: VpnProtocol.openVpn,
            ),
            false,
            0,
          ),
          (
            'WireGuard en connexion',
            VpnRuntimeState(
              phase: VpnRuntimePhase.connecting,
              protocol: VpnProtocol.wireGuard,
            ),
            false,
            0,
          ),
          (
            'moteur OpenVPN retenu en erreur',
            VpnRuntimeState(
              phase: VpnRuntimePhase.error,
              protocol: VpnProtocol.openVpn,
              messageCode: 'openvpn_stop_timeout',
            ),
            false,
            0,
          ),
          (
            'erreur WireGuard sans tunnel',
            VpnRuntimeState(
              phase: VpnRuntimePhase.error,
              protocol: VpnProtocol.wireGuard,
              messageCode: 'wireguard_identity_invalid',
              noTunnelLeft: true,
            ),
            true,
            0,
          ),
          (
            'erreur OpenVPN sans tunnel',
            VpnRuntimeState(
              phase: VpnRuntimePhase.error,
              protocol: VpnProtocol.openVpn,
              messageCode: 'openvpn_auth_failed',
              noTunnelLeft: true,
            ),
            true,
            1,
          ),
          // VM campaign of 11/12/2026: the tile replayed the old OpenVPN
          // profile, the server refused it, and native code kept its VPN
          // host without a tunnel (Android 10+). Nothing runs: followed.
          (
            'erreur OpenVPN sans tunnel, service VPN gardé',
            VpnRuntimeState(
              phase: VpnRuntimePhase.error,
              protocol: VpnProtocol.openVpn,
              messageCode: 'openvpn_auth_failed',
              noTunnelLeft: true,
              hostWithoutTunnel: true,
            ),
            true,
            1,
          ),
          (
            'erreur WireGuard sans tunnel, service VPN gardé',
            VpnRuntimeState(
              phase: VpnRuntimePhase.error,
              protocol: VpnProtocol.wireGuard,
              messageCode: 'wireguard_identity_invalid',
              noTunnelLeft: true,
              hostWithoutTunnel: true,
            ),
            true,
            0,
          ),
        ]) {
      test('au redémarrage, une migration en attente et un tunnel $name : '
          '${followed ? 'suivie' : 'carte et reprise, sans arrêt'}', () async {
        final _RestoredHarness h = await _restoredHarness(
          events: <String>[],
          migrationDelay: (_) => Future<void>.value(),
          prepare: (api, store, tunnel) {
            tunnel.state = running;
            store.migrations['user-a/device-current'] = _locationMigration(
              status: LocationMigrationStatus.draining,
            );
            api.listDeviceResults.add(_devices('device-current'));
            api.deviceListResult = _devices(
              'device-current',
              location: _frankfurt02,
            );
            api.migrationPollResults.add(
              _locationMigration(status: LocationMigrationStatus.ready),
            );
          },
        );
        addTearDown(h.close);
        await Future<void>.delayed(Duration.zero);

        expect(h.tunnel.disconnectCalls, stops);
        expect(h.controller.isConnecting, isFalse);
        if (followed) {
          expect(h.api.migrationPollCalls, hasLength(1));
          expect(h.controller.locationMigration, isNull);
          expect(h.store.migrations, isEmpty);
          // Nothing connects afterwards. Only the A09-01 stop turns the error
          // into idle; without that stop, the error stays shown.
          expect(
            h.controller.tunnelState.phase,
            stops == 0 ? running.phase : VpnRuntimePhase.idle,
          );
          expect(h.tunnel.openVpnConnections, isEmpty);
          expect(h.tunnel.wireGuardConnections, isEmpty);
          return;
        }
        expect(h.api.migrationPollCalls, isEmpty);
        expect(h.controller.tunnelState.phase, running.phase);
        expect(
          h.controller.locationMigration?.status,
          LocationMigrationStatus.draining,
        );
        expect(h.controller.showsLocationChangeProgress, isTrue);
        expect(h.store.migrations['user-a/device-current'], isNotNull);

        // « Reprendre » : l arrêt devient une action explicite.
        await h.controller.resumeLocationMigration();
        expect(h.tunnel.disconnectCalls, 1);
        expect(h.api.migrationPollCalls, hasLength(1));
        expect(h.controller.locationMigration, isNull);
        expect(h.store.migrations, isEmpty);
        expect(h.controller.tunnelState.phase, VpnRuntimePhase.idle);
        expect(h.tunnel.openVpnConnections, isEmpty);
        expect(h.tunnel.wireGuardConnections, isEmpty);
      });
    }

    test('iOS keeps a pending migration on hold until WireGuard stops', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final h = await _heldMigrationHarness(
        VpnRuntimeState.fromWire(const {
          'status': 'error',
          'protocol': 'wireguard',
          'message_code': 'wireguard_stop_timeout',
          'location_id': 'test-location',
        }),
      );
      await h.controller.resumeLocationMigration();
      expect(h.tunnel.disconnectCalls, 0);
      expect(h.api.migrationPollCalls, isEmpty);
      expect(h.controller.isLocationMigrationPending, isTrue);

      await h.controller.requestUserDisconnect();
      await pumpEventQueue();
      expect(h.tunnel.disconnectCalls, 1);
      _expectHeldMigrationFollowed(h);
    });

    // A tunnel the restoration found running held the follow (B1). Once it
    // no longer runs (the tile's attempt failed, or a stop made outside the
    // app ended it), the follow starts by itself, once, and connects
    // nothing: the main button no longer stays inert behind the migration.
    for (final (
          String name,
          VpnRuntimeState running,
          VpnRuntimeState ended,
          int stops,
        )
        in const <(String, VpnRuntimeState, VpnRuntimeState, int)>[
          (
            'OpenVPN en connexion puis refusé, service VPN gardé',
            VpnRuntimeState(
              phase: VpnRuntimePhase.connecting,
              protocol: VpnProtocol.openVpn,
            ),
            VpnRuntimeState(
              phase: VpnRuntimePhase.error,
              protocol: VpnProtocol.openVpn,
              messageCode: 'openvpn_auth_failed',
              noTunnelLeft: true,
              hostWithoutTunnel: true,
            ),
            1,
          ),
          (
            'OpenVPN connecté puis arrêté hors de l app',
            VpnRuntimeState(
              phase: VpnRuntimePhase.connected,
              protocol: VpnProtocol.openVpn,
            ),
            VpnRuntimeState(phase: VpnRuntimePhase.idle),
            0,
          ),
          (
            'WireGuard en connexion puis en échec',
            VpnRuntimeState(
              phase: VpnRuntimePhase.connecting,
              protocol: VpnProtocol.wireGuard,
            ),
            VpnRuntimeState(
              phase: VpnRuntimePhase.error,
              protocol: VpnProtocol.wireGuard,
              messageCode: 'wireguard_identity_invalid',
              noTunnelLeft: true,
            ),
            0,
          ),
        ]) {
      test('au redémarrage, une migration retenue par un tunnel $name : '
          'suivie une fois, sans connexion', () async {
        final _RestoredHarness h = await _heldMigrationHarness(running);
        h.tunnel.emitState(ended);
        await pumpEventQueue();
        // Only the OpenVPN error's own stop (A09-01), which cuts nothing.
        expect(h.tunnel.disconnectCalls, stops);
        _expectHeldMigrationFollowed(h);

        // A completed migration is not followed again.
        h.tunnel.emitState(const VpnRuntimeState(phase: VpnRuntimePhase.idle));
        await pumpEventQueue();
        expect(h.tunnel.disconnectCalls, stops);
        expect(h.api.migrationPollCalls, hasLength(1));
      });
    }

    test('au redémarrage, un tunnel qui passe de la connexion à connecté '
        'garde la migration retenue jusqu à son arrêt', () async {
      final _RestoredHarness h = await _heldMigrationHarness(
        const VpnRuntimeState(
          phase: VpnRuntimePhase.connecting,
          protocol: VpnProtocol.openVpn,
        ),
      );
      h.tunnel.emitConnected(VpnProtocol.openVpn);
      await pumpEventQueue();
      expect(h.tunnel.disconnectCalls, 0);
      expect(h.api.migrationPollCalls, isEmpty);
      expect(h.controller.isLocationMigrationPending, isTrue);

      h.tunnel.emitState(const VpnRuntimeState(phase: VpnRuntimePhase.idle));
      await pumpEventQueue();
      expect(h.tunnel.disconnectCalls, 0);
      _expectHeldMigrationFollowed(h);
    });

    // Between the attempts of a recovery or of a permanent VPN restore,
    // native code publishes their progress, never an idle state or an error
    // that left no tunnel: they keep the follow held, as does an OpenVPN
    // error that may still hold its engine. The final error, once that
    // engine is released, lets it start, after its stop (A09-01).
    test('au redémarrage, une reprise ou une restauration en cours garde la '
        'migration retenue jusqu à l échec final', () async {
      final _RestoredHarness h = await _heldMigrationHarness(
        const VpnRuntimeState(
          phase: VpnRuntimePhase.connected,
          protocol: VpnProtocol.openVpn,
        ),
      );
      for (final VpnRuntimeState progress in const <VpnRuntimeState>[
        VpnRuntimeState(
          phase: VpnRuntimePhase.connecting,
          protocol: VpnProtocol.openVpn,
          messageCode: 'openvpn_reconnecting',
        ),
        VpnRuntimeState(
          phase: VpnRuntimePhase.error,
          protocol: VpnProtocol.openVpn,
          messageCode: 'openvpn_auth_failed',
        ),
        VpnRuntimeState(
          phase: VpnRuntimePhase.connecting,
          messageCode: 'system_vpn_restoring',
        ),
        VpnRuntimeState(
          phase: VpnRuntimePhase.connecting,
          protocol: VpnProtocol.wireGuard,
          messageCode: 'wireguard_recovering',
        ),
      ]) {
        h.tunnel.emitState(progress);
        await pumpEventQueue();
        expect(h.tunnel.disconnectCalls, 0, reason: progress.messageCode);
        expect(h.api.migrationPollCalls, isEmpty, reason: progress.messageCode);
      }

      h.tunnel.emitState(
        const VpnRuntimeState(
          phase: VpnRuntimePhase.error,
          protocol: VpnProtocol.openVpn,
          messageCode: 'openvpn_auth_failed',
          noTunnelLeft: true,
        ),
      );
      await pumpEventQueue();
      expect(h.tunnel.disconnectCalls, 1);
      _expectHeldMigrationFollowed(h);
    });

    // « Se déconnecter » on the tunnel that held the follow: the user's stop
    // ends it, then the follow starts by itself, once. It connects nothing,
    // and that stop keeps its own outcome: the review request it may lead to.
    test('au redémarrage, « Se déconnecter » sur le tunnel qui retenait la '
        'migration : arrêt, suivi une fois, sans reconnexion', () async {
      final _ReviewTunnel tunnel = _ReviewTunnel()
        ..systemProtection = const SystemVpnProtection(
          alwaysOn: false,
          lockdown: false,
        )
        ..reviewRecord = const ReviewPromptState(connections: 5).encode();
      final _RestoredHarness h = await _heldMigrationHarness(
        const VpnRuntimeState(
          phase: VpnRuntimePhase.connected,
          protocol: VpnProtocol.wireGuard,
        ),
        withTunnel: tunnel,
      );

      await h.controller.requestUserDisconnect();
      await pumpEventQueue();
      expect(tunnel.openVpnSettingsCalls, 0);
      expect(tunnel.disconnectByUserCalls, 1);
      expect(tunnel.disconnectCalls, 1);
      expect(h.controller.tunnelState.phase, VpnRuntimePhase.idle);
      _expectHeldMigrationFollowed(h);
      expect(tunnel.reviewRequests, 1);
    });

    // « Annuler » during the tile's attempt the app was opened during: that
    // attempt stops, then the follow starts by itself, once.
    test('au redémarrage, « Annuler » la tentative de la tuile qui retenait '
        'la migration : arrêt, suivi une fois, sans connexion', () async {
      final _RestoredHarness h = await _heldMigrationHarness(
        const VpnRuntimeState(
          phase: VpnRuntimePhase.connecting,
          protocol: VpnProtocol.wireGuard,
        ),
      );
      expect(h.controller.canCancelConnectionAttempt, isTrue);

      await h.controller.cancelConnectionAttempt();
      await pumpEventQueue();
      expect(h.tunnel.disconnectCalls, 1);
      expect(h.controller.tunnelState.phase, VpnRuntimePhase.idle);
      _expectHeldMigrationFollowed(h);
    });

    // Work under way keeps the follow held: the removal of this device stops
    // its tunnel within that work. Refused, it leaves the device and its
    // migration, still pending: the follow starts once the app is back in
    // the foreground, as at any later tunnel state.
    test('au redémarrage, l arrêt d une suppression refusée de cet appareil '
        'garde le suivi retenu, lancé une fois au retour dans l app', () async {
      final _RestoredHarness h = await _heldMigrationHarness(
        const VpnRuntimeState(
          phase: VpnRuntimePhase.connected,
          protocol: VpnProtocol.wireGuard,
        ),
      );
      h.api.revokeDeviceFailure = const ApiException(
        statusCode: 503,
        errorCode: 'server_error',
      );
      expect(
        await h.controller.revokeDevice(h.controller.currentDevice!),
        isFalse,
      );
      await pumpEventQueue();
      expect(h.tunnel.disconnectCalls, 1);
      expect(h.controller.tunnelState.phase, VpnRuntimePhase.idle);
      expect(h.controller.notice?.arguments['code'], 'server_error');
      expect(h.api.migrationPollCalls, isEmpty);
      expect(h.controller.isLocationMigrationPending, isTrue);

      h.controller.onAppPaused();
      await h.controller.onAppResumed();
      await pumpEventQueue();
      expect(h.tunnel.disconnectCalls, 1);
      _expectHeldMigrationFollowed(h);
    });

    // « Reprendre le changement » takes the held follow over. That explicit
    // follow ended with the migration still pending (its check failed): no
    // later state starts another one.
    test('au redémarrage, « Reprendre » remplace le suivi retenu : aucun '
        'second suivi ensuite', () async {
      final _RestoredHarness h = await _heldMigrationHarness(
        const VpnRuntimeState(
          phase: VpnRuntimePhase.connected,
          protocol: VpnProtocol.openVpn,
        ),
      );
      h.api.getMigrationFailure = const ApiException(
        statusCode: 503,
        errorCode: 'server_error',
      );

      await h.controller.resumeLocationMigration();
      await pumpEventQueue();
      expect(h.tunnel.disconnectCalls, 1);
      expect(h.api.migrationPollCalls, hasLength(4));
      expect(h.controller.tunnelState.phase, VpnRuntimePhase.idle);
      expect(h.controller.isLocationMigrationPending, isTrue);

      h.tunnel.emitState(const VpnRuntimeState(phase: VpnRuntimePhase.idle));
      await pumpEventQueue();
      expect(h.tunnel.disconnectCalls, 1);
      expect(h.api.migrationPollCalls, hasLength(4));
      expect(h.controller.isLocationMigrationPending, isTrue);
    });

    // The follow that started by itself failed its check: the migration
    // stays pending, with its card, and no later state starts another one.
    test('au redémarrage, un suivi retenu parti de lui-même puis en échec '
        'n est pas relancé par l état suivant', () async {
      final _RestoredHarness h = await _heldMigrationHarness(
        const VpnRuntimeState(
          phase: VpnRuntimePhase.connected,
          protocol: VpnProtocol.openVpn,
        ),
      );
      h.api.getMigrationFailure = const ApiException(
        statusCode: 503,
        errorCode: 'server_error',
      );
      h.tunnel.emitState(const VpnRuntimeState(phase: VpnRuntimePhase.idle));
      await pumpEventQueue();
      expect(h.api.migrationPollCalls, hasLength(4));
      expect(h.controller.isLocationMigrationPending, isTrue);

      h.tunnel.emitState(const VpnRuntimeState(phase: VpnRuntimePhase.idle));
      await pumpEventQueue();
      expect(h.tunnel.disconnectCalls, 0);
      expect(h.api.migrationPollCalls, hasLength(4));
    });

    test('reprend sur demande sans recréer ni révoquer l appareil', () async {
      final _RestoredHarness harness = await _restoredHarness(
        events: <String>[],
      );
      addTearDown(harness.close);
      harness.store.migrations['user-a/device-current'] = _locationMigration(
        status: LocationMigrationStatus.blocked,
        retryAfterSeconds: 7,
      );
      await harness.controller.initialize();
      harness.api.migrationPollResults.add(
        _locationMigration(status: LocationMigrationStatus.ready),
      );
      harness.api.deviceListResult = _devices(
        'device-current',
        location: _frankfurt02,
      );

      await harness.controller.resumeLocationMigration();

      expect(harness.api.migrationPollCalls, hasLength(1));
      expect(harness.api.startMigrationCalls, isEmpty);
      expect(harness.api.registerDeviceCalls, isEmpty);
      expect(harness.api.revokeDeviceIds, isEmpty);
      expect(harness.tunnel.clearedAccountIds, isEmpty);
      expect(harness.controller.currentDeviceId, 'device-current');
      expect(harness.controller.currentDevice?.location?.id, _frankfurt02.id);
      expect(harness.controller.locationMigration, isNull);
    });

    test(
      'refuse une autre destination tant que la migration est en cours',
      () async {
        final _RestoredHarness harness = await _restoredHarness(
          events: <String>[],
        );
        addTearDown(harness.close);
        harness.store.migrations['user-a/device-current'] = _locationMigration(
          deviceId: 'device-current',
          targetLocationId: _frankfurt02.id,
          status: LocationMigrationStatus.blocked,
        );
        await harness.controller.initialize();

        await harness.controller.selectLocation(_frankfurt02);

        expect(harness.controller.selectedLocation?.id, _frankfurt.id);
        expect(harness.controller.notice?.titleKey, 'notice.controller.title');
        expect(
          harness.controller.notice?.arguments['code'],
          'location_migration_pending',
        );
        expect(harness.api.startMigrationCalls, isEmpty);
      },
    );

    test(
      'libère le profil OpenVPN puis retente WireGuard directement une fois',
      () async {
        final _RestoredHarness harness = await _restoredHarness(
          events: <String>[],
        );
        addTearDown(harness.close);
        harness.api.deviceConfiguration = _wireGuardConfigurationFor(
          'device-current',
        );
        harness.api.locationsResult = const <Location>[
          _frankfurt,
          _frankfurt02,
        ];
        await harness.controller.refreshLocations();
        await harness.controller.selectLocation(_frankfurt02);
        harness.api.listDeviceResults.addAll(<DeviceList>[
          _devices('device-current'),
          _devices('device-current', location: _frankfurt02),
        ]);
        harness.api.registerDeviceFailures.add(
          const ApiException(
            statusCode: 409,
            errorCode: 'device_location_locked',
          ),
        );
        await harness.controller.connect();

        expect(harness.api.startMigrationCalls, isEmpty);
        expect(harness.api.migrationPollCalls, isEmpty);
        expect(harness.api.revokeOpenVpnProfileIds, <String>['device-current']);
        expect(harness.tunnel.clearedOpenVpnIdentities, <String>[
          'user-a/device-current',
        ]);
        expect(harness.api.revokeDeviceIds, isEmpty);
        expect(harness.tunnel.clearedAccountIds, isEmpty);
        expect(harness.api.registerDeviceCalls, hasLength(2));
        expect(harness.tunnel.wireGuardConnections, hasLength(1));
      },
    );

    test(
      'ne supprime pas l identité OpenVPN locale si sa révocation échoue',
      () async {
        final _RestoredHarness harness = await _restoredHarness(
          events: <String>[],
        );
        addTearDown(harness.close);
        harness.api.deviceConfiguration = _wireGuardConfigurationFor(
          'device-current',
        );
        harness.api.locationsResult = const <Location>[
          _frankfurt,
          _frankfurt02,
        ];
        await harness.controller.refreshLocations();
        await harness.controller.selectLocation(_frankfurt02);
        harness.api.listDeviceResults.add(_devices('device-current'));
        harness.api.registerDeviceFailures.add(
          const ApiException(
            statusCode: 409,
            errorCode: 'device_location_locked',
          ),
        );
        harness.api.revokeOpenVpnProfileFailure = const ApiException(
          statusCode: 503,
          errorCode: 'server_error',
        );

        await harness.controller.connect();

        expect(harness.api.registerDeviceCalls, hasLength(1));
        expect(harness.api.revokeOpenVpnProfileIds, <String>['device-current']);
        expect(harness.tunnel.clearedOpenVpnIdentities, isEmpty);
        expect(harness.api.startMigrationCalls, isEmpty);
        expect(harness.tunnel.wireGuardConnections, isEmpty);
        expect(harness.controller.notice?.arguments['code'], 'server_error');
      },
    );
  });

  group('VpnAppController revocation and API failures', () {
    test('ne supprime jamais l identité locale si DELETE échoue', () async {
      final List<String> events = <String>[];
      final _RestoredHarness harness = await _restoredHarness(events: events);
      addTearDown(harness.close);
      harness.api.revokeDeviceFailure = const ApiException(
        statusCode: 503,
        errorCode: 'server_error',
      );
      events.clear();

      final bool removed = await harness.controller.revokeDevice(
        harness.controller.currentDevice!,
      );

      expect(removed, isFalse);
      expect(harness.api.revokeDeviceIds, <String>['device-current']);
      expect(harness.tunnel.clearedAccountIds, isEmpty);
      expect(harness.store.clearedDeviceUsers, isEmpty);
      expect(harness.controller.currentDeviceId, 'device-current');
      expect(events, <String>['api.revoke:device-current']);
    });

    test('nettoie l identité locale seulement après DELETE réussi', () async {
      final List<String> events = <String>[];
      final _RestoredHarness harness = await _restoredHarness(events: events);
      addTearDown(harness.close);
      events.clear();

      final bool removed = await harness.controller.revokeDevice(
        harness.controller.currentDevice!,
      );

      expect(removed, isTrue);
      expect(harness.tunnel.clearedAccountIds, <String>['user-a']);
      expect(harness.store.clearedDeviceUsers, <String>['user-a']);
      expect(harness.controller.currentDeviceId, isNull);
      expect(events, <String>[
        'api.revoke:device-current',
        'tunnel.clear:user-a',
        'store.clearDevice:user-a',
      ]);
    });

    test('affiche la limite d appareils et ne démarre pas le tunnel', () async {
      final _SignedInHarness harness = await _signedInHarness();
      addTearDown(harness.close);
      harness.api.registerDeviceFailure = const ApiException(
        statusCode: 409,
        errorCode: 'device_limit',
      );

      await harness.controller.connect();

      expect(harness.tunnel.wireGuardConnections, isEmpty);
      expect(harness.tunnel.openVpnConnections, isEmpty);
      expect(harness.controller.isConnecting, isFalse);
      expect(harness.controller.notice?.titleKey, 'notice.api.title');
      expect(harness.controller.notice?.arguments['code'], 'device_limit');
    });

    test(
      'supprime la session locale lors d une réponse unauthorized',
      () async {
        final _SignedInHarness harness = await _signedInHarness();
        addTearDown(harness.close);
        harness.api.listDevicesFailure = const ApiException(
          statusCode: 401,
          errorCode: 'unauthorized',
        );

        await harness.controller.refreshDevices();

        expect(harness.controller.isSignedIn, isFalse);
        expect(harness.controller.profile, isNull);
        expect(harness.controller.currentDeviceId, isNull);
        expect(harness.store.clearSessionCalls, 1);
        expect(harness.controller.notice?.titleKey, 'notice.api.title');
        expect(harness.controller.notice?.arguments['code'], 'unauthorized');
      },
    );
  });

  group('catalogue after a deferred account restoration '
      '(OFFLINE-RESTORE-CATALOGUE-01)', () {
    _FakePreferences savedFrankfurt02OpenVpn() => _FakePreferences()
      ..selectedLocation = _frankfurt02.id
      ..selectedProtocol = VpnProtocol.openVpn.apiValue;

    test('Retry after a failed startup catalogue reloads destinations and '
        'reselects the saved location', () async {
      final _RestoredHarness h = await _restoredHarness(
        events: <String>[],
        preferences: savedFrankfurt02OpenVpn(),
        prepare: (api, store, tunnel) {
          api
            ..locationsResult = const <Location>[_frankfurt, _frankfurt02]
            ..locationsFailure = const ApiNetworkException()
            ..hooks['me'] = () async => throw const ApiNetworkException();
        },
      );
      addTearDown(h.close);
      expect(h.controller.hasPendingAccountRestoration, isTrue);
      expect(h.controller.locations, isEmpty);
      expect(h.controller.selectedLocation, isNull);

      h.api.locationsFailure = null;
      h.api.hooks.remove('me');
      await h.controller.retryAccountRestoration();
      await pumpEventQueue();

      expect(h.controller.isSignedIn, isTrue);
      expect(h.controller.locations, const <Location>[
        _frankfurt,
        _frankfurt02,
      ]);
      expect(h.controller.selectedLocation?.id, _frankfurt02.id);
      expect(h.controller.selectedProtocol, VpnProtocol.openVpn);
      expect(
        h.controller.selectedLocation!.supports(VpnProtocol.openVpn),
        isTrue,
      );
    });

    test('stopping the tunnel from the pending restoration then Retry leaves a '
        'usable saved location, and connecting starts no migration', () async {
      final _RestoredHarness h = await _restoredHarness(
        events: <String>[],
        preferences: savedFrankfurt02OpenVpn(),
        prepare: (api, store, tunnel) {
          api
            ..locationsResult = const <Location>[_frankfurt, _frankfurt02]
            ..locationsFailure = const ApiNetworkException()
            ..deviceListResult = _devices(
              'device-current',
              location: _frankfurt02,
            )
            ..openVpnActivation = _openVpnActivation('device-current')
            ..hooks['me'] = () async => throw const ApiNetworkException();
          tunnel
            ..systemProtection = const SystemVpnProtection(
              alwaysOn: false,
              lockdown: false,
            )
            ..state = VpnRuntimeState(
              phase: VpnRuntimePhase.connected,
              protocol: VpnProtocol.openVpn,
              locationId: _frankfurt02.id,
            );
        },
      );
      addTearDown(h.close);
      expect(h.controller.hasPendingAccountRestoration, isTrue);
      await h.controller.requestUserDisconnect();
      expect(h.controller.tunnelState.phase, VpnRuntimePhase.idle);

      h.api.locationsFailure = null;
      h.api.hooks.remove('me');
      await h.controller.retryAccountRestoration();
      await pumpEventQueue();

      expect(h.controller.isSignedIn, isTrue);
      expect(h.controller.locations, const <Location>[
        _frankfurt,
        _frankfurt02,
      ]);
      expect(h.controller.selectedLocation?.id, _frankfurt02.id);
      expect(h.controller.selectedProtocol, VpnProtocol.openVpn);

      await h.controller.connect();

      expect(
        h.controller.notice?.arguments['code'],
        isNot('protocol_unavailable_at_location'),
      );
      expect(h.api.startMigrationCalls, isEmpty);
      expect(h.tunnel.openVpnConnections, hasLength(1));
    });

    test('a failed startup catalogue is reloaded once the account is restored '
        'at startup', () async {
      var catalogueCalls = 0;
      final _RestoredHarness h = await _restoredHarness(
        events: <String>[],
        preferences: _FakePreferences()..selectedLocation = _frankfurt02.id,
        prepare: (api, store, tunnel) {
          api
            ..locationsResult = const <Location>[_frankfurt, _frankfurt02]
            ..hooks['locations'] = () async {
              catalogueCalls++;
              if (catalogueCalls == 1) throw const ApiNetworkException();
            };
        },
      );
      addTearDown(h.close);
      await pumpEventQueue();

      expect(h.controller.isSignedIn, isTrue);
      expect(h.controller.locations, const <Location>[
        _frankfurt,
        _frankfurt02,
      ]);
      expect(h.controller.selectedLocation?.id, _frankfurt02.id);
      expect(catalogueCalls, 2);
    });

    for (final (String how, bool resume) in <(String, bool)>[
      ('a manual refresh', false),
      ('a resume', true),
    ]) {
      test('after a failed startup catalogue, $how selects the saved location, '
          'not the first entry', () async {
        final _RestoredHarness h = await _restoredHarness(
          events: <String>[],
          preferences: _FakePreferences()..selectedLocation = _frankfurt02.id,
          prepare: (api, store, tunnel) {
            api
              ..locationsResult = const <Location>[_frankfurt, _frankfurt02]
              ..locationsFailure = const ApiNetworkException();
          },
        );
        addTearDown(h.close);
        await pumpEventQueue();
        expect(h.controller.isSignedIn, isTrue);
        expect(h.controller.locations, isEmpty);

        h.api.locationsFailure = null;
        if (resume) {
          await h.controller.onAppResumed();
          await pumpEventQueue();
        } else {
          await h.controller.refreshLocations();
        }

        expect(h.controller.locations, const <Location>[
          _frankfurt,
          _frankfurt02,
        ]);
        expect(h.controller.selectedLocation?.id, _frankfurt02.id);
      });
    }

    test('a successful startup catalogue is not requested again by Retry, '
        'sign-in, resume or a stopped tunnel', () async {
      var catalogueCalls = 0;
      final _RestoredHarness h = await _restoredHarness(
        events: <String>[],
        prepare: (api, store, tunnel) {
          api
            ..hooks['locations'] = () async {
              catalogueCalls++;
            }
            ..hooks['me'] = () async => throw const ApiNetworkException();
          tunnel.state = const VpnRuntimeState(
            phase: VpnRuntimePhase.connected,
            protocol: VpnProtocol.wireGuard,
          );
        },
      );
      addTearDown(h.close);
      expect(h.controller.hasPendingAccountRestoration, isTrue);
      h.api.hooks.remove('me');
      await h.controller.retryAccountRestoration();
      await h.controller.onAppResumed();
      await h.controller.disconnect();
      await pumpEventQueue();
      expect(h.controller.isSignedIn, isTrue);
      expect(h.controller.tunnelState.phase, VpnRuntimePhase.idle);
      expect(catalogueCalls, 1);

      var signInCatalogueCalls = 0;
      final _FakeApi api = _FakeApi()
        ..loginResult = _session('session-b')
        ..profilesByToken['session-b'] = _profile('user-b')
        ..hooks['locations'] = () async {
          signInCatalogueCalls++;
        };
      final _FakeTunnel tunnel = _FakeTunnel();
      final VpnAppController controller = _controller(
        api: api,
        store: _FakeSessionStore(),
        preferences: _FakePreferences(),
        tunnel: tunnel,
      );
      addTearDown(() async {
        controller.dispose();
        await tunnel.close();
      });
      await controller.initialize();
      expect(
        await controller.signIn(
          email: 'client@example.test',
          password: 'secret',
        ),
        isTrue,
      );
      await controller.onAppResumed();
      await pumpEventQueue();
      expect(signInCatalogueCalls, 1);
    });
  });

  group('startup catalogue beside the account restoration (D1 phase 1a)', () {
    test('requests the stored account while the catalogue is pending, then '
        'publishes both before leaving the startup page', () async {
      final Completer<void> release = Completer<void>();
      final _FakeApi api = _FakeApi()
        ..profilesByToken['session-a'] = _profile('user-a')
        ..deviceListResult = _devices('device-current')
        ..locationsResult = const <Location>[_frankfurt, _frankfurt02]
        ..hooks['locations'] = () => release.future;
      final _FakeSessionStore store = _FakeSessionStore()
        ..storedSession = _session('session-a')
        ..deviceIds['user-a'] = 'device-current';
      final _FakeTunnel tunnel = _FakeTunnel()
        ..state = const VpnRuntimeState(
          phase: VpnRuntimePhase.connected,
          protocol: VpnProtocol.wireGuard,
        );
      final VpnAppController controller = _controller(
        api: api,
        store: store,
        preferences: _FakePreferences()..selectedLocation = _frankfurt02.id,
        tunnel: tunnel,
      );
      addTearDown(() async {
        controller.dispose();
        await tunnel.close();
      });

      final Future<void> starting = controller.initialize();
      await pumpEventQueue();

      expect(api.meTokens, <String>['session-a']);
      expect(controller.isInitializing, isTrue);
      release.complete();
      await starting;
      expect(controller.isInitializing, isFalse);
      expect(controller.isSignedIn, isTrue);
      expect(controller.locations, const <Location>[_frankfurt, _frankfurt02]);
      expect(controller.selectedLocation?.id, _frankfurt02.id);
    });

    for (final failing in <bool>[false, true]) {
      test('a transient Keystore read publishes a catalogue that answers '
          'after it, without an uncaught error (failing=$failing)', () async {
        final Completer<void> release = Completer<void>();
        final _FakeApi api = _FakeApi()
          ..profilesByToken['session-a'] = _profile('user-a')
          ..deviceListResult = _devices('device-current')
          ..locationsResult = const <Location>[_frankfurt, _frankfurt02]
          ..locationsFailure = failing ? const ApiNetworkException() : null
          ..hooks['locations'] = () => release.future;
        final _FakeSessionStore store = _FakeSessionStore()
          ..storedSession = _session('session-a')
          ..deviceIds['user-a'] = 'device-current'
          ..readFailure = const NativeVpnException(
            'secure_storage_read_failed',
          );
        final _FakeTunnel tunnel = _FakeTunnel();
        final VpnAppController controller = _controller(
          api: api,
          store: store,
          preferences: _FakePreferences()..selectedLocation = _frankfurt02.id,
          tunnel: tunnel,
        );
        addTearDown(() async {
          controller.dispose();
          await tunnel.close();
        });

        final Future<void> starting = controller.initialize();
        await pumpEventQueue();
        expect(controller.hasPendingAccountRestoration, isTrue);
        release.complete();
        await starting;
        await pumpEventQueue();

        expect(controller.isInitializing, isFalse);
        expect(controller.notice?.titleKey, 'notice.native.title');
        expect(
          controller.selectedLocation?.id,
          failing ? isNull : _frankfurt02.id,
        );
        api
          ..locationsFailure = null
          ..hooks.remove('locations');
        store.readFailure = null;
        await controller.retryAccountRestoration();
        await pumpEventQueue();
        expect(controller.isSignedIn, isTrue);
        expect(controller.locations, const <Location>[
          _frankfurt,
          _frankfurt02,
        ]);
        expect(controller.selectedLocation?.id, _frankfurt02.id);
      });
    }

    for (final end in ['answers', 'fails', 'answers after a sign-out']) {
      testWidgets('a silent catalogue holds the startup page two seconds after '
          'the account is ready, then $end', (tester) async {
        final release = Completer<void>();
        var reads = 0;
        final api = _FakeApi()
          ..profilesByToken['session-a'] = _profile('user-a')
          ..deviceListResult = _devices('device-current')
          ..locationsResult = const [_frankfurt, _frankfurt02]
          ..locationsFailure = end == 'fails'
              ? const ApiNetworkException()
              : null
          ..hooks['locations'] = () {
            reads++;
            return release.future;
          };
        final tunnel = _FakeTunnel();
        final controller = _controller(
          api: api,
          store: _FakeSessionStore()
            ..storedSession = _session('session-a')
            ..deviceIds['user-a'] = 'device-current',
          preferences: _FakePreferences()..selectedLocation = _frankfurt02.id,
          tunnel: tunnel,
        );
        addTearDown(controller.dispose);
        unawaited(controller.initialize());
        await tester.pump(const Duration(milliseconds: 1900));
        expect(controller.isInitializing, isTrue);
        await tester.pump(const Duration(milliseconds: 200));
        expect(controller.isInitializing, isFalse);
        expect(controller.isSignedIn, isTrue);
        expect(controller.isLoadingLocations, isTrue);
        expect(controller.locations, isEmpty);
        expect(controller.notice, isNull);

        if (end == 'answers after a sign-out') await controller.signOut();
        release.complete();
        await tester.pump();
        expect(controller.isLoadingLocations, isFalse);
        // A catalogue that failed is read once more for the account restored.
        expect(reads, end == 'fails' ? 2 : 1);
        if (end == 'answers') {
          expect(controller.selectedLocation?.id, _frankfurt02.id);
          expect(controller.notice, isNull);
        } else if (end == 'fails') {
          expect(controller.locations, isEmpty);
          expect(controller.notice?.titleKey, 'notice.api.title');
        } else {
          expect(controller.isSignedIn, isFalse);
          expect(controller.locations, isEmpty);
          expect(controller.notice?.titleKey, isNot('notice.api.title'));
        }
        await tunnel.close();
      });
    }

    for (final newer in ['fails', 'answers']) {
      testWidgets('a late startup catalogue serves a connection that asked for '
          'another one, $newer', (tester) async {
        final first = Completer<void>();
        final second = Completer<void>();
        var reads = 0;
        final api = _FakeApi()
          ..profilesByToken['session-a'] = _profile('user-a')
          ..deviceListResult = _devices('device-current')
          ..locationsResult = const [_frankfurt, _frankfurt02]
          ..hooks['locations'] = () =>
              ++reads == 1 ? first.future : second.future;
        final tunnel = _FakeTunnel();
        final controller = _controller(
          api: api,
          store: _FakeSessionStore()
            ..storedSession = _session('session-a')
            ..deviceIds['user-a'] = 'device-current',
          preferences: _FakePreferences()..selectedLocation = _frankfurt02.id,
          tunnel: tunnel,
        );
        addTearDown(controller.dispose);
        unawaited(controller.initialize());
        await tester.pump(const Duration(milliseconds: 2100));
        unawaited(controller.connect());
        await tester.pump();
        expect(reads, 2);
        if (newer == 'answers') {
          second.complete();
          await tester.pump();
          api.locationsResult = const [_frankfurt];
        }
        first.complete();
        await tester.pump();
        expect(controller.locations, hasLength(2));
        expect(controller.selectedLocation?.id, _frankfurt02.id);
        if (newer == 'fails') {
          api.locationsFailure = const ApiNetworkException();
          second.complete();
          await tester.pump();
          expect(controller.locations, hasLength(2));
          expect(controller.selectedLocation?.id, _frankfurt02.id);
        }
        await tunnel.close();
      });
    }

    // The first read is the one of the startup page.
    for (final (name, first, next, failing, resumed) in const [
      ('read before its own', 2300, 1000, <int>[], false),
      ('read after its own', 6000, 100, <int>[], false),
      ('read beside its own that fails', 2600, 100, [2], false),
      ('read after a return to the app', 6000, 100, <int>[], true),
      ('that fails, then answers slowly', 100, 600, [1], false),
      ('that always fails at once', 100, 100, [1, 2, 3, 4, 5, 6], false),
      ('that always fails late', 6000, 100, [1, 2, 3, 4, 5, 6], false),
    ]) {
      testWidgets('a due OpenVPN certificate is renewed with a startup '
          'catalogue $name', (tester) async {
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        var reads = 0;
        final api = _FakeApi()
          ..profilesByToken['session-a'] = _profile('user-a')
          ..deviceListResult = _devices(
            'device-current',
            location: _listed(_frankfurt02),
            openVpn: true,
          )
          ..locationsResult = const [_frankfurt, _frankfurt02]
          ..openVpnActivation = _openVpnActivation('device-current');
        api.hooks['locations'] = () async {
          final read = ++reads;
          await Future<void>.delayed(
            Duration(milliseconds: read == 1 ? first : next),
          );
          api.locationsFailure = failing.contains(read)
              ? const ApiException(statusCode: 503, errorCode: 'api_error')
              : null;
        };
        api.hooks['renewOpenVpnProfile'] = () =>
            Future<void>.delayed(const Duration(seconds: 1));
        final tunnel = _FakeTunnel()
          ..state = VpnRuntimeState(
            phase: VpnRuntimePhase.connected,
            protocol: VpnProtocol.openVpn,
            locationId: _frankfurt02.id,
            connectedAt: DateTime.now(),
          )
          ..openVpnCertificateStatus = _certificate(
            OpenVpnCertificatePhase.expiring,
            DateTime.now().toUtc().add(const Duration(days: 3)),
          );
        tunnel.hooks['connectOpenVpn'] = () async {
          tunnel.openVpnCertificateStatus = _certificate(
            OpenVpnCertificatePhase.valid,
            DateTime.now().toUtc().add(const Duration(days: 90)),
          );
          tunnel.emitConnected(VpnProtocol.openVpn);
        };
        final controller = _controller(
          api: api,
          store: _FakeSessionStore()
            ..storedSession = _session('session-a')
            ..deviceIds['user-a'] = 'device-current',
          preferences: _FakePreferences()..selectedLocation = _frankfurt02.id,
          tunnel: tunnel,
        );
        unawaited(controller.initialize());
        await tester.pump(const Duration(milliseconds: 2100));
        expect(controller.isInitializing, isFalse);
        if (resumed) {
          controller.onAppPaused();
          await controller.onAppResumed();
        }
        for (var i = 0; i < 120; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(reads, lessThan(7));
        expect(api.renewOpenVpnCalls, 1);
        expect(tunnel.openVpnConnections, hasLength(1));
        expect(controller.isConnected, isTrue);
        if (!failing.contains(1)) {
          expect(controller.selectedLocation?.id, _frankfurt02.id);
          expect(controller.notice, isNull);
        }
        controller.dispose();
        await tunnel.close();
        debugDefaultTargetPlatformOverride = null;
      });
    }

    testWidgets('a late startup catalogue clears the failure of another read', (
      tester,
    ) async {
      final first = Completer<void>();
      var reads = 0;
      final api = _FakeApi()
        ..profilesByToken['session-a'] = _profile('user-a')
        ..deviceListResult = _devices('device-current')
        ..locationsResult = const [_frankfurt, _frankfurt02]
        ..locationsFailure = const ApiNetworkException();
      api.hooks['locations'] = () =>
          ++reads == 1 ? first.future : Future<void>.value();
      final tunnel = _FakeTunnel();
      final controller = _controller(
        api: api,
        store: _FakeSessionStore()
          ..storedSession = _session('session-a')
          ..deviceIds['user-a'] = 'device-current',
        preferences: _FakePreferences(),
        tunnel: tunnel,
      );
      addTearDown(controller.dispose);
      unawaited(controller.initialize());
      await tester.pump(const Duration(milliseconds: 2100));
      await controller.refreshLocations();
      expect(controller.showingLocationsFailure, isTrue);
      api.locationsFailure = null;
      first.complete();
      await tester.pump();
      expect(controller.locations, hasLength(2));
      expect(controller.showingLocationsFailure, isFalse);
      expect(controller.notice, isNull);
      await tunnel.close();
    });

    test('a saved location absent from the catalogue still selects the first '
        'entry when a stored migration is restored', () async {
      final _RestoredHarness h = await _restoredHarness(
        events: <String>[],
        preferences: _FakePreferences()..selectedLocation = 'paris-01',
        prepare: (api, store, tunnel) {
          api.locationsResult = const <Location>[_frankfurt, _frankfurt02];
          store.migrations['user-a/device-current'] = _locationMigration(
            status: LocationMigrationStatus.blocked,
          );
        },
      );
      addTearDown(h.close);
      expect(h.controller.isLocationMigrationLocked, isTrue);
      expect(h.controller.selectedLocation?.id, _frankfurt.id);
      expect(h.api.startMigrationCalls, isEmpty);
    });
  });

  group('Google Play review', () {
    const VpnRuntimeState idle = VpnRuntimeState(phase: VpnRuntimePhase.idle);
    const VpnRuntimeState connected = VpnRuntimeState(
      phase: VpnRuntimePhase.connected,
      protocol: VpnProtocol.wireGuard,
    );
    const SystemVpnProtection permanentOff = SystemVpnProtection(
      alwaysOn: false,
      lockdown: false,
    );

    Future<(_SignedInHarness, _ReviewTunnel)> harness() async {
      final _ReviewTunnel tunnel = _ReviewTunnel()
        ..systemProtection = permanentOff;
      final _SignedInHarness h = await _signedInHarness(withTunnel: tunnel);
      addTearDown(h.close);
      return (h, tunnel);
    }

    // Each connection: from stopped to connected.
    Future<void> succeed(_ReviewTunnel tunnel, int times) async {
      for (var i = 0; i < times; i++) {
        tunnel.emitState(idle);
        tunnel.emitState(connected);
        await pumpEventQueue();
      }
    }

    Future<void> stop(_SignedInHarness h) async {
      await h.controller.requestUserDisconnect();
      await pumpEventQueue();
    }

    String record(int connections, int requests, Duration ago) =>
        ReviewPromptState(
          connections: connections,
          requests: requests,
          lastRequestAt: DateTime.now().toUtc().subtract(ago),
        ).encode();

    test('audit7 replaying the fourth connection at launch never makes five',
        () async {
      final first = _ReviewTunnel()..systemProtection = permanentOff;
      final h = await _signedInHarness(withTunnel: first);
      await succeed(first, 3);
      final fourth = VpnRuntimeState(
        phase: VpnRuntimePhase.connected,
        protocol: VpnProtocol.wireGuard,
        connectedAt: DateTime.utc(2026, 12, 1),
      );
      first.emitState(idle);
      first.emitState(fourth);
      await pumpEventQueue();
      await h.close();
      expect(ReviewPromptState.decode(first.reviewRecord).connections, 4);

      final replay = _ReviewTunnel()
        ..systemProtection = permanentOff
        ..reviewRecord = first.reviewRecord;
      final controller = _controller(
        api: h.api,
        store: h.store,
        preferences: _FakePreferences(),
        tunnel: replay,
      );
      addTearDown(replay.close);
      addTearDown(controller.dispose);
      // The subscription receives the current snapshot before getState.
      replay.emitState(fourth);
      await pumpEventQueue();
      await controller.initialize();
      await controller.requestUserDisconnect();
      await pumpEventQueue();
      expect(ReviewPromptState.decode(replay.reviewRecord).connections, 4);
      expect(replay.reviewRequests, 0);

      replay.emitState(
        VpnRuntimeState(
          phase: VpnRuntimePhase.connected,
          protocol: VpnProtocol.wireGuard,
          connectedAt: fourth.connectedAt!.add(const Duration(minutes: 5)),
        ),
      );
      await pumpEventQueue();
      await controller.requestUserDisconnect();
      await pumpEventQueue();
      expect(ReviewPromptState.decode(replay.reviewRecord).connections, 5);
      expect(replay.reviewRequests, 1);
    });

    test('audit7 first proof via getState is counted before its later event',
        () async {
      final previous = DateTime.utc(2026, 12, 1);
      final newlyProven = VpnRuntimeState(
        phase: VpnRuntimePhase.connected,
        protocol: VpnProtocol.wireGuard,
        connectedAt: previous.add(const Duration(hours: 1)),
      );
      final tunnel = _ReviewTunnel()
        ..reviewRecord = ReviewPromptState(
          connections: 4,
          lastConnectionAt: previous,
        ).encode()
        ..systemProtection = permanentOff
        ..state = newlyProven;
      final h = await _restoredHarness(events: [], withTunnel: tunnel);
      addTearDown(h.close);
      tunnel.emitState(newlyProven);
      await pumpEventQueue();
      expect(ReviewPromptState.decode(tunnel.reviewRecord).connections, 5);
      expect(tunnel.reviewRequests, 0);
    });

    test('audit7 an interrupted attempt proven after launch counts once',
        () async {
      final (h, tunnel) = await harness();
      await succeed(tunnel, 4);
      tunnel.emitState(idle);
      tunnel.emitState(
        const VpnRuntimeState(
          phase: VpnRuntimePhase.connecting,
          protocol: VpnProtocol.wireGuard,
          messageCode: 'tunnel_status_unknown',
        ),
      );
      final proven = VpnRuntimeState(
        phase: VpnRuntimePhase.connected,
        protocol: VpnProtocol.wireGuard,
        connectedAt: DateTime.utc(2026, 12, 2),
      );
      tunnel.emitState(proven);
      tunnel.emitState(proven);
      await pumpEventQueue();
      await stop(h);
      expect(ReviewPromptState.decode(tunnel.reviewRecord).connections, 5);
      expect(tunnel.reviewRequests, 1);
    });

    test('asks once five connections succeeded and the user stopped', () async {
      final (h, tunnel) = await harness();
      await succeed(tunnel, 4);
      // A recovery of the same connection is not a new connection.
      for (final (protocol, code) in [
        (VpnProtocol.openVpn, 'openvpn_reconnecting'),
        (VpnProtocol.wireGuard, 'tunnel_status_unknown'),
      ]) {
        tunnel.emitState(
          VpnRuntimeState(
            phase: VpnRuntimePhase.connecting,
            protocol: protocol,
            messageCode: code,
          ),
        );
        tunnel.emitState(connected);
        await pumpEventQueue();
      }
      await stop(h);
      expect(tunnel.reviewRequests, 0);
      expect(ReviewPromptState.decode(tunnel.reviewRecord).connections, 4);

      await succeed(tunnel, 1);
      await stop(h);
      expect(tunnel.reviewRequests, 1);
      final ReviewPromptState state = ReviewPromptState.decode(
        tunnel.reviewRecord,
      );
      expect(state.connections, 5);
      expect(state.requests, 1);
      expect(state.lastRequestAt, isNotNull);

      // The next stop, right after, does not ask again.
      await succeed(tunnel, 1);
      await stop(h);
      expect(tunnel.reviewRequests, 1);
    });

    test('the second request waits 4 weeks, the third 3 months, then never', () async {
      final (h, tunnel) = await harness();
      tunnel.reviewRecord = record(5, 1, const Duration(days: 27));
      await succeed(tunnel, 1);
      await stop(h);
      expect(tunnel.reviewRequests, 0);

      tunnel.reviewRecord = record(5, 1, const Duration(days: 29));
      await succeed(tunnel, 1);
      await stop(h);
      expect(tunnel.reviewRequests, 1);
      expect(ReviewPromptState.decode(tunnel.reviewRecord).requests, 2);

      tunnel.reviewRecord = record(9, 2, const Duration(days: 89));
      await succeed(tunnel, 1);
      await stop(h);
      expect(tunnel.reviewRequests, 1);

      tunnel.reviewRecord = record(9, 2, const Duration(days: 91));
      await succeed(tunnel, 1);
      await stop(h);
      expect(tunnel.reviewRequests, 2);
      expect(ReviewPromptState.decode(tunnel.reviewRecord).requests, 3);

      tunnel.reviewRecord = record(9, 3, const Duration(days: 400));
      await succeed(tunnel, 1);
      await stop(h);
      expect(tunnel.reviewRequests, 2);
    });

    test('a stop made in Android VPN settings asks on the return, if stopped', () async {
      final (h, tunnel) = await harness();
      tunnel.reviewRecord = record(5, 0, Duration.zero);
      // Android 8-9: the permanent VPN cannot be read, the stop opens settings.
      tunnel.systemProtection = const SystemVpnProtection();
      await succeed(tunnel, 1);

      await h.controller.requestUserDisconnect();
      expect(tunnel.openVpnSettingsCalls, 1);
      h.controller.onAppPaused();
      await h.controller.onAppResumed();
      await pumpEventQueue();
      expect(tunnel.reviewRequests, 0, reason: 'back without stopping');

      await h.controller.requestUserDisconnect();
      h.controller.onAppPaused();
      tunnel.emitState(idle);
      await pumpEventQueue();
      expect(tunnel.reviewRequests, 0, reason: 'still in Android settings');
      await h.controller.onAppResumed();
      await pumpEventQueue();
      expect(tunnel.reviewRequests, 1);
    });

    // VM campaign of 11/12/2026: where Android's VPN settings cannot open
    // (Android 8 and 9 without them, as on some Android TV builds), the stop
    // is made in the app. It asks at once, as a stop in the app does; no
    // request waits for a return from settings that never opened.
    test('a stop whose Android VPN settings cannot open asks as a stop in the '
        'app', () async {
      final (h, tunnel) = await harness();
      tunnel.reviewRecord = record(5, 0, Duration.zero);
      tunnel.systemProtection = const SystemVpnProtection();
      tunnel.vpnSettingsUnavailable = true;
      await succeed(tunnel, 1);

      await stop(h);
      expect(tunnel.openVpnSettingsCalls, 1);
      expect(h.controller.tunnelState.phase, VpnRuntimePhase.idle);
      expect(tunnel.reviewRequests, 1);

      // Due again: a return to the app still asks nothing more.
      tunnel.reviewRecord = record(5, 0, Duration.zero);
      h.controller.onAppPaused();
      await h.controller.onAppResumed();
      await pumpEventQueue();
      expect(tunnel.reviewRequests, 1);
    });

    test('a cancelled connection or a failed stop never asks', () async {
      final (h, tunnel) = await harness();
      tunnel.reviewRecord = record(5, 0, Duration.zero);
      tunnel.emitState(
        const VpnRuntimeState(
          phase: VpnRuntimePhase.connecting,
          protocol: VpnProtocol.wireGuard,
        ),
      );
      await pumpEventQueue();
      await stop(h);
      expect(tunnel.reviewRequests, 0);

      await succeed(tunnel, 1);
      tunnel.disconnectFailure = const NativeVpnException(
        'wireguard_stop_timeout',
      );
      await stop(h);
      expect(h.controller.tunnelState.phase, VpnRuntimePhase.error);
      expect(tunnel.reviewRequests, 0);
    });

    test('a flow Play does not launch is asked for again at the next stop', () async {
      final (h, tunnel) = await harness();
      tunnel.reviewRecord = record(5, 0, Duration.zero);
      tunnel.reviewLaunched = false;
      await succeed(tunnel, 1);
      await stop(h);
      expect(tunnel.reviewRequests, 1);
      expect(ReviewPromptState.decode(tunnel.reviewRecord).requests, 0);
      tunnel.reviewLaunched = true;
      await succeed(tunnel, 1);
      await stop(h);
      expect(tunnel.reviewRequests, 2);
      expect(ReviewPromptState.decode(tunnel.reviewRecord).requests, 1);
    });
  });

  // VM Android 17, 20/11/2026: while another app is the permanent VPN, Android
  // refuses the permission without asking anything. The refusal is explained.
  group('another VPN', () {
    Future<(_SignedInHarness, _ForeignVpnTunnel)> harness() async {
      final _ForeignVpnTunnel tunnel = _ForeignVpnTunnel()
        ..permissionGranted = false;
      final _SignedInHarness h = await _signedInHarness(withTunnel: tunnel);
      addTearDown(h.close);
      return (h, tunnel);
    }

    test("a refusal while another app's VPN is active names it", () async {
      final (h, tunnel) = await harness();
      await h.controller.connect();
      expect(tunnel.probes, 1);
      expect(h.controller.notice?.titleKey, 'notice.controller.title');
      expect(
        h.controller.notice?.arguments['code'],
        'vpn_permission_other_vpn',
      );
      expect(h.controller.tunnelState.phase, VpnRuntimePhase.error);
      expect(h.controller.tunnelState.messageCode, 'vpn_permission_other_vpn');
    });

    test("a refusal without another VPN stays the user's refusal", () async {
      final (h, tunnel) = await harness();
      tunnel.active = false;
      await h.controller.connect();
      expect(tunnel.probes, 1);
      expect(h.controller.notice?.arguments['code'], 'vpn_permission_denied');
      expect(h.controller.tunnelState.messageCode, 'vpn_permission_denied');
    });

    test('an unknown answer stays the usual refusal', () async {
      final (h, tunnel) = await harness();
      tunnel.failure = const NativeVpnException('native_operation_failed');
      await h.controller.connect();
      expect(h.controller.notice?.arguments['code'], 'vpn_permission_denied');
    });

    test('a granted permission asks nothing about other VPNs', () async {
      final (h, tunnel) = await harness();
      tunnel.permissionGranted = true;
      await h.controller.connect();
      expect(tunnel.probes, 0);
      expect(
        h.controller.notice?.arguments['code'],
        isNot('vpn_permission_other_vpn'),
      );
    });
  });

  // Item [A] checked on 23/11/2026: after an e-mail sign-in, an unconfirmed
  // address was never shown (the profile's email_verified was ignored), and the
  // server's refusal (403 email_verification_required) offered no resend.
  group('e-mail confirmation after an e-mail sign-in', () {
    UserProfile unconfirmed() => const UserProfile(
      userId: 'user-a',
      email: 'user-a@example.test',
      firstName: 'Client',
      lastName: 'Test',
      phone: '+33600000000',
      addressLine1: '1 rue Exemple',
      addressLine2: '',
      postalCode: '75001',
      city: 'Paris',
      countryCode: 'FR',
      emailVerified: false,
      canUseVpn: false,
    );

    test('an unconfirmed address is shown, kept and can be resent', () async {
      final _FakePreferences preferences = _FakePreferences();
      final h = await _signedInHarness(
        withProfile: unconfirmed(),
        withPreferences: preferences,
      );
      addTearDown(h.close);
      expect(h.controller.mayNeedEmailVerification, isTrue);
      expect(preferences.verificationNeeded['user-a'], isTrue);
      var resent = 0;
      h.api.hooks['resendVerification'] = () async {
        resent += 1;
      };
      await h.controller.resendVerification();
      expect(resent, 1);
      expect(h.controller.notice?.arguments['code'], 'verification_email_sent');
    });

    test('a confirmed address shows nothing', () async {
      final h = await _signedInHarness();
      addTearDown(h.close);
      expect(h.controller.mayNeedEmailVerification, isFalse);
    });

    test('a confirmation since the last launch clears only that account’s '
        'reminder', () async {
      final preferences = _FakePreferences();
      preferences.verificationNeeded.addAll({'user-a': true, 'user-b': true});
      final h = await _restoredHarness(events: [], preferences: preferences);
      addTearDown(h.close);
      expect(h.controller.profile?.emailVerified, isTrue);
      expect(h.controller.mayNeedEmailVerification, isFalse);
      expect(preferences.verificationNeeded, {'user-a': false, 'user-b': true});

      await h.controller.signOut();
      h.api
        ..loginResult = _session('session-b')
        ..profilesByToken['session-b'] = const UserProfile(
          userId: 'user-b',
          emailVerified: false,
        );
      expect(
        await h.controller.signIn(email: 'b@example.test', password: 'fixture'),
        isTrue,
      );
      expect(h.controller.profile?.userId, 'user-b');
      expect(h.controller.mayNeedEmailVerification, isTrue);
      expect(preferences.verificationNeeded, {'user-a': false, 'user-b': true});
    });

    test('a personal profile refreshed after an access change clears the '
        'reminder only once verification is confirmed', () async {
      final preferences = _FakePreferences();
      final h = await _signedInHarness(
        withPreferences: preferences,
        withProfile: const UserProfile(
          userId: 'user-a',
          canUseVpn: false,
          emailVerified: false,
        ),
      );
      addTearDown(h.close);
      expect(h.controller.mayNeedEmailVerification, isTrue);
      expect(preferences.verificationNeeded['user-a'], isTrue);

      h.api.profilesByToken['session-a'] = const UserProfile(
        userId: 'user-a',
        canUseVpn: false,
      );
      expect(await h.controller.refreshGuestAccount(), isTrue);
      expect(h.controller.mayNeedEmailVerification, isTrue);
      expect(preferences.verificationNeeded['user-a'], isTrue);

      h.api.profilesByToken['session-a'] = _profile('user-a');
      expect(await h.controller.refreshGuestAccount(), isTrue);
      expect(h.controller.profile?.hasVerifiedEmail, isTrue);
      expect(h.controller.mayNeedEmailVerification, isFalse);
      expect(preferences.verificationNeeded['user-a'], isFalse);
    });

    test(
      'a reminder that cannot be cleared does not block a verified account',
      () async {
        final preferences = _FakePreferences()..failVerificationWrite = true;
        preferences.verificationNeeded['user-a'] = true;
        final h = await _restoredHarness(events: [], preferences: preferences);
        addTearDown(h.close);
        expect(h.controller.isSignedIn, isTrue);
        expect(h.controller.mayNeedEmailVerification, isFalse);
        expect(preferences.verificationNeeded['user-a'], isTrue);
      },
    );

    test(
      'a profile without a confirmation status keeps the stored reminder',
      () async {
        final preferences = _FakePreferences();
        preferences.verificationNeeded['user-a'] = true;
        final h = await _restoredHarness(
          events: [],
          preferences: preferences,
          prepare: (api, _, _) {
            api.profilesByToken['session-a'] = const UserProfile(
              userId: 'user-a',
            );
          },
        );
        addTearDown(h.close);
        expect(h.controller.profile?.emailVerified, isNull);
        expect(h.controller.mayNeedEmailVerification, isTrue);
        expect(preferences.verificationNeeded['user-a'], isTrue);
      },
    );

    test(
      'the server refusing an unconfirmed address shows the confirmation',
      () async {
        final h = await _signedInHarness();
        addTearDown(h.close);
        expect(h.controller.mayNeedEmailVerification, isFalse);
        h.api.registerDeviceFailures.add(
          const ApiException(
            statusCode: 403,
            errorCode: 'email_verification_required',
          ),
        );
        await h.controller.connect();
        expect(
          h.controller.notice?.arguments['code'],
          'email_verification_required',
        );
        expect(h.controller.mayNeedEmailVerification, isTrue);
      },
    );
  });
}

class _ForeignVpnTunnel extends _FakeTunnel implements ForeignVpnProbe {
  bool active = true;
  Object? failure;
  int probes = 0;

  @override
  Future<bool> anotherVpnActive() async {
    probes += 1;
    final Object? error = failure;
    if (error != null) throw error;
    return active;
  }
}

class _ReviewTunnel extends _FakeTunnel implements InAppReviewGateway {
  String? reviewRecord;
  int reviewRequests = 0;
  bool reviewLaunched = true;

  @override
  Future<String?> readReviewPromptState() async => reviewRecord;

  @override
  Future<void> writeReviewPromptState(String value) async =>
      reviewRecord = value;

  @override
  Future<bool> requestInAppReview() async {
    reviewRequests += 1;
    return reviewLaunched;
  }
}

VpnAppController _controller({
  required _FakeApi api,
  required _FakeSessionStore store,
  required _FakePreferences preferences,
  required _FakeTunnel tunnel,
  Future<void> Function(Duration)? migrationDelay,
  Future<void> Function(Duration)? stealthDelay,
}) => VpnAppController(
  api: api,
  sessionStore: store..tunnel = tunnel,
  preferences: preferences,
  tunnel: tunnel,
  migrationDelay: migrationDelay,
  stealthDelay: stealthDelay,
);

Future<_SignedInHarness> _signedInHarness({
  _FakeTunnel? withTunnel,
  UserProfile? withProfile,
  _FakePreferences? withPreferences,
}) async {
  final _FakeApi api = _FakeApi()
    ..loginResult = _session('session-a')
    ..profilesByToken['session-a'] = withProfile ?? _profile('user-a')
    ..deviceListResult = const DeviceList(limit: 2, devices: <VpnDevice>[])
    ..deviceConfiguration = _wireGuardConfiguration
    ..openVpnActivation = _openVpnActivation();
  final _FakeSessionStore store = _FakeSessionStore();
  final _FakeTunnel tunnel = withTunnel ?? _FakeTunnel();
  final VpnAppController controller = _controller(
    api: api,
    store: store,
    preferences: withPreferences ?? _FakePreferences(),
    tunnel: tunnel,
  );
  await controller.initialize();
  expect(
    await controller.signIn(email: 'client@example.test', password: 'secret'),
    isTrue,
  );
  return _SignedInHarness(
    api: api,
    store: store,
    tunnel: tunnel,
    controller: controller,
  );
}

Future<_RestoredHarness> _restoredHarness({
  required List<String> events,
  void Function(_FakeApi, _FakeSessionStore, _FakeTunnel)? prepare,
  Future<void> Function(Duration)? migrationDelay,
  _FakePreferences? preferences,
  _FakeTunnel? withTunnel,
  _FakeSessionStore? withStore,
}) async {
  final _FakeApi api = _FakeApi(events: events)
    ..profilesByToken['session-a'] = _profile('user-a')
    ..deviceListResult = _devices('device-current');
  final _FakeSessionStore store =
      (withStore ?? _FakeSessionStore(events: events))
        ..storedSession = _session('session-a')
        ..deviceIds['user-a'] = 'device-current';
  final _FakeTunnel tunnel = withTunnel ?? _FakeTunnel(events: events);
  prepare?.call(api, store, tunnel);
  final VpnAppController controller = _controller(
    api: api,
    store: store,
    preferences: preferences ?? _FakePreferences(),
    tunnel: tunnel,
    migrationDelay: migrationDelay,
  );
  await controller.initialize();
  return _RestoredHarness(
    api: api,
    store: store,
    tunnel: tunnel,
    controller: controller,
  );
}

Future<_RestoredHarness> _blockedMigrationHarness({
  Future<void> Function(Duration)? migrationDelay,
}) => _restoredHarness(
  events: [],
  migrationDelay: migrationDelay,
  prepare: (api, store, tunnel) {
    store.migrations['user-a/device-current'] = _locationMigration(
      status: LocationMigrationStatus.blocked,
    );
  },
);

// A restoration that finds [running] beside a pending migration: its follow
// is held (B1), with nothing stopped or polled. The server then answers
// ready, and the device list shows the device at its target.
Future<_RestoredHarness> _heldMigrationHarness(
  VpnRuntimeState running, {
  _FakeTunnel? withTunnel,
}) async {
  final _RestoredHarness h = await _restoredHarness(
    events: <String>[],
    migrationDelay: (_) => Future<void>.value(),
    withTunnel: withTunnel,
    prepare: (api, store, tunnel) {
      tunnel.state = running;
      store.migrations['user-a/device-current'] = _locationMigration(
        status: LocationMigrationStatus.draining,
      );
      api.listDeviceResults.add(_devices('device-current'));
      api.deviceListResult = _devices(
        'device-current',
        location: _frankfurt02,
      );
      api.migrationPollResults.add(
        _locationMigration(status: LocationMigrationStatus.ready),
      );
    },
  );
  addTearDown(h.close);
  await pumpEventQueue();
  expect(h.tunnel.disconnectCalls, 0);
  expect(h.api.migrationPollCalls, isEmpty);
  expect(h.controller.isLocationMigrationPending, isTrue);
  return h;
}

// The held migration was followed once, to its end, and nothing connected.
void _expectHeldMigrationFollowed(_RestoredHarness h) {
  expect(h.api.migrationPollCalls, hasLength(1));
  expect(h.controller.locationMigration, isNull);
  expect(h.store.migrations, isEmpty);
  expect(h.controller.currentDevice?.location?.id, _frankfurt02.id);
  expect(h.controller.isConnecting, isFalse);
  expect(h.tunnel.openVpnConnections, isEmpty);
  expect(h.tunnel.wireGuardConnections, isEmpty);
}

class _SignedInHarness {
  const _SignedInHarness({
    required this.api,
    required this.store,
    required this.tunnel,
    required this.controller,
  });

  final _FakeApi api;
  final _FakeSessionStore store;
  final _FakeTunnel tunnel;
  final VpnAppController controller;

  Future<void> close() async {
    controller.dispose();
    await tunnel.close();
  }
}

class _RestoredHarness {
  const _RestoredHarness({
    required this.api,
    required this.store,
    required this.tunnel,
    required this.controller,
  });

  final _FakeApi api;
  final _FakeSessionStore store;
  final _FakeTunnel tunnel;
  final VpnAppController controller;

  Future<void> close() async {
    controller.dispose();
    await tunnel.close();
  }
}

class _FakeApi implements VpnApiRepository {
  _FakeApi({List<String>? events}) : _events = events ?? <String>[];

  final List<String> _events;
  final Map<String, UserProfile> profilesByToken = <String, UserProfile>{};
  final List<String> meTokens = <String>[];
  final List<_RegisterDeviceCall> registerDeviceCalls = <_RegisterDeviceCall>[];
  final List<_OpenVpnProfileCall> createOpenVpnCalls = <_OpenVpnProfileCall>[];
  final List<_LocationMigrationCall> startMigrationCalls =
      <_LocationMigrationCall>[];
  final List<_LocationMigrationPollCall> migrationPollCalls =
      <_LocationMigrationPollCall>[];
  final List<String> revokeDeviceIds = <String>[];
  final List<String> revokeOpenVpnProfileIds = <String>[];
  final List<String> listDeviceTokens = <String>[];
  final List<DeviceList> listDeviceResults = <DeviceList>[];
  final List<(String, bool)> ipRequests = [];
  final List<(String, String)> csrRequests = [];
  final Map<String, List<ApiFailure>> ipFailures = {};
  ApiFailure? locationsFailure;
  int renewOpenVpnCalls = 0;
  final Map<String, Future<void> Function()> hooks = {};
  final List<String> logoutTokens = [];
  Future<void> pause(String method) async {
    await hooks[method]?.call();
  }

  List<Location> locationsResult = const <Location>[_frankfurt];
  DeviceList deviceListResult = const DeviceList(
    limit: 2,
    devices: <VpnDevice>[],
  );
  AuthSession loginResult = AuthSession(
    accessToken: 'session-a',
    expiresAt: DateTime.utc(2099, 1, 1),
  );
  DeviceConfiguration deviceConfiguration = _wireGuardConfiguration;
  OpenVpnActivation openVpnActivation = _openVpnActivation();
  ApiFailure? loginFailure;
  ApiFailure? listDevicesFailure;
  ApiFailure? registerDeviceFailure;
  final List<ApiFailure> registerDeviceFailures = <ApiFailure>[];
  ApiFailure? revokeDeviceFailure;
  ApiFailure? revokeOpenVpnProfileFailure;
  ApiFailure? createOpenVpnFailure;
  ApiFailure? renewOpenVpnFailure;
  ApiFailure? startMigrationFailure;
  ApiFailure? getMigrationFailure;
  DeviceLocationMigration migrationStartResult = _locationMigration(
    status: LocationMigrationStatus.ready,
  );
  final List<DeviceLocationMigration> migrationPollResults =
      <DeviceLocationMigration>[];

  @override
  Future<void> confirmPasswordReset({
    required String token,
    required String password,
  }) async {}

  @override
  Future<OpenVpnActivation> createOpenVpnProfile({
    required String token,
    required String deviceId,
    required String csrPem,
    bool requestIpv6 = false,
  }) async {
    await pause('createOpenVpnProfile');
    ipRequests.add(('createOpenVpnProfile', requestIpv6));
    csrRequests.add(('createOpenVpnProfile', csrPem));
    if (ipFailures['createOpenVpnProfile']?.isNotEmpty == true) {
      throw ipFailures['createOpenVpnProfile']!.removeAt(0);
    }
    createOpenVpnCalls.add(
      _OpenVpnProfileCall(token: token, deviceId: deviceId, csrPem: csrPem),
    );
    _throwIf(createOpenVpnFailure);
    return openVpnActivation;
  }

  @override
  Future<DeviceProfiles> deviceProfiles({
    required String token,
    required String deviceId,
  }) async =>
      DeviceProfiles(deviceId: deviceId, profiles: const <VpnProfile>[]);

  @override
  Future<List<Location>> locations() async {
    await pause('locations');
    _throwIf(locationsFailure);
    return locationsResult;
  }

  @override
  Future<AuthSession> login({
    required String email,
    required String password,
  }) async {
    await pause('login');
    _throwIf(loginFailure);
    return loginResult;
  }

  @override
  Future<void> logout(String token) async {
    logoutTokens.add(token);
    await pause('logout');
  }

  @override
  Future<DeviceList> listDevices(String token) async {
    await pause('listDevices');
    listDeviceTokens.add(token);
    _throwIf(listDevicesFailure);
    return listDeviceResults.isNotEmpty
        ? listDeviceResults.removeAt(0)
        : deviceListResult;
  }

  @override
  Future<DeviceLocationMigration> startLocationMigration({
    required String token,
    required String deviceId,
    required String locationId,
  }) async {
    await pause('startLocationMigration');
    startMigrationCalls.add(
      _LocationMigrationCall(
        token: token,
        deviceId: deviceId,
        locationId: locationId,
      ),
    );
    _events.add('api.startMigration:$deviceId');
    _throwIf(startMigrationFailure);
    return migrationStartResult;
  }

  @override
  Future<DeviceLocationMigration> getLocationMigration({
    required String token,
    required String deviceId,
    required String migrationId,
  }) async {
    await pause('getLocationMigration');
    migrationPollCalls.add(
      _LocationMigrationPollCall(
        token: token,
        deviceId: deviceId,
        migrationId: migrationId,
      ),
    );
    _throwIf(getMigrationFailure);
    return migrationPollResults.isNotEmpty
        ? migrationPollResults.removeAt(0)
        : migrationStartResult;
  }

  @override
  Future<UserProfile> me(String token) async {
    await pause('me');
    meTokens.add(token);
    final UserProfile? profile = profilesByToken[token];
    if (profile == null) {
      throw StateError('Profil de test manquant pour $token');
    }
    return profile;
  }

  @override
  Future<RegistrationResult> register(RegisterAccountRequest request) async =>
      RegistrationResult(
        accessToken: loginResult.accessToken,
        expiresAt: loginResult.expiresAt,
        verificationEmailSent: true,
      );

  @override
  Future<DeviceConfiguration> registerDevice({
    required String token,
    required String name,
    required String publicKey,
    required String locationId,
    bool requestIpv6 = false,
  }) async {
    await pause('registerDevice');
    ipRequests.add(('registerDevice', requestIpv6));
    if (ipFailures['registerDevice']?.isNotEmpty == true) {
      throw ipFailures['registerDevice']!.removeAt(0);
    }
    registerDeviceCalls.add(
      _RegisterDeviceCall(
        token: token,
        name: name,
        publicKey: publicKey,
        locationId: locationId,
      ),
    );
    if (registerDeviceFailures.isNotEmpty) {
      throw registerDeviceFailures.removeAt(0);
    }
    _throwIf(registerDeviceFailure);
    return deviceConfiguration;
  }

  @override
  Future<OpenVpnActivation> renewOpenVpnProfile({
    required String token,
    required String deviceId,
    required String csrPem,
    bool requestIpv6 = false,
  }) async {
    await pause('renewOpenVpnProfile');
    ipRequests.add(('renewOpenVpnProfile', requestIpv6));
    csrRequests.add(('renewOpenVpnProfile', csrPem));
    if (ipFailures['renewOpenVpnProfile']?.isNotEmpty == true) {
      throw ipFailures['renewOpenVpnProfile']!.removeAt(0);
    }
    renewOpenVpnCalls += 1;
    _throwIf(renewOpenVpnFailure);
    return openVpnActivation;
  }

  @override
  Future<void> requestPasswordReset(String email) async {}

  @override
  Future<void> resendVerification(String token) async {
    await pause('resendVerification');
  }

  @override
  Future<void> revokeDevice({
    required String token,
    required String deviceId,
  }) async {
    await pause('revokeDevice');
    revokeDeviceIds.add(deviceId);
    _events.add('api.revoke:$deviceId');
    _throwIf(revokeDeviceFailure);
  }

  @override
  Future<void> revokeOpenVpnProfile({
    required String token,
    required String deviceId,
  }) async {
    await pause('revokeOpenVpnProfile');
    revokeOpenVpnProfileIds.add(deviceId);
    _events.add('api.revokeOpenVpn:$deviceId');
    _throwIf(revokeOpenVpnProfileFailure);
  }

  @override
  Future<UserProfile> updateMe({
    required String token,
    required UpdateProfileRequest request,
  }) async => me(token);

  @override
  Future<bool> verifyEmail(String token) async => true;

  void _throwIf(ApiFailure? failure) {
    if (failure != null) throw failure;
  }
}

class _HeldRenewalSessionStore extends _FakeSessionStore
    implements SessionRenewalStore {
  final release = Completer<void>();
  bool refreshing = false;

  @override
  Future<SessionRenewal> upgradeSession({required String userId}) async {
    storedSession = AuthSession(
      accessToken: storedSession!.accessToken,
      expiresAt: DateTime.now().toUtc().add(const Duration(minutes: 2)),
    );
    return SessionRenewal(renewable: true, session: storedSession!);
  }

  @override
  Future<SessionRenewal> ensureFreshSession({
    String? userId,
    bool force = false,
    String? refusedAccessToken,
  }) async {
    refreshing = true;
    await release.future;
    storedSession = _session('rotated');
    return SessionRenewal(renewable: true, session: storedSession!);
  }

  @override
  Future<bool> logoutSession({
    String? userId,
    String? accessToken,
    SessionEndCause? deletion,
  }) async =>
      true;
}

class _FakeSessionStore implements SecureSessionStore {
  _FakeSessionStore({List<String>? events}) : _events = events ?? <String>[];

  final List<String> _events;
  AuthSession? storedSession;
  final Map<String, String> deviceIds = <String, String>{};
  final Map<String, DeviceLocationMigration> migrations =
      <String, DeviceLocationMigration>{};
  final List<String> clearedMigrations = [];
  final List<String> readDeviceUsers = <String>[];
  final List<String> clearedDeviceUsers = <String>[];
  final List<String?> sessionWriteUsers = <String?>[];
  int clearSessionCalls = 0;
  _FakeTunnel? tunnel;
  bool failClear = false;
  Completer<void>? clearEntered;
  Completer<void>? clearRelease;
  Future<void> Function()? beforeWrite;
  Object? readFailure;
  final Map<String, Future<void> Function()> hooks = {};

  @override
  Future<void> clearCurrentDeviceId({required String userId}) async {
    clearedDeviceUsers.add(userId);
    deviceIds.remove(userId);
    _events.add('store.clearDevice:$userId');
  }

  @override
  Future<void> clearLocationMigration({
    required String userId,
    required String deviceId,
  }) async {
    await hooks['clearLocationMigration']?.call();
    clearedMigrations.add('$userId/$deviceId');
    migrations.remove('$userId/$deviceId');
  }

  @override
  Future<SessionTerminationResult> clearSession({bool expired = false}) async {
    clearSessionCalls += 1;
    clearEntered?.complete();
    if (clearRelease != null) await clearRelease!.future;
    String? stopError;
    try {
      await tunnel?.disconnect();
    } on NativeVpnException catch (error) {
      stopError = error.code;
    }
    if (!failClear) storedSession = null;
    return SessionTerminationResult(
      tunnelStopped: stopError == null,
      sessionCleared: !failClear,
      stopError: stopError,
      storageError: failClear ? 'secure_storage_write_failed' : null,
    );
  }

  @override
  Future<String?> readCurrentDeviceId({required String userId}) async {
    readDeviceUsers.add(userId);
    final value = deviceIds[userId];
    await hooks['readCurrentDevice']?.call();
    return value;
  }

  @override
  Future<DeviceLocationMigration?> readLocationMigration({
    required String userId,
    required String deviceId,
  }) async {
    final value = migrations['$userId/$deviceId'];
    await hooks['readLocationMigration']?.call();
    return value;
  }

  @override
  Future<AuthSession?> readSession() async {
    final value = storedSession;
    await hooks['readSession']?.call();
    if (readFailure != null) throw readFailure!;
    return value;
  }

  @override
  Future<void> writeCurrentDeviceId({
    required String userId,
    required String deviceId,
  }) async {
    deviceIds[userId] = deviceId;
  }

  @override
  Future<void> writeLocationMigration({
    required String userId,
    required DeviceLocationMigration migration,
  }) async {
    migrations['$userId/${migration.deviceId}'] = migration;
  }

  @override
  Future<void> writeSession(AuthSession session, {String? userId}) async {
    if (beforeWrite != null) await beforeWrite!();
    storedSession = session;
    sessionWriteUsers.add(userId);
  }
}

class _FakePreferences implements AppPreferenceStore {
  String? themeMode;
  String? locale;
  String? selectedProtocol;
  String? selectedLocation;
  final Map<String, bool> verificationNeeded = <String, bool>{};
  bool failVerificationWrite = false;

  @override
  Future<String?> readLocale() async => locale;

  @override
  Future<String?> readSelectedLocation() async => selectedLocation;

  @override
  Future<String?> readSelectedProtocol() async => selectedProtocol;

  @override
  Future<String?> readThemeMode() async => themeMode;

  @override
  Future<bool?> readVerificationNeeded({required String userId}) async =>
      verificationNeeded[userId];

  @override
  Future<void> writeLocale(String? languageCode) async {
    locale = languageCode;
  }

  @override
  Future<void> writeSelectedLocation(String value) async {
    selectedLocation = value;
  }

  @override
  Future<void> writeSelectedProtocol(String value) async {
    selectedProtocol = value;
  }

  @override
  Future<void> writeThemeMode(String value) async {
    themeMode = value;
  }

  @override
  Future<void> writeVerificationNeeded({
    required String userId,
    required bool value,
  }) async {
    if (failVerificationWrite) {
      throw const NativeVpnException('secure_storage_write_failed');
    }
    verificationNeeded[userId] = value;
  }
}

class _FakeTunnel implements VpnTunnelGateway, VpnSystemProtectionGateway {
  _FakeTunnel({List<String>? events}) : _events = events ?? <String>[];

  final List<String> _events;
  final StreamController<VpnRuntimeState> _stateEvents =
      StreamController<VpnRuntimeState>.broadcast();
  final List<_WireGuardConnection> wireGuardConnections =
      <_WireGuardConnection>[];
  final List<_OpenVpnConnection> openVpnConnections = <_OpenVpnConnection>[];
  final List<_OpenVpnCsrCall> openVpnCsrCalls = <_OpenVpnCsrCall>[];
  final List<String> wireGuardKeyAccounts = <String>[];
  final List<String> clearedAccountIds = <String>[];
  final List<String?> clearedExpectedDeviceIds = <String?>[];
  final List<String> clearedOpenVpnIdentities = <String>[];
  VpnRuntimeState state = const VpnRuntimeState(phase: VpnRuntimePhase.idle);
  bool permissionGranted = true;
  String wireGuardPublicKey = 'wireguard-public-key-only';
  String openVpnCsr = 'public-p256-csr-only';
  int permissionCalls = 0;
  int disconnectCalls = 0;
  int disconnectByUserCalls = 0;
  bool userDisconnectOpensSettings = false;
  int openVpnSettingsCalls = 0;
  // A device without Android's VPN settings (some Android TV builds): they
  // cannot open, and native code's own stop is then made in the app.
  bool vpnSettingsUnavailable = false;
  final List<String> preparedTunnelRequests = <String>[];
  SystemVpnProtection systemProtection = const SystemVpnProtection();
  int revokedIdentityGeneration = 0;
  OpenVpnRevocationResult? pendingRevocation;
  OpenVpnRevocationResult? cleanupResult;
  final List<String> revocationCleanupCalls = [];
  @override
  Future<OpenVpnRevocationResult?> getOpenVpnRevocation({
    required String accountId,
    required String deviceId,
  }) async {
    await pause('getOpenVpnRevocation');
    return pendingRevocation?.accountId == accountId &&
            pendingRevocation?.deviceId == deviceId
        ? pendingRevocation
        : null;
  }

  @override
  Future<OpenVpnRevocationResult> cleanRevokedOpenVpnIdentity({
    required String accountId,
    required String deviceId,
    required String csrSha256,
  }) async {
    revocationCleanupCalls.add('$accountId/$deviceId/$csrSha256');
    await pause('cleanRevokedOpenVpnIdentity');
    if (cleanupResult != null) return pendingRevocation = cleanupResult!;
    if (csrSha256 != sha256.convert(utf8.encode(openVpnCsr)).toString() &&
        pendingRevocation?.csrSha256 != csrSha256) {
      return OpenVpnRevocationResult(
        accountId: accountId,
        deviceId: deviceId,
        csrSha256: csrSha256,
        stale: true,
      );
    }
    await clearOpenVpnIdentity(accountId: accountId, deviceId: deviceId);
    openVpnCsr = 'new-revocation-csr-${++revokedIdentityGeneration}';
    openVpnCertificateStatus = const OpenVpnCertificateStatus(
      phase: OpenVpnCertificatePhase.missing,
      renewalPending: false,
    );
    pendingRevocation = null;
    return OpenVpnRevocationResult(
      accountId: accountId,
      deviceId: deviceId,
      csrSha256: csrSha256,
      tunnelStopped: true,
      identityCleared: true,
      tileCleared: true,
      markerCleared: true,
    );
  }

  final Map<String, Future<void> Function()> hooks = {};
  Future<void> pause(String method) async {
    await hooks[method]?.call();
  }

  NativeVpnException? openVpnFailure;
  NativeVpnException? disconnectFailure;
  OpenVpnCertificateStatus openVpnCertificateStatus =
      const OpenVpnCertificateStatus(
        phase: OpenVpnCertificatePhase.missing,
        renewalPending: false,
      );

  @override
  Stream<VpnRuntimeState> get states => _stateEvents.stream;

  @override
  Future<void> clearAccountIdentity({
    required String accountId,
    required String? expectedDeviceId,
  }) async {
    clearedAccountIds.add(accountId);
    clearedExpectedDeviceIds.add(expectedDeviceId);
    _events.add('tunnel.clear:$accountId');
    wireGuardPublicKey = 'replacement-wireguard-public-key-only';
    openVpnCsr = 'replacement-public-p256-csr-only';
    await pause('clearAccountIdentity');
  }

  String? _pendingRelease;

  String _releaseId(String accountId, String deviceId) =>
      sha256.convert(utf8.encode('$accountId/$deviceId/$openVpnCsr')).toString();

  @override
  Future<String> markOpenVpnRelease({
    required String accountId,
    required String deviceId,
  }) async {
    await pause('markOpenVpnRelease');
    return _pendingRelease = _releaseId(accountId, deviceId);
  }

  @override
  Future<void> clearReleasedOpenVpnIdentity({
    required String accountId,
    required String deviceId,
    required String releaseId,
  }) async {
    if (_pendingRelease != releaseId ||
        _releaseId(accountId, deviceId) != releaseId) {
      return;
    }
    await clearOpenVpnIdentity(accountId: accountId, deviceId: deviceId);
  }

  Future<void> clearOpenVpnIdentity({
    required String accountId,
    required String deviceId,
  }) async {
    _pendingRelease = null;
    clearedOpenVpnIdentities.add('$accountId/$deviceId');
    _events.add('tunnel.clearOpenVpn:$accountId/$deviceId');
    openVpnCsr = 'replacement-public-p256-csr-only';
  }

  Future<void> close() => _stateEvents.close();

  void emitConnected(VpnProtocol protocol) {
    state = VpnRuntimeState(
      phase: VpnRuntimePhase.connected,
      protocol: protocol,
    );
    _stateEvents.add(state);
  }

  void emitState(VpnRuntimeState next) {
    state = next;
    _stateEvents.add(next);
  }

  @override
  Future<void> connectOpenVpn({
    required String accountId,
    required OpenVpnActivation activation,
    required Location location,
    bool preserveExistingCertificate = false,
    bool renewal = false,
  }) async {
    openVpnConnections.add(
      _OpenVpnConnection(
        accountId: accountId,
        activation: activation,
        location: location,
        preserveExistingCertificate: preserveExistingCertificate,
        renewal: renewal,
      ),
    );
    final NativeVpnException? failure = openVpnFailure;
    if (failure != null) throw failure;
    await pause('connectOpenVpn');
  }

  @override
  Future<void> connectWireGuard({
    required String accountId,
    required DeviceConfiguration configuration,
    required Location location,
  }) async {
    wireGuardConnections.add(
      _WireGuardConnection(accountId: accountId, configuration: configuration),
    );
    await pause('connectWireGuard');
  }

  @override
  Future<void> disconnect() async {
    disconnectCalls += 1;
    await pause('disconnect');
    _events.add('tunnel.disconnect');
    final NativeVpnException? failure = disconnectFailure;
    if (failure != null) throw failure;
    state = const VpnRuntimeState(phase: VpnRuntimePhase.idle);
  }

  @override
  Future<void> disconnectByUser() async {
    disconnectByUserCalls += 1;
    if (userDisconnectOpensSettings && !vpnSettingsUnavailable) {
      openVpnSettingsCalls += 1;
      return;
    }
    await disconnect();
  }

  @override
  Future<String> getOrCreateOpenVpnCsr({
    required String accountId,
    required String deviceId,
    bool renewal = false,
    bool replacePending = false,
  }) async {
    await pause('getOrCreateOpenVpnCsr');
    openVpnCsrCalls.add(
      _OpenVpnCsrCall(
        accountId: accountId,
        deviceId: deviceId,
        renewal: renewal,
        replacePending: replacePending,
      ),
    );
    // As native code: a replaced renewal key has a CSR of its own.
    if (replacePending) openVpnCsr = 'new-key-${++replacedRenewalKeys}-csr';
    return openVpnCsr;
  }

  int replacedRenewalKeys = 0;

  final List<String> certificateStatusReads = <String>[];

  /// The native deadline of OpenVPN profile requests, in seconds from now,
  /// as getOpenVpnCertificateStatus reports it (null: requests allowed).
  int? openVpnRetryAfterSeconds;

  /// deferOpenVpnProfileRequests calls: "account/device seconds".
  final List<String> deferredOpenVpnRequests = <String>[];

  @override
  Future<void> deferOpenVpnProfileRequests({
    required String accountId,
    required String deviceId,
    required int retryAfterSeconds,
  }) async {
    deferredOpenVpnRequests.add('$accountId/$deviceId $retryAfterSeconds');
    openVpnRetryAfterSeconds = retryAfterSeconds;
  }

  // No await without a hook: the answer keeps its place among the microtasks.
  @override
  Future<OpenVpnCertificateStatus> getOpenVpnCertificateStatus({
    required String accountId,
    required String deviceId,
  }) async {
    certificateStatusReads.add('$accountId/$deviceId');
    final Future<void> Function()? hook = hooks['getOpenVpnCertificateStatus'];
    if (hook != null) await hook();
    final OpenVpnCertificateStatus status = openVpnCertificateStatus;
    final int? retryAfter = openVpnRetryAfterSeconds;
    final release = _pendingRelease;
    if (retryAfter == null && release == null) return status;
    return OpenVpnCertificateStatus(
      phase: status.phase,
      notAfter: status.notAfter,
      renewalPending: status.renewalPending,
      retryAfterSeconds: retryAfter ?? status.retryAfterSeconds,
      pendingRelease: release == _releaseId(accountId, deviceId) ? release : null,
    );
  }

  @override
  Future<String> getOrCreateWireGuardPublicKey({
    required String accountId,
  }) async {
    await pause('getOrCreateWireGuardPublicKey');
    wireGuardKeyAccounts.add(accountId);
    return wireGuardPublicKey;
  }

  int getStateCalls = 0;

  @override
  Future<VpnRuntimeState> getState() async {
    getStateCalls += 1;
    return state;
  }

  @override
  Future<SystemVpnProtection> getSystemVpnProtection() async =>
      systemProtection;

  @override
  Future<void> openVpnSettings() async {
    openVpnSettingsCalls += 1;
    await pause('openVpnSettings');
    if (vpnSettingsUnavailable) {
      throw const NativeVpnException('vpn_settings_unavailable');
    }
  }

  @override
  Future<void> prepareTunnelRequest({required String accountId}) async {
    preparedTunnelRequests.add(accountId);
    await pause('prepareTunnelRequest');
  }

  @override
  Future<bool> requestVpnPermission() async {
    await pause('requestVpnPermission');
    permissionCalls += 1;
    return permissionGranted;
  }
}

class _RegisterDeviceCall {
  const _RegisterDeviceCall({
    required this.token,
    required this.name,
    required this.publicKey,
    required this.locationId,
  });

  final String token;
  final String name;
  final String publicKey;
  final String locationId;
}

class _OpenVpnProfileCall {
  const _OpenVpnProfileCall({
    required this.token,
    required this.deviceId,
    required this.csrPem,
  });

  final String token;
  final String deviceId;
  final String csrPem;
}

class _OpenVpnCsrCall {
  const _OpenVpnCsrCall({
    required this.accountId,
    required this.deviceId,
    required this.renewal,
    this.replacePending = false,
  });

  final String accountId;
  final String deviceId;
  final bool renewal;
  final bool replacePending;
}

class _LocationMigrationCall {
  const _LocationMigrationCall({
    required this.token,
    required this.deviceId,
    required this.locationId,
  });

  final String token;
  final String deviceId;
  final String locationId;
}

class _LocationMigrationPollCall {
  const _LocationMigrationPollCall({
    required this.token,
    required this.deviceId,
    required this.migrationId,
  });

  final String token;
  final String deviceId;
  final String migrationId;
}

class _WireGuardConnection {
  const _WireGuardConnection({
    required this.accountId,
    required this.configuration,
  });

  final String accountId;
  final DeviceConfiguration configuration;
}

class _OpenVpnConnection {
  const _OpenVpnConnection({
    required this.accountId,
    required this.activation,
    required this.location,
    required this.preserveExistingCertificate,
    required this.renewal,
  });

  final String accountId;
  final OpenVpnActivation activation;
  final Location location;
  final bool preserveExistingCertificate;
  final bool renewal;
}
