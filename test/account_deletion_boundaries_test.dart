import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/api_client.dart';
import 'package:fuzevpn_ios/widgets/account_deletion_dialog.dart';

import 'session/support/session_harness.dart' as session;
import 'support/audit5_comptes_harness.dart';
import 'support/http_transport_doubles.dart';
import 'support/interface_harness.dart';

ApiClient _client(MemoryHttpRequest request) {
  final client = ApiClient(
    baseUri: Uri.parse('https://fixture.invalid/'),
    transport: IoApiHttpTransport(
      client: MemoryHttpClient(() async => request),
    ),
  );
  addTearDown(client.close);
  return client;
}

class _Settings extends AccountsServer implements DnsFilterApiRepository {
  _Settings(this.client);
  final ApiClient client;
  final preparing = Completer<void>();
  final prepared = Completer<void>();
  Completer<void>? heldDeletion;

  @override
  Future<void> deleteAccount(
    String token, {
    required String currentPassword,
  }) async {
    try {
      await super.deleteAccount(token, currentPassword: currentPassword);
    } finally {
      await heldDeletion?.future;
    }
  }

  @override
  Future<DnsFilterSettings> dnsFilter(String token) async =>
      const DnsFilterSettings(adBlocking: false, available: true);

  @override
  Future<DnsFilterSettings> updateDnsFilter({
    required String token,
    required bool adBlocking,
  }) => ApiRequestDeadline.prepareBeforeWrite(
    client,
    () => client.updateDnsFilter(token: token, adBlocking: adBlocking),
    prepare: () {
      preparing.complete();
      return prepared.future;
    },
  );
}

class _Cleanup extends AccountsStore {
  Completer<SessionTerminationResult>? waiting;
  bool failWrites = false;

  @override
  Future<SessionTerminationResult> clearSession({bool expired = false}) {
    if (failWrites) throw StateError('failed write');
    return waiting?.future ?? super.clearSession(expired: expired);
  }
}

Future<VpnAppController> _start(AccountsServer api, AccountsStore store) async {
  api.sessions['A'] = api.registeredAccount;
  store
    ..deviceId = null
    ..session = session.session('A');
  final tunnel = session.SessionTunnel();
  final controller = VpnAppController(
    api: api,
    sessionStore: store,
    preferences: session.SessionPreferences(),
    tunnel: tunnel,
  );
  addTearDown(() async {
    controller.dispose();
    await tunnel.close();
  });
  await controller.initialize();
  return controller;
}

Future<AppNotice?> _delete(VpnAppController controller) => controller
    .requestAccountDeletion(controller.sessionIdentity!, password: 'fixture');

