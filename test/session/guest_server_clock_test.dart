import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/api_client.dart';
import 'package:fuzevpn_ios/native_vpn_bridge.dart';

import 'support/session_harness.dart';

// Both timestamps precede the device clock. Only the server knows that the
// guest still has an hour of access.
final _issued = DateTime.utc(2023);
final _expiry = _issued.add(const Duration(hours: 1));

class _Responses extends ApiHttpTransport {
  String? date = 'Sun, 01 Jan 2023 00:00:00 GMT';
  DateTime expiry = _expiry;

  @override
  Future<ApiHttpResponse> send(ApiHttpRequest request) async => ApiHttpResponse(
    statusCode: 201,
    headers: {'Cache-Control': 'no-store', if (date != null) 'Date': date!},
    body: jsonEncode({
      'identity_kind': 'guest',
      'user_id': 'guest-a',
      'access_token': 'fixture',
      'expires_at': expiry.toIso8601String(),
      'server_time': '2000-01-01T00:00:00Z',
      if (request.uri.path.endsWith('/restore')) ...{
        'purchase_status': 'verified',
        'subscription': {
          'has_access': true,
          'status': 'active',
          'provider': 'app_store',
        },
      },
    }),
  );
}

class _GuestApi extends SessionApi {
  DateTime now = _issued;

