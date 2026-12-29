import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/core/apple_credentials.dart';
import 'package:fuzevpn_ios/core/google_credentials.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.fuzevpn/apple_auth');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  const nonce = 'api-073.Nonce_-unequal=';
  const fields = {
    'requestId': 'one',
    'identityToken': 'header.payload.signature',
    'authorizationCode': 'one-use-code',
  };
  final pending = {
    'version': 1,
    'request_id': 'one',
    'purpose': 'authenticate',
    'stage': 'continuation',
    'ticket': 'act_continuation',
    'context': 'browser-context',
    'expires_at': '2030-01-02T03:04:05.001234Z',
    'generation': 1,
  };
  late NativeAppleCredentialGateway gateway;
  Future<AppleCredentialResult> start() =>
      gateway.signIn(requestId: 'one', nonce: nonce);
  Matcher failure(String code) => throwsA(
    isA<AppleCredentialException>().having((e) => e.code, 'code', code),
  );
  setUp(() => gateway = NativeAppleCredentialGateway());
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test(
    'sends the original nonce and returns the one-time name only when available',
    () async {
      var first = true;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'signIn');
        expect(call.arguments, {'requestId': 'one', 'nonce': nonce});
        return {
          ...fields,
          if (first) ...{'firstName': 'Élodie', 'lastName': 'O’Neil'},
        };
      });
      final result = await start();
      expect(
        (result.identityToken, result.authorizationCode),
        (fields['identityToken'], fields['authorizationCode']),
      );
      expect((result.firstName, result.lastName), ('Élodie', 'O’Neil'));
      expect(result.toString(), 'AppleCredentialResult(redacted: true)');
      first = false;
      final next = await start();
      expect((next.firstName, next.lastName), (null, null));
    },
  );

  test(
    'a cancelled request cannot deliver its result to a later attempt with the same ID',
    () async {
      final old = Completer<Object?>();
      final fresh = Completer<Object?>();
      var started = 0;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'signIn') {
          return ++started == 1 ? old.future : fresh.future;
        }
        expect(call.method, 'cancelSignIn');
        return null;
      });
      final cancelled = expectLater(start(), failure('cancelled'));
      await gateway.cancelSignIn(requestId: 'other');
      await expectLater(start(), failure('busy'));
      await gateway.cancelSignIn(requestId: 'one');
      final active = start();
      old.complete(fields);
      await cancelled;
      await expectLater(start(), failure('busy'));
      fresh.complete({...fields, 'authorizationCode': 'new-code'});
      expect((await active).authorizationCode, 'new-code');
    },
  );

  test(
    'invalid input, incomplete credentials and unrelated responses are discarded',
    () async {
      for (final invalid in ['', 'nonce with spaces', 'x\n']) {
        await expectLater(
          gateway.signIn(requestId: 'one', nonce: invalid),
          failure('invalid_request'),
        );
      }
      await expectLater(
        gateway.signIn(requestId: 'invalid/id', nonce: nonce),
        failure('invalid_request'),
      );
      await expectLater(start(), failure('unavailable'));
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => {...fields, 'authorizationCode': null},
      );
      await expectLater(start(), failure('invalid_response'));
      for (final bad in <String, Object?>{
        'identityToken': '',
        'authorizationCode': 'invalid\ncode',
        'firstName': 3,
        'requestId': 'other',
        'extra': true,
      }.entries) {
        messenger.setMockMethodCallHandler(
          channel,
          (_) async => {...fields, bad.key: bad.value},
        );
        await expectLater(start(), failure('invalid_response'));
      }
      messenger.setMockMethodCallHandler(
        channel,
        (_) async => throw PlatformException(
          code: 'private-provider-code',
          message: 'private-provider-message',
        ),
      );
      await expectLater(start(), failure('provider_error'));
    },
  );

  test(
    'only short-lived Apple context tickets can resume, never Apple credentials or reauth proofs',
    () async {
      String? slot;
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        if (call.method == 'writePendingAuthentication') {
          slot = (call.arguments as Map)['payload'] as String;
        } else if (call.method == 'readPendingAuthentication') {
          return slot;
        } else if (call.method == 'clearPendingAuthentication') {
          slot = null;
        }
        return null;
      });
      final payload = jsonEncode(pending);
      await gateway.writePendingAuthentication(payload);
      expect(await gateway.readPendingAuthentication(), payload);
      expect(validPendingAuthentication(payload), isFalse);
      await gateway.clearPendingAuthentication();
      expect(await gateway.readPendingAuthentication(), isNull);
      expect(calls, [
        'writePendingAuthentication',
        'readPendingAuthentication',
        'clearPendingAuthentication',
        'readPendingAuthentication',
      ]);
      for (final edit in [
        {'ticket': 'google-ticket'},
        {'ticket': 'act_'},
        {'ticket': 'art_proof'},
        {'identity_token': 'identity'},
        {'authorization_code': 'code'},
        {'first_name': 'Élodie'},
        {'purpose': 'delete'},
      ]) {
        slot = jsonEncode({...pending, ...edit});
        await expectLater(
          gateway.writePendingAuthentication(slot!),
          failure('invalid_pending_authentication'),
        );
        await expectLater(
          gateway.readPendingAuthentication(),
          failure('secure_storage_corrupt'),
        );
      }
      expect(
        calls.where((method) => method == 'writePendingAuthentication'),
        hasLength(1),
      );
    },
  );
}
