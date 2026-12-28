import 'package:fuzevpn_ios/core/models.dart';
import 'package:fuzevpn_ios/core/repositories.dart';

class DiagnosticTestApi implements VpnApiRepository {
  @override
  Future<List<Location>> locations() async => const [
    Location(
      id: 'fixture-location',
      city: 'Paris',
      countryCode: 'FR',
      displayName: 'Paris',
      supportedProtocols: {VpnProtocol.wireGuard},
    ),
  ];
  @override
  Future<UserProfile> me(String token) async => const UserProfile(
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
  @override
  Future<DeviceList> listDevices(String token) async =>
      const DeviceList(limit: 2, devices: []);
  @override
  Future<void> logout(String token) async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class DiagnosticTestStore implements SecureSessionStore {
  AuthSession? session = AuthSession(
    accessToken: 'fixture-token',
    expiresAt: DateTime.utc(2099),
  );
  @override
  Future<AuthSession?> readSession() async => session;
  @override
  Future<void> writeSession(AuthSession value, {String? userId}) async {
    session = value;
  }

  @override
  Future<String?> readCurrentDeviceId({required String userId}) async => null;
  @override
  Future<SessionTerminationResult> clearSession({bool expired = false}) async {
    session = null;
    return const SessionTerminationResult.complete();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