  @override
  Future<GuestSessionResult> createGuestSession({
    required String guestCredential,
    bool termsAccepted = false,
    bool privacyAccepted = false,
  }) async {
    createdCredentials.add(guestCredential);
    final failure = createFailures.isEmpty ? null : createFailures.removeAt(0);
    if (failure != null) throw failure;
    return GuestSessionResult(
      userId: 'guest-a',
      session: AuthSession(
        accessToken: 'guest-${createdCredentials.length}',
        expiresAt: now.add(const Duration(hours: 1)),
        serverClock: () => now,
      ),
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('fuzevpn.test.guest.clock');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final writes = <MethodCall>[];
  late _Responses responses;
  late ApiClient client;
  late NativeSecureStore store;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    responses = _Responses();
    client = ApiClient(transport: responses);
    store = NativeSecureStore(NativeVpnBridge(channel: channel));
    writes.clear();
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'storageReadSession') {
        return (writes.last.arguments as Map)['payload'];
      }
      writes.add(call);
      return null;
    });
  });

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(channel, null);
    client.close();
  });

  for (final restore in [false, true]) {
    test(
      '${restore ? 'restored' : 'created'} guest sends a live clock outside the persisted payload',
      () async {
        final result = restore
            ? await client.restoreGuestSession(
                purchaseToken: 'purchase',
                guestCredential: guestCredential,
              )
            : await client.createGuestSession(guestCredential: guestCredential);
        final session = result.session;
        final before = session.serverNow!;
        expect(
          before.isBefore(_issued.add(const Duration(seconds: 1))),
          isFalse,
        );
        await store.writeSession(session, userId: result.userId);
        await store.replaceGuestSession(session, userId: result.userId);
        expect(writes.map((call) => call.method), [
          'storageWriteAccountSession',
          'storageReplaceGuestSession',
        ]);
        var previous = before;
        for (final call in writes) {
          final fields = call.arguments as Map;
          final time = DateTime.parse(fields['server_time'] as String);
          expect(time.isUtc, isTrue);
          expect(time.isBefore(previous), isFalse);
          expect(time.isBefore(_expiry), isTrue);
          expect(jsonDecode(fields['payload'] as String), {
            'access_token': 'fixture',
            'expires_at': _expiry.toIso8601String(),
          });
          previous = time;
        }
        final reread = (await store.readSession())!;
        expect(reread.serverNow, isNull);
        await store.writeSession(reread, userId: result.userId);
        expect(
          (writes.last.arguments as Map).containsKey('server_time'),
          isFalse,
        );
      },
    );
  }

  test('only an unambiguous HTTP Date can supply a clock', () async {
    for (final date in [null, 'invalid', 'Sun, 31 Feb 2023 00:00:00 GMT']) {
      responses.date = date;
      final guest = await client.createGuestSession(
        guestCredential: guestCredential,
      );
      expect(guest.session.serverNow, isNull);
    }
  });

  test('a grant expired on the issuing server is never admitted', () async {
    responses.expiry = _issued;
    await expectLater(
      client.createGuestSession(guestCredential: guestCredential),
      throwsA(isA<ApiProtocolException>()),
    );
    expect(writes, isEmpty);
  });

  group('guest admission and renewal', () {
    late _GuestApi api;
    late SessionStore storage;
    late SessionTunnel tunnel;
    late VpnAppController controller;

    setUp(() {
      api = _GuestApi();
      tunnel = SessionTunnel();
      storage = SessionStore(tunnel, nativeModel: true)
        ..credential = guestCredential
        ..autoResume = true
        ..deviceIds['guest-a'] = 'device-a';
      controller = VpnAppController(
        api: api,
        sessionStore: storage,
        preferences: SessionPreferences(),
        tunnel: tunnel,
      );
    });

    tearDown(() async {
      controller.dispose();
      await tunnel.close();
    });

    test('server expiry still renews a clock-ahead guest', () async {
      await controller.initialize();
      expect(controller.token, 'guest-1');
      await controller.onAppResumed();
      expect(storage.replacements, isEmpty);
      api.now = _expiry;
      await controller.onAppResumed();
      expect(storage.replacements, ['guest-2']);
      expect(controller.token, 'guest-2');
      api.now = _expiry.add(const Duration(minutes: 59));
      await controller.connect();
      expect(storage.replacements, ['guest-2', 'guest-3']);
      expect(tunnel.connections, [frankfurt.id]);
    });

    test('a rejected /me cannot register a clock or grant', () async {
      api.meScript['guest-1'] = [unauthorized];
      await controller.initialize();
      expect(controller.isSignedIn, isFalse);
      expect(storage.stored, isNull);
      expect(tunnel.connections, isEmpty);
    });

    for (final resume in [true, false]) {
      test('expired guest with refused credential can sign in again on '
          '${resume ? 'resume' : 'Connect'}', () async {
        await controller.initialize();
        api.now = _expiry;
        api.createFailures.add(unauthorized);
        if (resume) {
          await controller.onAppResumed();
        } else {
          await controller.connect();
        }
        expect(controller.isSignedIn, isFalse);
        expect(controller.notice?.arguments['code'], 'unauthorized');
        expect(storage.clears, [true]);
        expect(storage.credential, guestCredential);
        expect(storage.autoResume, isTrue);
        expect(tunnel.connections, isEmpty);
      });
    }

    test('a refused credential does not stop a live guest tunnel', () async {
      tunnel.state = connectedAt(frankfurt);
      await controller.initialize();
      api.now = _expiry;
      api.createFailures.add(unauthorized);
      await controller.onAppResumed();
      expect(api.createdCredentials, hasLength(2));
      expect(controller.token, 'guest-1');
      expect(controller.isConnected, isTrue);
      expect(storage.clears, isEmpty);
      expect(tunnel.disconnectCalls, 0);
    });

    for (final (label, failure) in [
      ('network', const ApiNetworkException()),
      ('busy', const ApiException(statusCode: 429, errorCode: 'rate_limited')),
      ('outage', const ApiException(statusCode: 503, errorCode: 'unavailable')),
      ('invalid response', const ApiProtocolException(statusCode: 401)),
    ]) {
      test('expiry keeps the guest after a failed renewal ($label)', () async {
        await controller.initialize();
        api.now = _expiry;
        api.createFailures.add(failure);
        await controller.onAppResumed();
        expect(api.createdCredentials, hasLength(2));
        expect(controller.token, 'guest-1');
        expect(storage.clears, isEmpty);
        expect(tunnel.disconnectCalls, 0);
      });
    }

    test('a rejected replacement profile keeps the guest', () async {
      await controller.initialize();
      api.now = _expiry;
      api.meScript['guest-2'] = [unauthorized];
      await controller.onAppResumed();
      expect(api.createdCredentials, hasLength(2));
      expect(controller.token, 'guest-1');
      expect(storage.clears, isEmpty);
      expect(storage.replacements, isEmpty);
    });

    test('a refusal before actual server expiry keeps the guest', () async {
      await controller.initialize();
      api.now = _expiry.subtract(const Duration(seconds: 1));
      api.createFailures.add(unauthorized);
      await controller.connect();
      expect(api.createdCredentials, hasLength(2));
      expect(controller.token, 'guest-1');
      expect(storage.clears, isEmpty);
      expect(tunnel.connections, isEmpty);
    });

    test(
      'a destination can renew an expired foreground guest before stopping',
      () async {
        tunnel.state = connectedAt(frankfurt);
        await controller.initialize();
        api.now = _expiry;
        expect(controller.canChangeLocation, isTrue);
        storage.onReplace = () async {
          expect(tunnel.disconnectCalls, 0);
          expect(controller.isConnected, isTrue);
        };
        await controller.changeLocationAndConnect(paris);
        await pumpEventQueue();
        expect(storage.replacements, ['guest-2']);
        expect(tunnel.disconnectCalls, 1);
        expect(api.registered, [('guest-2', paris.id)]);
        expect(tunnel.connections, [paris.id]);
      },
    );

    for (final refused in [true, false]) {
      test(
        'a ${refused ? 'refused' : 'stale'} replacement keeps the old tunnel',
        () async {
          tunnel.state = connectedAt(frankfurt);
          await controller.initialize();
          api.now = _expiry;
          if (refused) {
            api.meScript['guest-2'] = [unauthorized];
          } else {
            storage.onReplace = () async {
              api.now = _expiry.add(const Duration(hours: 1));
            };
          }
          await controller.changeLocationAndConnect(paris);
          await pumpEventQueue();
          expect(api.createdCredentials, hasLength(2));
          expect(storage.replacements, refused ? isEmpty : ['guest-2']);
          expect(tunnel.disconnectCalls, 0);
          expect(api.registered, isEmpty);
          expect(tunnel.connections, isEmpty);
          expect(controller.isConnected, isTrue);
          expect(controller.tunnelState.locationId, frankfurt.id);
          expect(controller.isChangingLocation, isFalse);
        },
      );
    }
  });
}
