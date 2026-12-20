import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/api_exception.dart';
import 'package:fuzevpn_ios/core/models.dart';
import 'package:fuzevpn_ios/core/repositories.dart';
import 'package:fuzevpn_ios/features/home/home_shell.dart';
import 'package:fuzevpn_ios/native_vpn_bridge.dart';

// Campagne VM du 28/11/2026, E2 : après un démarrage d'Android du VPN
// permanent sans état prêt, le code natif publie une erreur et garde le
// service VPN d'Android sans tunnel (`host_without_tunnel`). L'app n'offrait
// que « Se connecter » ; elle offre aussi « Se déconnecter », que le code natif
// décide (arrêt dans l'app sur Android 10+, réglages VPN d'Android sur 8 et 9).
// Une erreur qui ne garde aucun service de l'app garde son seul « Se
// connecter ». Sans compte, la page d'accueil offre ce même arrêt.
void main() {
  VpnRuntimeState keptHostError() => VpnRuntimeState.fromWire(
    const <Object?, Object?>{
      'status': 'error',
      'message_code': 'system_vpn_resume_unavailable',
      'host_without_tunnel': true,
      'system_protection': <Object?, Object?>{
        'always_on': null,
        'lockdown': true,
        'resume_state': 'blocked',
        'resume_error': 'system_vpn_resume_unavailable',
      },
    },
  );

  VpnRuntimeState ordinaryError() => VpnRuntimeState.fromWire(
    const <Object?, Object?>{
      'status': 'error',
      'protocol': 'wireguard',
      'message_code': 'wireguard_identity_invalid',
    },
  );

  final Finder hostStop = find.byKey(
    const ValueKey('host-without-tunnel-disconnect'),
  );

  final ios = TargetPlatformVariant.only(TargetPlatform.iOS);
  for (final protocol in ['wireguard', 'amneziawg', 'openvpn', 'stealth']) {
    _hostTest(
      'iOS retries an unconfirmed $protocol stop before another connection',
      (tester, h) async {
        h.api.failure = null;
        final wire = {
          'protocol': protocol == 'stealth' ? 'wireguard' : protocol,
          if (protocol == 'stealth') 'transport': 'stealth',
          'location_id': 'test-location',
          'location_name': 'Paris',
          'connected_at': DateTime.now().millisecondsSinceEpoch,
        };
        final code = protocol == 'openvpn'
            ? 'openvpn_stop_timeout'
            : 'wireguard_stop_timeout';
        h.tunnel.state = VpnRuntimeState.fromWire({
          ...wire,
          'status': 'connected',
        });
        h.tunnel.stopFailure = VpnRuntimeState.fromWire({
          ...wire,
          'status': 'error',
          'message_code': code,
        });
        await _pumpApp(tester, h);
        await _tapVisible(tester, find.text('Se déconnecter'));
        await tester.pumpAndSettle();
        expect(h.tunnel.plainStops, 1);
        expect(h.controller.tunnelState.noTunnelLeft, isFalse);
        expect(h.controller.tunnelState.locationId, 'test-location');
        expect(h.controller.tunnelState.transport, h.tunnel.state.transport);
        expect(h.controller.notice?.messageKey, 'notice.native.message');
        expect(h.controller.notice?.arguments['code'], code);
        expect(find.text('Se connecter'), findsNothing);
        expect(find.text('Réessayer l’arrêt'), findsOneWidget);
        expect(h.controller.canChangeLocation, isFalse);
        expect(h.controller.canSelectProtocol, isFalse);
        await h.controller.changeLocationAndConnect(
          h.controller.locations.single,
          reconnect: true,
        );
        await h.controller.connect();
        expect(h.tunnel.plainStops, 1);
        expect(h.tunnel.preparedRequests, 0);

        h.tunnel.stopFailure = null;
        await _tapVisible(tester, find.text('Réessayer l’arrêt'));
        await tester.pumpAndSettle();
        expect(h.tunnel.plainStops, 2);
        expect(h.tunnel.userStops, 0);
        expect(h.controller.tunnelState.phase, VpnRuntimePhase.idle);
        expect(h.controller.canChangeLocation, isTrue);
        expect(h.controller.canSelectProtocol, isTrue);
        expect(find.text('Réessayer l’arrêt'), findsNothing);
        expect(find.text('Se connecter'), findsOneWidget);
      },
      variant: ios,
    );
  }

  _hostTest(
    'iOS releases the retry when a late event confirms the stop',
    (tester, h) async {
      h.api.failure = null;
      await _pumpApp(tester, h);
      h.tunnel.emit(
        VpnRuntimeState.fromWire(const {
          'status': 'error',
          'protocol': 'wireguard',
          'message_code': 'wireguard_stop_timeout',
          'location_id': 'test-location',
        }),
      );
      await tester.pumpAndSettle();
      expect(find.text('Réessayer l’arrêt'), findsOneWidget);
      h.tunnel.emit(const VpnRuntimeState(phase: VpnRuntimePhase.idle));
      await tester.pumpAndSettle();
      expect(find.text('Se connecter'), findsOneWidget);
      expect(h.controller.canChangeLocation, isTrue);
      expect(h.tunnel.plainStops, 0);
    },
    variant: ios,
  );

  // Audit iOS 2, point 04 : un arrêt depuis Réglages > VPN, ou la fin tardive
  // d'un arrêt non confirmé, arrive désormais du code natif comme `idle`.
  // L'accueil affiche « Déconnecté » sans erreur ; une vraie fin inattendue
  // garde son avis.
  _hostTest(
    'iOS shows a stop from Settings as disconnected, not as a failure',
    (tester, h) async {
      h.api.failure = null;
      h.tunnel.state = VpnRuntimeState.fromWire({
        'status': 'connected',
        'protocol': 'wireguard',
        'location_id': 'test-location',
        'location_name': 'Paris',
        'connected_at': DateTime.now().millisecondsSinceEpoch,
      });
      await _pumpApp(tester, h);
      expect(find.text('Se déconnecter'), findsOneWidget);
      h.tunnel.emit(const VpnRuntimeState(phase: VpnRuntimePhase.idle));
      await tester.pumpAndSettle();
      expect(h.controller.tunnelState.phase, VpnRuntimePhase.idle);
      expect(h.controller.notice, isNull);
      expect(find.text('Se connecter'), findsOneWidget);
      expect(find.text('Réessayer l’arrêt'), findsNothing);
      expect(h.controller.canChangeLocation, isTrue);
      expect(h.tunnel.plainStops, 0);
    },
    variant: ios,
  );

  _hostTest(
    'iOS keeps the notice of a real unexpected provider end',
    (tester, h) async {
      h.api.failure = null;
      h.tunnel.state = VpnRuntimeState.fromWire({
        'status': 'connected',
        'protocol': 'wireguard',
        'location_id': 'test-location',
        'location_name': 'Paris',
        'connected_at': DateTime.now().millisecondsSinceEpoch,
      });
      await _pumpApp(tester, h);
      h.tunnel.emit(
        VpnRuntimeState.fromWire(const {
          'status': 'error',
          'protocol': 'wireguard',
          'message_code': 'tunnel_disconnected',
        }),
      );
      await tester.pumpAndSettle();
      expect(h.controller.tunnelState.phase, VpnRuntimePhase.error);
      expect(h.controller.notice?.messageKey, 'notice.native.message');
      expect(find.text('Se connecter'), findsOneWidget);
      expect(h.controller.canChangeLocation, isTrue);
    },
    variant: ios,
  );

  _hostTest(
    'iOS still offers a connection after an AmneziaWG handshake timeout',
    (tester, h) async {
      h.api.failure = null;
      await _pumpApp(tester, h);
      h.tunnel.emit(
        VpnRuntimeState.fromWire(const {
          'status': 'error',
          'protocol': 'amneziawg',
          'message_code': 'wireguard_handshake_timeout',
        }),
      );
      await tester.pumpAndSettle();
      expect(h.controller.notice?.messageKey, 'connection.amneziaTimeout');
      expect(find.text('Se connecter'), findsOneWidget);
      expect(find.text('Réessayer l’arrêt'), findsNothing);
      expect(h.controller.canChangeLocation, isTrue);
    },
    variant: ios,
  );

  for (final preference in [
    ProtocolPreference.automatic,
    ProtocolPreference.amneziaWg,
  ]) {
    _hostTest(
      'iOS location choices under ${preference.name} with AmneziaWG active',
      (tester, h) async {
        h.api.failure = null;
        h.api.locationsResult = [
          const Location(
            id: 'brussels',
            city: 'Bruxelles',
            countryCode: 'BE',
            displayName: 'Bruxelles',
            supportedProtocols: {VpnProtocol.wireGuard, VpnProtocol.amneziaWg},
          ),
          ...h.api.locationsResult,
        ];
        h.preferences.selectedProtocol = preference.storageValue;
        h.tunnel.state = const VpnRuntimeState(
          phase: VpnRuntimePhase.connected,
          protocol: VpnProtocol.amneziaWg,
          locationId: 'brussels',
          locationName: 'Bruxelles',
        );
        await _pumpApp(tester, h);
        expect(h.controller.protocolPreference, preference);
        expect(h.controller.canChangeLocation, isTrue);
        expect(
          find.descendant(
            of: find.byType(TunnelHero),
            matching: find.text('Protocole · AmneziaWG'),
          ),
          findsOneWidget,
        );
        await tester.tap(find.text('Emplacements'));
        await tester.pumpAndSettle();

        // Paris supports WireGuard and OpenVPN, but not AmneziaWG.
        final automatic = preference == ProtocolPreference.automatic;
        for (final id in ['country-FR', 'city-FR-paris']) {
          final row = find.byKey(ValueKey('select-$id'));
          expect(
            tester.widget<InkWell>(row).onTap != null,
            automatic,
            reason: id,
          );
          await _tapVisible(tester, find.byKey(ValueKey('browse-$id')));
          await tester.pumpAndSettle();
        }
        final server = find.byKey(
          const ValueKey('select-location-test-location'),
        );
        expect(tester.widget<InkWell>(server).onTap != null, automatic);
        if (automatic) {
          await _tapVisible(tester, server);
          await tester.pumpAndSettle();
          expect(
            find.descendant(
              of: find.byKey(const ValueKey('location-change-dialog')),
              matching: find.textContaining('Paris'),
            ),
            findsOneWidget,
          );
        }
        expect(h.tunnel.plainStops, 0);
      },
      variant: ios,
    );
  }

  _hostTest('the home offers both actions for an error that keeps a VPN host', (
    tester,
    h,
  ) async {
    h.api.failure = null;
    h.tunnel.state = keptHostError();
    await _pumpApp(tester, h);
    expect(find.byType(HomeShell), findsOneWidget);
    expect(find.text('Se connecter'), findsOneWidget);
    expect(hostStop, findsOneWidget);
    expect(
      find.descendant(of: hostStop, matching: find.text('Se déconnecter')),
      findsOneWidget,
    );
    await _tapVisible(tester, hostStop);
    await tester.pumpAndSettle();
    // The stop goes to native code (disconnectByUser), which stopped the
    // host in the app here (Android 10+): never Android's settings from Dart.
    expect(h.tunnel.userStops, 1);
    expect(h.tunnel.plainStops, 1);
    expect(h.tunnel.nativeSettings, 0);
    expect(h.tunnel.dartSettings, 0);
    expect(h.controller.tunnelState.phase, VpnRuntimePhase.idle);
    expect(hostStop, findsNothing);
    expect(find.text('Se connecter'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  _hostTest(
    'on Android 8 and 9 native code sends that stop to the VPN settings',
    (tester, h) async {
      h.api.failure = null;
      h.tunnel.state = keptHostError();
      h.tunnel.stopOpensSettings = true;
      await _pumpApp(tester, h);
      await _tapVisible(tester, hostStop);
      await tester.pumpAndSettle();
      expect(h.tunnel.userStops, 1);
      expect(h.tunnel.nativeSettings, 1);
      expect(h.tunnel.dartSettings, 0);
      expect(h.tunnel.plainStops, 0);
      // The host stays: the error is read again, both actions still offered.
      expect(h.controller.tunnelState.phase, VpnRuntimePhase.error);
      expect(hostStop, findsOneWidget);
      expect(find.text('Se connecter'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  _hostTest('an ordinary error keeps only « Se connecter » on the home', (
    tester,
    h,
  ) async {
    h.api.failure = null;
    h.tunnel.state = ordinaryError();
    await _pumpApp(tester, h);
    expect(find.byType(HomeShell), findsOneWidget);
    expect(find.text('Se connecter'), findsOneWidget);
    expect(hostStop, findsNothing);
    expect(find.text('Se déconnecter'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  _hostTest('a failed « Se connecter » from that error keeps the stop', (
    tester,
    h,
  ) async {
    h.api.failure = null;
    h.tunnel.state = keptHostError();
    await _pumpApp(tester, h);
    h.tunnel.prepareFailure = const NativeVpnException(
      'native_operation_failed',
    );
    await _tapVisible(tester, find.text('Se connecter'));
    await tester.pumpAndSettle();
    expect(h.tunnel.preparedRequests, 1);
    expect(h.controller.tunnelState.phase, VpnRuntimePhase.error);
    expect(h.controller.tunnelState.messageCode, 'native_operation_failed');
    // Nothing stopped the host native code keeps: its stop is still offered.
    expect(hostStop, findsOneWidget);
    expect(find.text('Se connecter'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  _hostTest('the host disappears with the event that says it is gone', (
    tester,
    h,
  ) async {
    h.api.failure = null;
    h.tunnel.state = keptHostError();
    await _pumpApp(tester, h);
    expect(hostStop, findsOneWidget);
    // Native code publishes that error again once the host is gone.
    h.tunnel.emit(
      VpnRuntimeState.fromWire(const <Object?, Object?>{
        'status': 'error',
        'message_code': 'system_vpn_resume_unavailable',
      }),
    );
    await tester.pumpAndSettle();
    expect(hostStop, findsNothing);
    expect(find.text('Se connecter'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  final Finder restorationStop = find.byKey(
    const ValueKey('restoration-disconnect-vpn'),
  );

  _hostTest(
    'the offline restoration page offers the stop of a kept VPN host',
    (tester, h) async {
      h.tunnel.state = keptHostError();
      await _pumpApp(tester, h);
      expect(h.controller.hasPendingAccountRestoration, isTrue);
      expect(restorationStop, findsOneWidget);
      await _tapVisible(tester, restorationStop);
      await tester.pumpAndSettle();
      expect(h.tunnel.userStops, 1);
      expect(h.tunnel.nativeSettings, 0);
      expect(h.tunnel.dartSettings, 0);
      expect(h.controller.tunnelState.phase, VpnRuntimePhase.idle);
      expect(restorationStop, findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  _hostTest(
    'the offline restoration page offers no stop for an ordinary error',
    (tester, h) async {
      h.tunnel.state = ordinaryError();
      await _pumpApp(tester, h);
      expect(h.controller.hasPendingAccountRestoration, isTrue);
      expect(restorationStop, findsNothing);
      expect(find.text('Se déconnecter'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  _hostTest(
    'the offline restoration page keeps the stop of an error that may hold '
    'its tunnel',
    (tester, h) async {
      h.tunnel.state = VpnRuntimeState.fromWire(const <Object?, Object?>{
        'status': 'error',
        'protocol': 'openvpn',
        'message_code': 'openvpn_stop_timeout',
        'location_id': 'test-location',
        'location_name': 'Paris',
      });
      await _pumpApp(tester, h);
      expect(h.controller.hasPendingAccountRestoration, isTrue);
      expect(restorationStop, findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  final Finder welcomeStop = find.byKey(
    const ValueKey('welcome-host-without-tunnel-disconnect'),
  );

  // Relecture d'E1-E3 : sans compte (déconnexion du compte, puis
  // redémarrage), l'app montre la page d'accueil, qui n'offrait aucun arrêt
  // du service gardé par le démarrage d'Android du VPN permanent.
  _hostTest('the welcome page offers the stop of a kept VPN host', (
    tester,
    h,
  ) async {
    h.store.session = null;
    h.tunnel.state = keptHostError();
    await _pumpApp(tester, h);
    expect(find.byKey(const ValueKey('welcome-page')), findsOneWidget);
    expect(welcomeStop, findsOneWidget);
    expect(
      find.descendant(of: welcomeStop, matching: find.text('Se déconnecter')),
      findsOneWidget,
    );
    await _tapVisible(tester, welcomeStop);
    await tester.pumpAndSettle();
    expect(h.tunnel.userStops, 1);
    expect(h.tunnel.plainStops, 1);
    expect(h.tunnel.nativeSettings, 0);
    expect(h.tunnel.dartSettings, 0);
    expect(h.controller.tunnelState.phase, VpnRuntimePhase.idle);
    expect(welcomeStop, findsNothing);
    expect(find.byKey(const ValueKey('welcome-page')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  // Après une déconnexion du compte achevée, l'app reste au premier plan et
  // Android démarre son VPN permanent : la portée de la session finie était
  // invalidée, et l'appui sur « Se déconnecter » ne faisait rien.
  _hostTest('after a completed sign-out, the welcome page stop still reaches '
      'native code', (tester, h) async {
    h.api.failure = null;
    await _pumpApp(tester, h);
    expect(find.byType(HomeShell), findsOneWidget);
    await h.controller.signOut();
    await tester.pumpAndSettle();
    expect(h.store.clears, 1);
    expect(h.controller.sessionTermination, isNull);
    expect(find.byKey(const ValueKey('welcome-page')), findsOneWidget);
    h.tunnel.emit(keptHostError());
    await tester.pumpAndSettle();
    expect(welcomeStop, findsOneWidget);
    await _tapVisible(tester, welcomeStop);
    await tester.pumpAndSettle();
    expect(h.tunnel.userStops, 1);
    expect(h.tunnel.plainStops, 1);
    expect(h.tunnel.nativeSettings, 0);
    expect(h.tunnel.dartSettings, 0);
    expect(h.controller.tunnelState.phase, VpnRuntimePhase.idle);
    expect(welcomeStop, findsNothing);
    expect(find.byKey(const ValueKey('welcome-page')), findsOneWidget);
    expect(h.controller.isSignedIn, isFalse);
    expect(tester.takeException(), isNull);
  });

  _hostTest('on Android 8 and 9 the welcome page stop opens the VPN settings', (
    tester,
    h,
  ) async {
    h.store.session = null;
    h.tunnel.state = keptHostError();
    h.tunnel.stopOpensSettings = true;
    await _pumpApp(tester, h);
    await _tapVisible(tester, welcomeStop);
    await tester.pumpAndSettle();
    expect(h.tunnel.userStops, 1);
    expect(h.tunnel.nativeSettings, 1);
    expect(h.tunnel.dartSettings, 0);
    expect(h.tunnel.plainStops, 0);
    // The host stays: the error is read again, its stop still offered (back
    // at the top of the page, which the stop's dismissed notice shifted).
    expect(h.controller.tunnelState.phase, VpnRuntimePhase.error);
    await tester.drag(
      find.byKey(const ValueKey('welcome-scroll')),
      const Offset(0, 600),
    );
    await tester.pumpAndSettle();
    expect(welcomeStop, findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  _hostTest('the welcome page offers no stop for an ordinary error', (
    tester,
    h,
  ) async {
    h.store.session = null;
    h.tunnel.state = ordinaryError();
    await _pumpApp(tester, h);
    expect(find.byKey(const ValueKey('welcome-page')), findsOneWidget);
    expect(welcomeStop, findsNothing);
    expect(find.text('Se déconnecter'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

Future<void> _pumpApp(WidgetTester tester, _HostFixture h) async {
  await h.controller.initialize();
  await tester.pumpWidget(
    FuzeVpnApp(controller: h.controller, autoInitialize: false),
  );
  await tester.pumpAndSettle();
}

Future<void> _tapVisible(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
}

void _hostTest(
  String description,
  Future<void> Function(WidgetTester tester, _HostFixture fixture) body, {
  TestVariant<Object?> variant = const DefaultTestVariant(),
}) {
  testWidgets(description, (tester) async {
    final fixture = _HostFixture();
    try {
      await body(tester, fixture);
    } finally {
      await tester.pumpWidget(const SizedBox.shrink());
      await fixture.dispose();
    }
  }, variant: variant);
}

const _profile = UserProfile(
  userId: 'host-user',
  email: 'user@example.test',
  firstName: 'Test',
  lastName: '',
  phone: '',
  addressLine1: '',
  addressLine2: '',
  postalCode: '',
  city: '',
  countryCode: 'FR',
);

class _HostFixture {
  _HostFixture() {
    controller = VpnAppController(
      api: api,
      sessionStore: store,
      preferences: preferences,
      tunnel: tunnel,
    );
  }
  final api = _HostApi();
  final store = _HostStore();
  final preferences = _HostPreferences();
  final tunnel = _HostTunnel();
  late final VpnAppController controller;
  Future<void> dispose() async {
    controller.dispose();
    await tunnel.events.close();
  }
}

class _HostApi implements VpnApiRepository {
  /// Non-null: the account cannot be read (the offline restoration page).
  ApiFailure? failure = const ApiNetworkException();
  @override
  Future<UserProfile> me(String token) async {
    if (failure != null) throw failure!;
    return _profile;
  }

  List<Location> locationsResult = const [
    Location(
      id: 'test-location',
      city: 'Paris',
      countryCode: 'FR',
      displayName: 'Paris',
      supportedProtocols: {VpnProtocol.wireGuard, VpnProtocol.openVpn},
    ),
  ];
  @override
  Future<List<Location>> locations() async => locationsResult;
  @override
  Future<DeviceList> listDevices(String token) async =>
      const DeviceList(limit: 2, devices: []);
  @override
  Future<void> logout(String token) async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _HostStore implements SecureSessionStore {
  AuthSession? session = AuthSession(
    accessToken: 'fixture-session',
    expiresAt: DateTime.utc(2099),
  );
  int clears = 0;
  @override
  Future<AuthSession?> readSession() async => session;
  @override
  Future<SessionTerminationResult> clearSession({bool expired = false}) async {
    clears++;
    session = null;
    return SessionTerminationResult(
      tunnelStopped: true,
      sessionCleared: true,
      sessionExpired: expired,
    );
  }
  @override
  Future<void> writeSession(AuthSession value, {String? userId}) async =>
      session = value;
  @override
  Future<String?> readCurrentDeviceId({required String userId}) async => null;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _HostPreferences implements AppPreferenceStore {
  String? selectedProtocol;
  @override
  Future<String?> readThemeMode() async => null;
  @override
  Future<String?> readLocale() async => 'fr';
  @override
  Future<void> writeLocale(String? value) async {}
  @override
  Future<String?> readSelectedProtocol() async => selectedProtocol;
  @override
  Future<String?> readSelectedLocation() async => null;
  @override
  Future<bool?> readVerificationNeeded({required String userId}) async => false;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Native code as the bridge answers: disconnectByUser stops the kept host in
/// the app (Android 10+), or opens Android's VPN settings ([stopOpensSettings],
/// Android 8 and 9), where the host and its error stay.
class _HostTunnel implements VpnTunnelGateway, VpnSystemProtectionGateway {
  final events = StreamController<VpnRuntimeState>.broadcast();
  VpnRuntimeState state = const VpnRuntimeState(phase: VpnRuntimePhase.idle);
  bool stopOpensSettings = false;
  VpnRuntimeState? stopFailure;
  NativeVpnException? prepareFailure;
  int preparedRequests = 0;
  int userStops = 0;
  int plainStops = 0;
  /// Android's VPN settings opened by native code's decision, or by Dart.
  int nativeSettings = 0;
  int dartSettings = 0;
  void emit(VpnRuntimeState next) {
    state = next;
    events.add(next);
  }

  @override
  Stream<VpnRuntimeState> get states => events.stream;
  @override
  Future<VpnRuntimeState> getState() async => state;
  @override
  Future<SystemVpnProtection> getSystemVpnProtection() async =>
      state.systemProtection;
  @override
  Future<void> openVpnSettings() async => dartSettings++;
  @override
  Future<void> disconnectByUser() async {
    userStops++;
    if (stopOpensSettings) {
      nativeSettings++;
      return;
    }
    plainStops++;
    emit(const VpnRuntimeState(phase: VpnRuntimePhase.idle));
  }

  @override
  Future<void> disconnect() async {
    plainStops++;
    if (stopFailure case final failure?) {
      emit(failure);
      throw NativeVpnException(failure.messageCode!);
    }
    emit(const VpnRuntimeState(phase: VpnRuntimePhase.idle));
  }

  @override
  Future<void> prepareTunnelRequest({required String accountId}) async {
    preparedRequests++;
    if (prepareFailure != null) throw prepareFailure!;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