void main() {
  setUpAll(loadAppFonts);
  group('deletion ordering', () {
    setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.iOS);
    tearDown(() => debugDefaultTargetPlatformOverride = null);

    for (final secondFailure in [null, 'before reply', 'after reply']) {
      test('PUT after storage confirms only the preceding 503 '
          '(later 503: $secondFailure)', () async {
        final sent = Completer<void>();
        final reply = Completer<MemoryHttpResponse>();
        // The IO transport closes the request.
        // ignore: close_sinks
        final request = MemoryHttpRequest(() {
          sent.complete();
          return reply.future;
        });
        final api = _Settings(_client(request));
        final store = AccountsStore();
        final controller = await _start(api, store);
        await pumpEventQueue();
        await controller.loadAdBlocker();
        final saving = controller.setAdBlocking(true);
        await api.preparing.future.timeout(const Duration(seconds: 3));
        api.down['deletion'] = refusal(503);
        expect(
          (await _delete(controller))?.messageKey,
          'account.deletionFailed',
        );
        expect(request.bytes, isEmpty);
        api.prepared.complete();
        await sent.future.timeout(const Duration(seconds: 3));
        expect(utf8.decode(request.bytes), '{"ad_blocking":true}');
        Future<AppNotice?>? pending;
        if (secondFailure == 'after reply') {
          api.heldDeletion = Completer<void>();
          pending = _delete(controller);
        } else if (secondFailure != null) {
          expect(
            (await _delete(controller))?.messageKey,
            'account.deletionFailed',
          );
        }
        final response = MemoryHttpResponse();
        response.headers.set('cache-control', 'no-store');
        response.controller.add(
          utf8.encode('{"ad_blocking":true,"available":true}'),
        );
        unawaited(response.controller.close());
        reply.complete(response);
        await saving;
        expect(controller.adBlocking, isTrue);
        if (pending != null) {
          expect(api.count('deletion'), 2);
          expect(controller.deletingAccount, isTrue);
          api.heldDeletion!.complete();
          expect((await pending)?.messageKey, 'account.deletionFailed');
        }
        expect(api.count('deletion'), secondFailure != null ? 2 : 1);
        api.sessions.clear();
        store.refuseRenewal = true;
        await controller.refreshDevices();
        await pumpEventQueue();
        expect(
          store.causes,
          secondFailure != null
              ? [SessionEndCause.deletedAccount, SessionEndCause.voluntary]
              : [SessionEndCause.expired],
        );
        expect(store.purges.isEmpty, secondFailure == null);
      });
    }

    for (final probable in [true, false]) {
      test('cleanup after a storage error keeps its outcome only until '
          'a new account (probable: $probable)', () async {
        final api = AccountsServer();
        final store = _Cleanup()..failWrites = true;
        final controller = await _start(api, store);
        await pumpEventQueue();
        if (probable) api.down['deletion'] = refusal(503);
        await _delete(controller);
        if (probable) {
          api.sessions.clear();
          store.refuseRenewal = true;
          await controller.refreshDevices();
          await pumpEventQueue();
        }
        final key = probable
            ? 'account.deletionProbablyProcessed'
            : 'account.deletionAccepted';
        expect(controller.sessionTermination?.sessionCleared, isFalse);
        expect(controller.deletionCleanupNotice?.messageKey, key);
        final failed = controller.sessionTermination;
        store.failWrites = false;
        await controller.retrySessionTermination(expected: failed);
        expect(controller.sessionTermination, isNull);
        expect(controller.notice?.messageKey, key);
        expect(api.count('deletion'), 1);
        expect(
          store.purges.where((p) => p.startsWith('device:')),
          hasLength(1),
        );
        store.refuseRenewal = false;
        api.registeredAccount = const UserProfile(userId: 'other');
        expect(
          await controller.signIn(email: 'b@example.test', password: 'fixture'),
          isTrue,
        );
        expect(controller.profile?.userId, 'other');
        expect(controller.notice?.messageKey, isNot(key));
        final ends = store.causes.length;
        await controller.retrySessionTermination(expected: failed);
        expect(controller.profile?.userId, 'other');
        expect(store.causes, hasLength(ends));
        await controller.signOut();
        expect(controller.notice, isNull);
      });
    }
  });

  for (final status in [202, 204]) {
    test(
      'guest deletion $status releases the stream without waiting for it',
      () async {
        final cleanup = Completer<void>();
        final response = MemoryHttpResponse(
          statusCode: status,
          cleanup: () => cleanup.future,
        );
        final client = _client(MemoryHttpRequest(() async => response));
        try {
          await client
              .requestAccountDeletion('guest')
              .timeout(const Duration(seconds: 2));
          expect(response.cancelled, isTrue);
        } finally {
          cleanup.complete();
          await response.controller.close();
        }
      },
    );
  }

  for (final status in [204, 401, 429]) {
    test('registered deletion never accepts $status', () async {
      final response = MemoryHttpResponse(statusCode: status);
      if (status == 429) response.headers.set('retry-after', '90');
      if (status != 204) {
        response.controller.addError(const HttpException('cut'));
      }
      unawaited(response.controller.close());
      final client = _client(MemoryHttpRequest(() async => response));
      await expectLater(
        client.deleteAccount('a', currentPassword: 'fixture'),
        throwsA(
          isA<ApiException>()
              .having((e) => e.statusCode, 'status', status)
              .having((e) => e.code, 'code', 'api_error')
              .having(
                (e) => e.retryAfterSeconds,
                'delay',
                status == 429 ? 90 : null,
              ),
        ),
      );
    });
  }

  test(
    'a 202 with a required migration payload still fails on interruption',
    () async {
      final response = MemoryHttpResponse(statusCode: 202);
      response.headers.set('cache-control', 'no-store');
      response.controller.addError(const HttpException('cut'));
      unawaited(response.controller.close());
      final client = _client(MemoryHttpRequest(() async => response));
      await expectLater(
        client.startLocationMigration(
          token: 'a',
          deviceId: 'device',
          locationId: 'paris',
        ),
        throwsA(isA<ApiNetworkException>()),
      );
    },
  );

  testWidgets('late 202 headers cannot confirm an expired deletion', (
    tester,
  ) async {
    final headers = Completer<MemoryHttpResponse>();
    // Closed by the IO transport.
    // ignore: close_sinks
    final outgoing = MemoryHttpRequest(() => headers.future);
    final client = _client(outgoing);
    final expired = expectLater(
      client.deleteAccount('a', currentPassword: 'fixture'),
      throwsA(
        isA<ApiNetworkException>()
            .having((e) => e.code, 'code', 'network_timeout')
            .having((e) => e.definitelyNotSent, 'not sent', isFalse),
      ),
    );
    await tester.pump();
    expect(outgoing.closeCalls, 1);
    await tester.pump(const Duration(seconds: 21));
    await expired;
    final late = MemoryHttpResponse(statusCode: 202);
    headers.complete(late);
    await tester.pump();
    expect(late.cancelled, isTrue);
    await late.controller.close();
  });

  testWidgets('a late native result cannot hide a completed retry', (
    tester,
  ) async {
    final initial = Completer<SessionTerminationResult>();
    final store = _Cleanup()..waiting = initial;
    final api = AccountsServer();
    final controller = await _start(api, store);
    final sent = _delete(controller);
    await tester.pump();
    expect(
      controller.deletionCleanupNotice?.messageKey,
      'account.deletionAccepted',
    );
    await tester.pump(const Duration(seconds: 31));
    await sent;
    expect(controller.sessionTermination?.inProgress, isFalse);
    store.waiting = null;
    await controller.retrySessionTermination();
    initial.complete(
      const SessionTerminationResult(
        tunnelStopped: false,
        sessionCleared: true,
      ),
    );
    await tester.pump();
    expect(controller.sessionTermination, isNull);
    expect(controller.notice?.messageKey, 'account.deletionAccepted');
    expect(api.count('deletion'), 1);
  }, variant: iosOnly);

  testWidgets(
    'a late deletion reply does not offer a retry after the same account signs back in',
    (tester) async {
      usePhone(tester, phone15);
      final h = await InterfaceHarness.account(hasPassword: true);
      addTearDown(h.close);
      final answer = Completer<void>();
      h.api.deletionGate = answer.future;
      await h.showHome(tester);
      final context = tester.element(find.byType(Scaffold).first);
      unawaited(showAccountDeletionRequest(context, h.controller));
      await tester.pumpAndSettle();
      await confirmDeletion(tester);
      expect(h.api.deletions, 1);
      await h.controller.signOut();
      expect(
        await h.controller.signIn(email: 'b@example.test', password: 'fixture'),
        isTrue,
      );
      answer.complete();
      await tester.pumpAndSettle();
      expect(h.controller.profile?.userId, 'registered-b');
      expect(h.controller.notice, isNull);
      expect(find.byType(AlertDialog), findsNothing);
      expect(h.api.deletions, 1);
    },
    variant: iosOnly,
  );

  testWidgets(
    'reset failure shows its first line and a reachable support reference',
    (tester) async {
      usePhone(tester, phoneSe, textScale: 2.76);
      final h = await InterfaceHarness.account(hasPassword: false);
      addTearDown(h.close);
      h.api.onReset = () async => throw const ApiException(
        statusCode: 500,
        errorCode: 'server_error',
        requestId: 'R7A',
      );
      await h.showHome(tester);
      final context = tester.element(find.byType(Scaffold).first);
      unawaited(showAccountDeletionRequest(context, h.controller));
      await tester.pumpAndSettle();
      final button = find.byKey(
        const ValueKey('delete-account-forgot-password'),
      );
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();
      final message = find.text(french.notice_api_message('server_error'));
      expect(message.hitTestable(at: const Alignment(0, -.95)), findsOneWidget);
      final reference = find.textContaining('R7A');
      await tester.ensureVisible(reference);
      await tester.pumpAndSettle();
      expect(reference.hitTestable(), findsOneWidget);
      expect(h.api.resetCalls, 1);
      expect(h.api.deletions, 0);
      expect(h.controller.notice, isNull);
    },
    variant: iosOnly,
  );
}
