import 'dart:async';

import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/models.dart';
import 'package:fuzevpn_ios/core/repositories.dart';
import 'package:fuzevpn_ios/native_vpn_bridge.dart';

const _profile = UserProfile(
  userId: 'fixture-user',
  email: 'fixture@example.test',
  firstName: '',
  lastName: '',
  phone: '',
  addressLine1: '',
  addressLine2: '',
  postalCode: '',
  city: '',
  countryCode: 'FR',
);

class LicenseHarness {
  LicenseHarness(Object metadata) : tunnel = LicenseTunnel(metadata) {
    controller = VpnAppController(
      api: _Api(),
      sessionStore: _Session(),
      preferences: _Preferences(),
      tunnel: tunnel,
    );
  }
  final LicenseTunnel tunnel;
  late final VpnAppController controller;
}

class _Api implements VpnApiRepository {
  @override
  Future<List<Location>> locations() async => const [];
  @override
  Future<UserProfile> me(String token) async => _profile;
  @override
  Future<DeviceList> listDevices(String token) async =>
      const DeviceList(limit: 2, devices: []);
  @override
  Future<void> logout(String token) async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Session implements SecureSessionStore {
  AuthSession? value = AuthSession(
    accessToken: 'fixture-token',
    expiresAt: DateTime.utc(2099),
  );
  @override
  Future<AuthSession?> readSession() async => value;
  @override
  Future<void> writeSession(AuthSession session, {String? userId}) async =>
      value = session;
  @override
  Future<String?> readCurrentDeviceId({required String userId}) async => null;
  @override
  Future<SessionTerminationResult> clearSession({bool expired = false}) async {
    value = null;
    return const SessionTerminationResult.complete();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Preferences implements AppPreferenceStore, FavoriteLocationStore {
  @override
  Future<Set<String>> readFavoriteLocations() async => <String>{};
  @override
  Future<void> writeFavoriteLocations(Set<String> locationIds) async {}
  @override
  Future<String?> readThemeMode() async => null;
  @override
  Future<String?> readLocale() async => 'fr';
  @override
  Future<String?> readSelectedProtocol() async => null;
  @override
  Future<String?> readSelectedLocation() async => null;
  @override
  Future<bool?> readVerificationNeeded({required String userId}) async => false;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The native bridge also serves diagnostic metadata: versionName and
/// versionCode of the installed package.
class LicenseTunnel implements VpnTunnelGateway, DiagnosticPlatformGateway {
  LicenseTunnel(this.metadata);
  final Object metadata;
  int metadataReads = 0;
  final events = StreamController<VpnRuntimeState>.broadcast();
  Future<void> dispose() => events.close();
  @override
  Stream<VpnRuntimeState> get states => events.stream;
  @override
  Future<VpnRuntimeState> getState() async =>
      const VpnRuntimeState(phase: VpnRuntimePhase.idle);
  @override
  Future<Map<String, Object?>> diagnosticMetadata() async {
    metadataReads++;
    final value = metadata;
    if (value is Map<String, Object?>) return value;
    throw value;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
