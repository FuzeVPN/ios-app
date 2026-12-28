import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/core/api_client.dart';
import 'package:fuzevpn_ios/core/api_origin.dart';

import 'api_client_test.dart' show RecordingTransport, sessionJson;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.fuzevpn/device');
  const staging = 'https://staging.example.test/';
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  String? native;
  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    native = staging;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'debugApiOrigin');
      expect(call.arguments, isNull);
      return native;
    });
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(channel, null);
    debugDefaultTargetPlatformOverride = null;
  });

  test(
    'audit10 staging uses native origin for login, read and logout',
    () async {
      final transport = RecordingTransport()
        ..respond(201, body: sessionJson())
        ..respond(
          200,
          body: {'status': 'inactive', 'has_access': false},
          headers: {'cache-control': 'no-store'},
        )
        ..respond(204);
      final api = ApiClient(
        baseUri: await debugApiOrigin(expected: staging),
        transport: transport,
      );
      final session = await api.login(
        email: 'a@example.test',
        password: 'synthetic',
      );
      await api.getSubscription(session.accessToken);
      await api.logout(session.accessToken);
      expect(transport.requests.map((request) => request.uri.toString()), [
        '${staging}v1/auth/login',
        '${staging}v1/billing/subscription',
        '${staging}v1/auth/logout',
      ]);
    },
  );

  test(
    'audit10 Debug fails before login if the expected host differs or is absent',
    () async {
      for (final value in [
        null,
        '',
        'http://staging.example.test/',
        'https://staging.example.test/path',
        ApiClient.productionBaseUri.toString(),
      ]) {
        native = value;
        await expectLater(debugApiOrigin(expected: staging), throwsStateError);
      }
    },
  );

  test(
    'audit10 Debug without a define still uses the installed Runner host',
    () async {
      expect(await debugApiOrigin(expected: ''), Uri.parse(staging));
      native = ApiClient.productionBaseUri.toString();
      expect(await debugApiOrigin(expected: ''), isNull);
    },
  );

  test('audit10 Android keeps its independent Debug URL', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    messenger.setMockMethodCallHandler(channel, null);
    expect(await debugApiOrigin(expected: staging), Uri.parse(staging));
  });
}
