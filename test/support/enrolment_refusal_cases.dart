part of '../app_controller_test.dart';

class _EnrollmentPreferences extends _FakePreferences
    implements EnrollmentStateStore {
  String? saved;

  @override
  Future<String?> readEnrollmentState() async => saved;

  @override
  Future<void> writeEnrollmentState(String value) async => saved = value;
}

/// Recreate the adapter on each cold launch. Only serialized values survive.
class _RestartingPlaces extends _PlacesApp {
  _RestartingPlaces() : super(ProtocolPreference.wireGuard);

  _EnrollmentPreferences _local = _EnrollmentPreferences()
    ..selectedLocation = _frankfurt.id
    ..selectedProtocol = ProtocolPreference.wireGuard.storageValue;

  @override
  _EnrollmentPreferences get preferences => _local;

  @override
  Future<void> open({bool third = false}) {
    _local = _EnrollmentPreferences()
      ..selectedLocation = _local.selectedLocation
      ..selectedProtocol = _local.selectedProtocol
      ..saved = _local.saved;
    return super.open(third: third);
  }
}

void enrollmentRestartTests() {
  group('enrolment after a cold launch', () {
    setUp(() {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
    });

    const first = 'frankfurt-01';
    const second = 'frankfurt-02';
    const limited = ApiException(
      statusCode: 429,
      errorCode: 'rate_limited',
      retryAfterSeconds: 60,
    );
    const busy = ApiException(
      statusCode: 503,
      errorCode: 'node_unavailable',
      retryAfterSeconds: 60,
    );

    test('an unreadable journal prevents silent enrolment', () async {
      final app = _RestartingPlaces();
      addTearDown(app.close);
      app.preferences.saved = '{';
      await app.open();
      expect(app.controller.isSignedIn, isTrue);
      expect(app.places.families, isEmpty);
      expect(app.tunnel.starts, isEmpty);
    });

    for (final rollbackFails in [false, true]) {
      test('refused B cannot move A, rollback fails=$rollbackFails', () async {
        final app = _RestartingPlaces();
        addTearDown(app.close);
        app.cloud.limit = 2;
        app.cloud.afterRequest['register'] = () async =>
            throw const ApiNetworkException(stage: 'http');
        await app.open();
        final device = app.cloud.only.id;
        String? marker() => app.handset.firstRegistrations['user-a']?.$2.id;
        expect(marker(), first);
        app.close();
        app.hide(first);
        await app.open();
        app.expectKept(first);
        var refused = false;
        app.cloud.beforeRequest['register'] = () async {
          expect(marker(), second);
          refused = true;
          app.handset.failRegistrationWrite = rollbackFails;
          throw const ApiException(statusCode: 409, errorCode: 'server_full');
        };
        await app.controller.changeLocationAndConnect(app.location(second));
        await app.settle();
        expect(refused, isTrue);
        expect(app.controller.selectedLocation?.id, first);
        expect(app.preferences.selectedLocation, first);
        // A write denied by the handset leaves the provisional mark intact.
        // The separate recovery record must still prevent a silent move.
        expect(marker(), rollbackFails ? second : first);
        final old = app.preferences;
        final requests = app.places.families.length;
        app.close();
        if (rollbackFails) {
          await app.open();
          expect(marker(), second);
          app.expectKept(first);
          expect(app.places.families, hasLength(requests));
          app.close();
        }
        app.handset.failRegistrationWrite = false;
        await app.open();
        expect(marker(), first);
        expect(app.preferences, isNot(same(old)));
        if (rollbackFails) {
          app.close();
          await app.open();
          expect(marker(), first);
        }
        app.expectKept(first);
        expect(app.cloud.only.id, device);
        expect(app.cloud.only.location, first);
        expect(app.cloud.count('register'), 1);
        expect(app.places.families, hasLength(requests));
        expect(app.tunnel.starts, isEmpty);
        app.places.unlisted.clear();
        await app.controller.refreshLocations();
        await app.settle();
        if (rollbackFails) expect(app.places.families, hasLength(requests));
        await app.tap();
        app.expectConnected(first, VpnProtocol.wireGuard);
        expect(app.handset.device, device);
        expect(app.handset.firstRegistrations, isEmpty);
        expect(jsonDecode(app.preferences.saved!), isEmpty);
      });
    }

    for (final refusal in [limited, busy]) {
      test(
        'first enrolment preserves the scope of ${refusal.statusCode}',
        () async {
          final app = _RestartingPlaces();
          addTearDown(app.close);
          app.cloud.beforeRequest['register'] = () async => throw refusal;
          await app.open();
          final initial = app.preferences;
          expect(initial.saved, isNotNull);
          expect(initial.saved, isNot(contains('user-a')));
          expect(initial.saved, isNot(contains('session-a')));
          expect(app.places.families, hasLength(1));
          app.close();
          await app.open();
          expect(app.preferences, isNot(same(initial)));
          await app.tap();
          expect(
            app.controller.notice?.arguments['code'],
            refusal == busy ? 'target_unavailable' : 'rate_limited',
          );
          expect(app.places.families, hasLength(1));
          await app.controller.changeLocationAndConnect(app.location(second));
          await app.settle();
          if (refusal == limited) {
            expect(app.controller.notice?.arguments['code'], refusal.code);
            expect(app.places.families, hasLength(1));
            expect(app.tunnel.starts, isEmpty);
          } else {
            app.expectConnected(second, VpnProtocol.wireGuard);
          }
        },
      );
    }

    test(
      'an attachment 429 protects the previous profile after a restart',
      () async {
        final app = _RestartingPlaces();
        addTearDown(app.close);
        await app.open();
        app.expectBothProfilesReady();
        final previous = app.cloud.only.amneziaKey;
        app.handset.prepared.remove(VpnProtocol.wireGuard);
        app.cloud.beforeRequest['attach wireguard'] = () async => throw limited;
        await app.comeBack();
        await app.controller.changeLocationAndConnect(app.location(second));
        await app.settle();
        expect(app.controller.notice?.arguments['code'], limited.code);
        expect(app.preferences.selectedLocation, second);
        final requests = app.places.families.length;
        app.close();
        await app.open();
        expect(app.controller.selectedLocation?.id, second);
        await app.tap();
        expect(app.controller.notice?.arguments['code'], limited.code);
        expect(app.places.families, hasLength(requests));
        expect(app.cloud.count('release amneziawg'), 0);
        expect(app.cloud.only.amneziaKey, previous);
        expect(app.handset.amneziaKey, previous);
        expect(app.cloud.only.location, first);
        expect(app.tunnel.starts, isEmpty);
      },
    );
  });
}

