import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/core/api_client.dart';

class _LocalTransport extends ApiHttpTransport {
  final requests = <ApiHttpRequest>[];
  late int status;

  @override
  Future<ApiHttpResponse> send(ApiHttpRequest request) async {
    requests.add(request);
    return ApiHttpResponse(
      statusCode: status,
      headers: const {'cache-control': 'no-store'},
      body: status == 500 ? '{"error":"server_error","request_id":"R9"}' : '{}',
    );
  }
}

class _Contract {
  _Contract(
    this.method,
    this.target,
    this.success, {
    required this.call,
    this.body,
    this.expectsPayload = true,
    this.filtersServerError = false,
  });

  final String method;
  final String target;
  final Set<int> success;
  final Future<void> Function() call;
  final Map<String, Object>? body;
  final bool expectsPayload;
  final bool filtersServerError;

  Matcher resultFor(int status) {
    if (success.contains(status)) {
      if (!expectsPayload) return completes;

      // The decoder only sees the incomplete fixture {} after HTTP acceptance.
      return throwsA(
        isA<ApiProtocolException>().having(
          (e) => e.statusCode,
          'status',
          status,
        ),
      );
    }
    final exposesReference = status == 500 && !filtersServerError;
    return throwsA(
      isA<ApiException>()
          .having((e) => e.statusCode, 'status', status)
          .having(
            (e) => e.errorCode,
            'error',
            exposesReference ? 'server_error' : 'api_error',
          )
          .having(
            (e) => e.requestId,
            'request_id',
            exposesReference ? 'R9' : null,
          ),
    );
  }
}

void main() {
  test('audit10 collect client contracts locally', () async {
    final initialPlatform = debugDefaultTargetPlatformOverride;
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = initialPlatform);

    final transport = _LocalTransport();
    final origin = Uri.parse('https://fixture.invalid/');
    final client = ApiClient(baseUri: origin, transport: transport);
    addTearDown(client.close);

    final contracts = _contracts(client);
    expect(contracts, hasLength(54));
    const successStatuses = {200, 201, 202, 204};
    for (final entry in contracts.entries) {
      final contract = entry.value;
      expect(contract.success, isNotEmpty, reason: entry.key);
      expect(successStatuses, containsAll(contract.success), reason: entry.key);
      for (final status in const [...successStatuses, 500]) {
        final reason = '${entry.key} (HTTP $status)';
        transport.requests.clear();
        transport.status = status;
        await expectLater(
          contract.call(),
          contract.resultFor(status),
          reason: reason,
        );

        expect(transport.requests, hasLength(1), reason: reason);
        final request = transport.requests.single;
        expect(request.method, contract.method, reason: reason);
        expect(request.uri, origin.resolve(contract.target), reason: reason);
        if (contract.body == null) {
          expect(request.body, isNull, reason: reason);
        } else {
          expect(request.body, isNotNull, reason: reason);
          expect(jsonDecode(request.body!), contract.body, reason: reason);
        }
      }
    }
  });
}

