part of '../app_controller_test.dart';

void audit10Api() {
  group('audit10 api', () {
    setUp(() {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
    });
    const first = 'frankfurt-01';
    const second = 'frankfurt-02';
    const limit = ApiException(
      statusCode: 429,
      errorCode: 'rate_limited',
      retryAfterSeconds: 60,
    );
    for (final (label, refusal) in <(String, ApiFailure)>[
      ('full', const ApiException(statusCode: 409, errorCode: 'server_full')),
      ('limited', limit),
      (
        'limited without header',
        const ApiException(statusCode: 429, errorCode: 'rate_limited'),
      ),
      (
        'unsent',
        const ApiNetworkException(stage: 'dns', definitelyNotSent: true),
      ),
    ]) {
      test(
        'unanswered A followed by refused B $label and cold restart',
        () async {
          final app = _PlacesApp(ProtocolPreference.wireGuard);
          addTearDown(app.close);
          app.cloud.limit = 2;
          app.cloud.afterRequest['register'] = () async =>
              throw const ApiNetworkException(stage: 'http');
          await app.open();
          expect(app.cloud.only.location, first);
          expect(app.handset.device, isNull);
          expect(app.handset.firstRegistrations['user-a']?.$2.id, first);
          app.close();
          app.hide(first);
          await app.open();
          app.expectKept(first);
          var refused = 0;
          app.cloud.beforeRequest['register'] = () async {
            refused++;
            throw refusal;
          };
          await app.controller.changeLocationAndConnect(app.location(second));
          await app.settle();
          expect(refused, 1);
          expect(app.cloud.only.location, first);
          expect(app.controller.isConnected, isFalse);
          final marker = app.handset.firstRegistrations['user-a']?.$2.id;
          final msg = app.controller.notice?.diagnosticCode;
          app.close();
          await app.open();
          expect(
            (marker, app.cloud.only.location, app.cloud.count('register')),
            (first, first, 1),
            reason:
                'marker, remote location and processed count after relaunch. Prior refusal $msg',
          );
        },
      );
    }
    for (final next in ['same', 'change', 'change-away-and-back']) {
      test(
        '429 to background registration until 60s then attempt $next',
        () async {
          final h = await _preparedHarness(
            preference: ProtocolPreference.wireGuard,
            prepare: (api, _) => api.registerDeviceFailure = limit,
          );
          final clock = Stopwatch()..start();
          expect(h.api.registerDeviceCalls, hasLength(1));
          if (next == 'same') {
            await h.controller.connect();
          } else {
            await h.controller.changeLocationAndConnect(_frankfurt02);
            if (next == 'change-away-and-back') {
              await h.controller.changeLocationAndConnect(_frankfurt);
            }
          }
          await pumpEventQueue();
          expect(clock.elapsed, lessThan(const Duration(seconds: 60)));
          expect(h.api.registerDeviceCalls, hasLength(1));
        },
      );
    }
    for (final (kind, status, seconds) in [
      ('rate_limited', 429, 60),
      ('node_unavailable', 503, 2),
    ]) {
      for (final join in [true, false]) {
        test(
          'POST devices with $status and delay $seconds, joined=$join',
          () async {
            final tx = _Api10Transport(status, kind, seconds);
            final app = _CloudApp(ProtocolPreference.wireGuard);
            final api = _Api10Enrollment(app.cloud, tx)
              ..profilesByToken['session-a'] = _profile('user-a')
              ..locationsResult = [_frankfurt, _frankfurt02];
            final tunnel = _HandsetTunnel(app.handset, app.cloud);
            final controller = _controller(
              api: api,
              store: _HandsetStore(app.handset)
                ..storedSession = _session('session-a'),
              tunnel: tunnel,
              preferences: app.preferences,
            );
            addTearDown(() async {
              if (!tx.release.isCompleted) tx.release.complete();
              controller.dispose();
              await tunnel.close();
              api.http.close();
            });
            await controller.initialize();
            await tx.arrived.future.timeout(const Duration(seconds: 5));
            final tap = join ? controller.connect() : Future<void>.value();
            await pumpEventQueue();
            expect(controller.isConnecting, join);
            expect(tx.count, 1);
            tx.replyClock.start();
            tx.release.complete();
            await tap;
            await pumpEventQueue();
            expect(tunnel.starts, isEmpty);
            expect(tx.posts.toSet(), {('POST', '/v1/devices', first)});
            expect(
              tx.early,
              isEmpty,
              reason:
                  'Milliseconds between first refusal release and extra POST(s)',
            );
          },
        );
      }
    }
  });
}

class _Api10Transport extends ApiHttpTransport {
  _Api10Transport(this.status, this.code, this.retry);
  final int status;
  final String code;
  final int retry;
  final arrived = Completer<void>();
  final release = Completer<void>();
  final replyClock = Stopwatch();
  final posts = <(String, String, String)>[];
  final early = <int>[];
  int get count => posts.length;
  @override
  Future<ApiHttpResponse> send(ApiHttpRequest request) async {
    final body = jsonDecode(request.body!) as Map<String, dynamic>;
    posts.add((
      request.method,
      request.uri.path,
      body['location_id'] as String,
    ));
    if (count == 1) {
      arrived.complete();
      await release.future;
    } else {
      final ms = replyClock.elapsedMilliseconds;
      if (ms < retry * 1000) early.add(ms);
    }
    return ApiHttpResponse(
      statusCode: status,
      body: jsonEncode({'error': code}),
      headers: {'cache-control': 'no-store', 'retry-after': '$retry'},
    );
  }
}

class _Api10Enrollment extends _CloudApi {
  _Api10Enrollment(super.cloud, _Api10Transport tx)
    : http = ApiClient(
        transport: tx,
        baseUri: Uri.parse('https://fixture.invalid/'),
      );
  final ApiClient http;
  @override
  Future<DeviceConfiguration> registerDevice({
    required String token,
    required String name,
    required String publicKey,
    required String locationId,
    bool requestIpv6 = false,
  }) => http.registerDevice(
    token: token,
    name: name,
    publicKey: publicKey,
    locationId: locationId,
    requestIpv6: requestIpv6,
  );
}