void enrolmentRefusalTests() {
  enrollmentRestartTests();
  group('audit10 enrolment', () {
    setUp(() {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
    });

    const first = 'frankfurt-01';
    const second = 'frankfurt-02';
    const lost = ApiNetworkException(stage: 'http');
    const busy = ApiException(
      statusCode: 503,
      errorCode: 'node_unavailable',
      retryAfterSeconds: 2,
    );

    Future<_PlacesApp> unanswered() async {
      final app = await _placesApp(
        ProtocolPreference.wireGuard,
        prepare: (app) {
          app.cloud.limit = 2;
          app.cloud.afterRequest['register'] = () async => throw lost;
        },
      );
      expect(app.cloud.only.location, first);
      expect(app.handset.device, isNull);
      app.close();
      app.hide(first);
      await app.open();
      app.expectKept(first);
      return app;
    }

    for (final refusal in const [
      busy,
      ApiException(statusCode: 503, errorCode: 'capacity_unavailable'),
      ApiException(statusCode: 403, errorCode: 'email_verification_required'),
      ApiException(statusCode: 409, errorCode: 'api_error'),
      ApiException(statusCode: 429, errorCode: 'api_error'),
    ]) {
      test(
        'keeps A on refresh and resume after refused B ($refusal)',
        () async {
          final app = await unanswered();
          app.cloud.beforeRequest['register'] = () async => throw refusal;
          await app.controller.changeLocationAndConnect(app.location(second));
          expect(app.cloud.beforeRequest, isEmpty);
          expect(app.handset.firstRegistrations['user-a']?.$2.id, first);
          await app.controller.refreshLocations();
          await app.controller.refreshDevices();
          await app.comeBack();
          app.expectKept(first);
          expect(app.cloud.only.location, first);
          expect(app.cloud.count('register'), 1);
          expect(app.tunnel.starts, isEmpty);
        },
      );
    }

    test('a late conflict restores A after cancellation of B', () async {
      final app = await unanswered();
      final sent = Completer<void>();
      final reply = Completer<void>();
      app.cloud.beforeRequest['register'] = () async {
        sent.complete();
        await reply.future;
        _Cloud._refuse(409, 'server_full');
      };
      final move = app.controller.changeLocationAndConnect(
        app.location(second),
      );
      await sent.future.timeout(const Duration(seconds: 5));
      expect(app.handset.firstRegistrations['user-a']?.$2.id, second);
      await app.controller.cancelConnectionAttempt();
      await app.controller.refreshLocations();
      reply.complete();
      await move;
      await app.comeBack();
      expect(app.handset.firstRegistrations['user-a']?.$2.id, first);
      expect(app.cloud.only.location, first);
      expect(app.cloud.count('register'), 1);
      expect(app.tunnel.starts, isEmpty);
    });

    test(
      'expiry and listing A again only recover the original device',
      () async {
        final app = await unanswered();
        final device = app.cloud.only.id;
        app.cloud.beforeRequest['register'] = () async =>
            throw const ApiException(
              statusCode: 429,
              errorCode: 'rate_limited',
              retryAfterSeconds: 1,
            );
        await app.controller.changeLocationAndConnect(app.location(second));
        expect(app.handset.firstRegistrations['user-a']?.$2.id, first);
        await Future<void>.delayed(const Duration(milliseconds: 1100));
        await app.comeBack();
        expect(app.cloud.only.location, first);
        app.places.unlisted.clear();
        await app.controller.refreshLocations();
        await app.settle();
        expect(app.cloud.only.location, first);
        expect(app.handset.device, device);
        expect(app.tunnel.starts, isEmpty);
      },
    );

    test(
      'a fresh explicit move after a refusal still binds the same key',
      () async {
        final app = await unanswered();
        final device = app.cloud.only.id;
        app.cloud.beforeRequest['register'] = () async =>
            _Cloud._refuse(409, 'account_changed_concurrently');
        await app.controller.changeLocationAndConnect(app.location(second));
        expect(app.handset.firstRegistrations['user-a']?.$2.id, first);
        app.close();
        await app.open();
        app.expectKept(first);
        expect(app.cloud.count('register'), 1);
        await app.controller.changeLocationAndConnect(app.location(second));
        await app.settle();
        app.expectConnected(second, VpnProtocol.wireGuard);
        expect(app.handset.device, device);
        expect(app.handset.firstRegistrations, isEmpty);
      },
    );

    for (final failure in const <ApiFailure>[
      lost,
      ApiException(statusCode: 500, errorCode: 'server_error'),
      ApiException(statusCode: 503, errorCode: 'api_error'),
      ApiProtocolException(statusCode: 201),
    ]) {
      test(
        'keeps B after a committed move with lost reply ($failure)',
        () async {
          final app = await unanswered();
          final device = app.cloud.only.id;
          app.cloud.afterRequest['register'] = () async => throw failure;
          await app.controller.changeLocationAndConnect(app.location(second));
          expect(app.cloud.only.location, second);
          expect(app.handset.firstRegistrations['user-a']?.$2.id, second);
          app.close();
          app.places.unlisted.clear();
          await app.open();
          expect(app.controller.selectedLocation?.id, second);
          expect(app.handset.device, device);
          expect(app.cloud.only.location, second);
          expect(app.tunnel.starts, isEmpty);
        },
      );
    }

    test('joined and later taps honour a node delay until expiry', () async {
      final reply = Completer<void>();
      final elapsed = Stopwatch();
      final retries = <Duration>[];
      final h = await _preparedHarness(
        preference: ProtocolPreference.wireGuard,
        prepare: (api, _) {
          api.registerDeviceFailures.add(busy);
          api.hooks['registerDevice'] = () async {
            if (reply.isCompleted) {
              retries.add(elapsed.elapsed);
            } else {
              await reply.future;
            }
          };
        },
      );
      final joined = h.controller.connect();
      await pumpEventQueue();
      expect(h.controller.isConnecting, isTrue);
      elapsed.start();
      reply.complete();
      await joined;
      expect(h.controller.notice?.arguments['seconds'], 2);
      await h.controller.connect();
      await h.controller.refreshDevices();
      await pumpEventQueue();
      expect(h.api.registerDeviceCalls, hasLength(1));
      expect(h.tunnel.starts, isEmpty);
      await Future<void>.delayed(const Duration(milliseconds: 2100));
      await h.controller.connect();
      await pumpEventQueue();
      expect(retries.single, greaterThanOrEqualTo(const Duration(seconds: 2)));
      expect(h.controller.currentDeviceId, 'device-current');
    });

    test('a local refusal does not delay a different node', () async {
      final h = await _preparedHarness(
        preference: ProtocolPreference.wireGuard,
        prepare: (api, _) => api.registerDeviceFailures.add(busy),
      );
      expect(h.api.registerDeviceCalls.single.locationId, first);
      await h.controller.changeLocationAndConnect(_frankfurt02);
      await pumpEventQueue();
      expect(h.api.registerDeviceCalls.map((call) => call.locationId), [
        first,
        second,
      ]);
    });
  });
}