// Client-side baseline from Audit 10, sondes/contrats/matrice.csv (Dart rows).
// Keep it independent of production serializers and of the external audit files.
Map<String, _Contract> _contracts(ApiClient client) {
  const ok = {200};
  const token = 'fake-token';
  const email = 'a@example.invalid';
  const password = 'fixture-password';
  const credentials = {'email': email, 'password': password};
  const profile = {
    'first_name': 'Alex',
    'last_name': 'Martin',
    'phone': '',
    'address_line1': '',
    'address_line2': '',
    'postal_code': '',
    'city': '',
    'country_code': 'FR',
  };
  final browser = GoogleBrowserContext(
    browserContextToken: 'browser-token',
    authGeneration: 1,
    expiresAt: DateTime.utc(2099),
  );
  const googleRegistration = {
    'country_code': 'FR',
    'terms_accepted': true,
    'privacy_accepted': true,
    'turnstile_token': 'turnstile',
  };
  const deviceId = 'fixture-device';
  const locationId = 'fixture-node';
  const devicePath = '/v1/devices/$deviceId';
  const publicKey = 'AQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQEBAQE=';
  const dualStack = ['ipv4', 'ipv6'];
  const ipv4Only = ['ipv4'];
  const enrollment = {
    'name': 'fixture',
    'public_key': publicKey,
    'location_id': locationId,
  };
  const openVpn = {'csr_pem': 'fixture-csr', 'ip_families': dualStack};

  return {
    'requestAccountDeletion': _Contract(
      'POST',
      '/v1/me/deletion-requests',
      {202, 204},
      call: () => client.requestAccountDeletion(token),
      body: const {'confirm': true},
      expectsPayload: false,
    ),
    'deleteAccount': _Contract(
      'POST',
      '/v1/account/delete',
      {202},
      call: () => client.deleteAccount(token, currentPassword: password),
      body: const {'current_password': password},
      expectsPayload: false,
    ),

    // Google requests filter unknown errors, including the 500 support ID.
    'createGoogleBrowserContext': _Contract(
      'POST',
      '/v1/auth/browser/context',
      {200},
      call: () => client.createGoogleBrowserContext(
        token: token,
        browserContextToken: browser.browserContextToken,
      ),
      body: const {},
      filtersServerError: true,
    ),
    'createGoogleChallenge': _Contract(
      'POST',
      '/v1/auth/google/challenge',
      {201},
      call: () => client.createGoogleChallenge(
        browserContext: browser,
        purpose: 'authenticate',
      ),
      body: const {'purpose': 'authenticate'},
      filtersServerError: true,
    ),
    'verifyGoogleCredential': _Contract(
      'POST',
      '/v1/auth/google/verify',
      {200, 201},
      call: () => client.verifyGoogleCredential(
        browserContext: browser,
        contextToken: 'fixture-context',
        challengeId: 'fixture-challenge',
        credential: 'fixture-credential',
      ),
      body: const {
        'challenge_id': 'fixture-challenge',
        'credential': 'fixture-credential',
      },
      filtersServerError: true,
    ),
    'getGoogleContext': _Contract(
      'GET',
      '/v1/auth/google/context',
      ok,
      call: () => client.getGoogleContext(
        browserContext: browser,
        contextToken: 'fixture-context',
      ),
      filtersServerError: true,
    ),
    'registerGoogleAccount': _Contract(
      'POST',
      '/v1/auth/google/register',
      {201},
      call: () => client.registerGoogleAccount(
        browserContext: browser,
        contextToken: 'fixture-context',
        countryCode: 'FR',
        termsAccepted: true,
        privacyAccepted: true,
        turnstileToken: 'turnstile',
      ),
      body: googleRegistration,
      filtersServerError: true,
    ),
    'claimGuestWithGoogle': _Contract(
      'POST',
      '/v1/auth/google/claim',
      {200},
      call: () => client.claimGuestWithGoogle(
        browserContext: browser,
        contextToken: 'fixture-context',
        countryCode: 'FR',
        termsAccepted: true,
        privacyAccepted: true,
        turnstileToken: 'turnstile',
      ),
      body: googleRegistration,
      filtersServerError: true,
    ),
    'linkGoogleWithPassword': _Contract(
      'POST',
      '/v1/auth/google/link',
      {201},
      call: () => client.linkGoogleWithPassword(
        browserContext: browser,
        contextToken: 'fixture-context',
        currentPassword: password,
      ),
      body: const {'current_password': password},
      filtersServerError: true,
    ),
    'requestGoogleLinkEmail': _Contract(
      'POST',
      '/v1/auth/google/link/email/request',
      {202},
      call: () => client.requestGoogleLinkEmail(
        browserContext: browser,
        contextToken: 'fixture-context',
      ),
      body: const {},
      expectsPayload: false,
      filtersServerError: true,
    ),
    'confirmGoogleLinkEmail': _Contract(
      'POST',
      '/v1/auth/google/link/email/confirm',
      {201},
      call: () => client.confirmGoogleLinkEmail(
        browserContext: browser,
        contextToken: 'fixture-context',
        code: '123456',
      ),
      body: const {'code': '123456'},
      filtersServerError: true,
    ),
    'cancelGoogleAuth': _Contract(
      'POST',
      '/v1/auth/google/cancel',
      {204},
      call: () => client.cancelGoogleAuth(
        browserContext: browser,
        contextToken: 'fixture-context',
        challengeId: 'fixture-challenge',
      ),
      body: const {'challenge_id': 'fixture-challenge'},
      expectsPayload: false,
      filtersServerError: true,
    ),
    'loginWithAuthContext': _Contract(
      'POST',
      '/v1/auth/login',
      {201},
      call: () => client.loginWithAuthContext(
        browserContext: browser,
        email: email,
        password: password,
      ),
      body: credentials,
      filtersServerError: true,
    ),

    // Guests and App Store billing.
    'createGuestSession': _Contract(
      'POST',
      '/v1/auth/guest',
      {201},
      call: () => client.createGuestSession(
        guestCredential: 'fixture-guest',
        termsAccepted: true,
        privacyAccepted: true,
      ),
      body: const {
        'guest_credential': 'fixture-guest',
        'store': 'app_store',
        'privacy_accepted': true,
        'terms_accepted': true,
      },
    ),
    'restoreGuestSession': _Contract(
      'POST',
      '/v1/auth/guest/app-store/restore',
      {201},
      call: () => client.restoreGuestSession(
        purchaseToken: 'fixture-purchase',
        guestCredential: 'fixture-guest',
      ),
      body: const {
        'guest_credential': 'fixture-guest',
        'purchase_token': 'fixture-purchase',
      },
    ),
    'claimGuestAccount': _Contract(
      'POST',
      '/v1/auth/guest/claim',
      {200},
      call: () => client.claimGuestAccount(
        token: token,
        email: email,
        password: password,
      ),
      body: credentials,
    ),
    'getSubscription': _Contract(
      'GET',
      '/v1/billing/subscription',
      ok,
      call: () => client.getSubscription(token),
    ),
    'getPurchaseContext': _Contract(
      'GET',
      '/v1/billing/providers/app-store/purchase-context',
      ok,
      call: () => client.getPurchaseContext(token),
    ),
    'verifyPurchase': _Contract(
      'POST',
      '/v1/billing/providers/app-store/purchases/verify',
      {200, 202},
      call: () => client.verifyPurchase(
        token: token,
        purchaseToken: 'fixture-purchase',
      ),
      body: const {'purchase_token': 'fixture-purchase'},
    ),

    // Account access and profile.
    'login': _Contract(
      'POST',
      '/v1/auth/login',
      {201},
      call: () => client.login(
        email: email,
        password: password,
        turnstileToken: 'turnstile',
      ),
      body: const {...credentials, 'turnstile_token': 'turnstile'},
    ),
    'register': _Contract(
      'POST',
      '/v1/auth/register',
      {201},
      call: () => client.register(
        const RegisterAccountRequest(
          email: email,
          password: password,
          firstName: 'Alex',
          lastName: 'Martin',
          phone: '',
          addressLine1: '',
          postalCode: '',
          city: '',
          countryCode: 'FR',
          termsAccepted: true,
          privacyAccepted: true,
        ),
      ),
      body: const {
        ...profile,
        ...credentials,
        'privacy_accepted': true,
        'terms_accepted': true,
      },
    ),
    'logout': _Contract(
      'POST',
      '/v1/auth/logout',
      {204},
      call: () => client.logout(token),
      expectsPayload: false,
    ),
    'resendVerification': _Contract(
      'POST',
      '/v1/auth/email/resend',
      {204},
      call: () => client.resendVerification(token),
      expectsPayload: false,
    ),
    'verifyEmail': _Contract(
      'POST',
      '/v1/auth/email/verify',
      {200},
      call: () => client.verifyEmail(token),
      body: const {'token': token},
    ),
    'requestPasswordReset': _Contract(
      'POST',
      '/v1/auth/password/reset/request',
      {202},
      call: () =>
          client.requestPasswordReset(email, turnstileToken: 'turnstile'),
      body: const {'email': email, 'turnstile_token': 'turnstile'},
      expectsPayload: false,
    ),
    'confirmPasswordReset': _Contract(
      'POST',
      '/v1/auth/password/reset/confirm',
      {204},
      call: () => client.confirmPasswordReset(token: token, password: password),
      body: const {'password': password, 'token': token},
      expectsPayload: false,
    ),
    'me': _Contract('GET', '/v1/me', ok, call: () => client.me(token)),
    'updateMe': _Contract(
      'PUT',
      '/v1/me',
      {200},
      call: () => client.updateMe(
        token: token,
        request: const UpdateProfileRequest(
          firstName: 'Alex',
          lastName: 'Martin',
          phone: '',
          addressLine1: '',
          postalCode: '',
          city: '',
          countryCode: 'FR',
        ),
      ),
      body: profile,
    ),

    // DNS and stealth.
    'dnsFilter': _Contract(
      'GET',
      '/v1/me/dns-filter',
      ok,
      call: () => client.dnsFilter(token),
    ),
    'updateDnsFilter': _Contract(
      'PUT',
      '/v1/me/dns-filter',
      {200},
      call: () => client.updateDnsFilter(token: token, adBlocking: true),
      body: const {'ad_blocking': true},
    ),
    'smartDns': _Contract(
      'GET',
      '/v1/me/smartdns',
      ok,
      call: () => client.smartDns(token),
    ),
    'chooseSmartDnsNode': _Contract(
      'PUT',
      '/v1/me/smartdns/node',
      {200},
      call: () => client.chooseSmartDnsNode(token: token, node: locationId),
      body: const {'node': locationId},
    ),
    'authorizeSmartDnsIp': _Contract(
      'PUT',
      '/v1/me/smartdns/ip',
      {200},
      call: () => client.authorizeSmartDnsIp(
        token,
        expectedSourceIp: '192.0.2.1',
        expectedIp: null,
      ),
      body: const {
        'confirm': true,
        'expected_ip': '',
        'expected_source_ip': '192.0.2.1',
      },
    ),
    'removeSmartDnsIp': _Contract(
      'DELETE',
      '/v1/me/smartdns/ip?conditional=1',
      {200},
      call: () => client.removeSmartDnsIp(token, expectedIp: '192.0.2.1'),
      body: const {'expected_ip': '192.0.2.1'},
    ),
    'stealthAvailability': _Contract(
      'GET',
      '/v1/me/stealth',
      ok,
      call: () => client.stealthAvailability(token),
    ),
    'stealthEntries': _Contract(
      'POST',
      '$devicePath/stealth',
      {200},
      call: () => client.stealthEntries(
        token: token,
        deviceId: deviceId,
        transports: const ['vless-reality-raw'],
        engineVersion: StealthEngineVersion.tryParse('26.11.9')!,
      ),
      body: const {
        'engine_version': '26.11.9',
        'transports': ['vless-reality-raw'],
      },
    ),

    // Devices, migrations and VPN profiles.
    'locations': _Contract('GET', '/v1/locations', ok, call: client.locations),
    'registerDevice': _Contract(
      'POST',
      '/v1/devices',
      {201},
      call: () => client.registerDevice(
        token: token,
        name: 'fixture',
        publicKey: publicKey,
        locationId: locationId,
        requestIpv6: true,
      ),
      body: const {...enrollment, 'ip_families': dualStack},
    ),
    'registerIpv4Device': _Contract(
      'POST',
      '/v1/devices',
      {201},
      call: () => client.registerIpv4Device(
        token: token,
        name: 'fixture',
        publicKey: publicKey,
        locationId: locationId,
      ),
      body: const {...enrollment, 'ip_families': ipv4Only},
    ),
    'createAmneziaDevice': _Contract(
      'POST',
      '/v1/devices',
      {200, 201, 202},
      call: () => client.createAmneziaDevice(
        token: token,
        name: 'fixture',
        locationId: locationId,
        publicKey: publicKey,
      ),
      body: const {
        ...enrollment,
        'ip_families': ipv4Only,
        'protocol': 'amneziawg',
        'protocol_version': '3.1',
      },
    ),
    'attachAmneziaProfile': _Contract(
      'POST',
      '$devicePath/profiles/amneziawg',
      {200, 201, 202},
      call: () => client.attachAmneziaProfile(
        token: token,
        deviceId: deviceId,
        publicKey: publicKey,
      ),
      body: const {
        'ip_families': ipv4Only,
        'protocol_version': '3.1',
        'public_key': publicKey,
      },
    ),
    'getAmneziaProfile': _Contract(
      'GET',
      '$devicePath/profiles/amneziawg',
      ok,
      call: () => client.getAmneziaProfile(token: token, deviceId: deviceId),
    ),
    'revokeAmneziaProfile': _Contract(
      'DELETE',
      '$devicePath/profiles/amneziawg',
      {204},
      call: () => client.revokeAmneziaProfile(token: token, deviceId: deviceId),
      expectsPayload: false,
    ),
    'attachWireGuardProfile': _Contract(
      'POST',
      '$devicePath/profiles/wireguard',
      {200, 201},
      call: () => client.attachWireGuardProfile(
        token: token,
        deviceId: deviceId,
        publicKey: publicKey,
        requestIpv6: true,
      ),
      body: const {'ip_families': dualStack, 'public_key': publicKey},
    ),
    'attachIpv4WireGuardProfile': _Contract(
      'POST',
      '$devicePath/profiles/wireguard',
      {200, 201},
      call: () => client.attachIpv4WireGuardProfile(
        token: token,
        deviceId: deviceId,
        publicKey: publicKey,
      ),
      body: const {'ip_families': ipv4Only, 'public_key': publicKey},
    ),
    'listDevices': _Contract(
      'GET',
      '/v1/devices',
      ok,
      call: () => client.listDevices(token),
    ),
    'devices': _Contract(
      'GET',
      '/v1/devices',
      ok,
      call: () => client.devices(token),
    ),
    'startLocationMigration': _Contract(
      'POST',
      '$devicePath/location-migrations',
      {200, 202},
      call: () => client.startLocationMigration(
        token: token,
        deviceId: deviceId,
        locationId: locationId,
      ),
      body: const {'location_id': locationId},
    ),
    'getLocationMigration': _Contract(
      'GET',
      '$devicePath/location-migrations/fixture-move',
      ok,
      call: () => client.getLocationMigration(
        token: token,
        deviceId: deviceId,
        migrationId: 'fixture-move',
      ),
    ),
    'revokeDevice': _Contract(
      'DELETE',
      devicePath,
      {204},
      call: () => client.revokeDevice(token: token, deviceId: deviceId),
      expectsPayload: false,
    ),
    'deviceProfiles': _Contract(
      'GET',
      '$devicePath/profiles',
      ok,
      call: () => client.deviceProfiles(token: token, deviceId: deviceId),
    ),
    'createOpenVpnProfile': _Contract(
      'POST',
      '$devicePath/profiles/openvpn',
      {201},
      call: () => client.createOpenVpnProfile(
        token: token,
        deviceId: deviceId,
        csrPem: 'fixture-csr',
        requestIpv6: true,
      ),
      body: openVpn,
    ),
    'renewOpenVpnProfile': _Contract(
      'POST',
      '$devicePath/profiles/openvpn/renew',
      {201},
      call: () => client.renewOpenVpnProfile(
        token: token,
        deviceId: deviceId,
        csrPem: 'fixture-csr',
        requestIpv6: true,
      ),
      body: openVpn,
    ),
    'revokeOpenVpnProfile': _Contract(
      'DELETE',
      '$devicePath/profiles/openvpn',
      {204},
      call: () => client.revokeOpenVpnProfile(token: token, deviceId: deviceId),
      expectsPayload: false,
    ),
  };
}
