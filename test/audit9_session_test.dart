import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/models.dart';
import 'package:fuzevpn_ios/core/repositories.dart';
import 'package:fuzevpn_ios/native_vpn_bridge.dart';

import 'session/support/session_harness.dart' as harness;
import 'support/audit5_comptes_harness.dart';

/// Chaque pause se place avant l'évaluation de la validité du jeton.
class _Server extends AccountsServer {
  final reads = <String>[];
  final deferred = <String, Completer<void>>{};

  @override
  Future<DeviceList> listDevices(String token) async {
    reads.add(token);
    final wait = deferred.remove(token);
    if (wait != null) await wait.future;
    return super.listDevices(token);
  }
}

class _Reader extends harness.SessionApi {
  final entered = Completer<void>();
  final released = Completer<void>();

  @override
  Future<UserProfile> me(String token) async {
    if (token == 'old') {
      entered.complete();
      await released.future;
    }
    return super.me(token);
  }
}

void main() {
  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.iOS);
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  group('audit9 session', () {
    late _Server api;
    late AccountsStore store;
    late VpnAppController c;

    void rotate(String next) {
      store.rotateOnce = () {
        api.sessions.clear();
        api.sessions[next] = api.registeredAccount;
        return harness.session(next);
      };
    }

    setUp(() async {
      api = _Server();
      api.sessions['A'] = api.registeredAccount;
      store = AccountsStore()
        ..deviceId = null
        ..session = harness.session('A');
      final tunnel = harness.SessionTunnel();
      c = VpnAppController(
        api: api,
        sessionStore: store,
        preferences: harness.SessionPreferences(),
        tunnel: tunnel,
      );
      addTearDown(() async {
        c.dispose();
        await tunnel.close();
      });
      await c.initialize();
      await pumpEventQueue();
      expect(c.isSignedIn, isTrue);
      api.reads.clear();
    });

    for (final via in ['aucun', 'retour', 'lecture concurrente']) {
      final replaced = via != 'aucun';
      test('refus tardif du second envoi, remplacement par $via', () async {
        // A est refusé. La lecture est relancée avec B.
        api.sessions.clear();
        rotate('B');
        final b = api.deferred['B'] = Completer<void>();
        final old = c.refreshDevices();
        await pumpEventQueue();
        expect(api.reads, ['A', 'B']);
        expect(c.token, 'B');
        api.sessions.clear();
        if (replaced) {
          // L'app récupère une nouvelle rotation, puis vérifie C sur le service.
          rotate('C');
          if (via == 'retour') await c.onAppResumed();
          await c.refreshDevices();
          expect(c.token, 'C');
          expect(c.deviceListMayBeOutdated, isFalse);
          expect(api.reads, ['A', 'B', if (via != 'retour') 'B', 'C']);
          expect(c.isSignedIn, isTrue);
        }
        b.complete();
        await old;
        await pumpEventQueue();
        if (replaced) {
          expect(
            store.causes,
            isEmpty,
            reason: 'Seul B a été refusé, C a réussi',
          );
          expect(c.token, 'C');
          expect(c.isSignedIn, isTrue);
        } else {
          expect(store.causes, [SessionEndCause.expired]);
          expect(c.isSignedIn, isFalse);
        }
      });
    }

    for (final firstBeforeFailure in [false, true]) {
      test(
        'preuve de vie après 503 par rejeu, première lecture avant = $firstBeforeFailure',
        () async {
          final a = api.deferred['A'] = Completer<void>();
          Future<void>? reading;
          if (firstBeforeFailure) reading = c.refreshDevices();
          await pumpEventQueue();
          expect(api.reads, firstBeforeFailure ? ['A'] : isEmpty);
          api.down['deletion'] = refusal(503);
          final notice = await c.requestAccountDeletion(
            c.sessionIdentity!,
            password: 'fixture',
          );
          expect(notice?.messageKey, 'account.deletionFailed');
          reading ??= c.refreshDevices();
          await pumpEventQueue();
          expect(api.reads, ['A']);
          api.sessions.clear();
          api.down['me'] = networkDown;
          final before = api.count('me');
          rotate('B');
          a.complete();
          await reading;
          await pumpEventQueue();
          expect(api.count('me'), before + 1);
          expect(api.reads, ['A', 'B']);
          expect(c.token, 'B');
          expect(c.deviceListMayBeOutdated, isFalse);
          // Le GET avec B a réussi après le 503 malgré la panne de /me.
          // Une révocation indépendante ultérieure doit produire une expiration.
          api.sessions.clear();
          store.refuseRenewal = true;
          await c.refreshDevices();
          await pumpEventQueue();
          expect(c.isSignedIn, isFalse);
          expect(store.causes, [
            SessionEndCause.expired,
          ], reason: 'purges=${store.purges}, avis=${c.notice?.messageKey}');
          expect(store.purges, isEmpty);
        },
      );
    }
  });

  for (final transientRead in [false, true]) {
    test(
      'audit9 session lecture antérieure retenue après reconnexion, échec de lecture initial = $transientRead',
      () async {
        final tunnel = harness.SessionTunnel();
        final api = _Reader();
        final store = harness.SessionStore(tunnel, nativeModel: true)
          ..activeUser = 'guest-a'
          ..accountSessions['guest-a'] = harness.session('old');
        if (transientRead) {
          store.readFailure = const NativeVpnException(
            'secure_storage_read_failed',
          );
        }
        final c = VpnAppController(
          api: api,
          sessionStore: store,
          preferences: harness.SessionPreferences(),
          tunnel: tunnel,
        );
        addTearDown(() async {
          c.dispose();
          await tunnel.close();
        });
        final start = c.initialize();
        Future<void> reading;
        if (transientRead) {
          await start;
          expect(c.hasPendingAccountRestoration, isTrue);
          reading = c.retryAccountRestoration();
        } else {
          reading = start;
        }
        await api.entered.future;
        expect(c.isRestoringAccount, isTrue);
        await c.signOut();
        expect(c.sessionTermination, isNull);
        final admitted = await c.signIn(
          email: 'b@example.test',
          password: 'fixture',
        );
        expect(admitted, isTrue);
        expect(c.profile?.userId, 'registered-b');
        final before = (c.isRestoringAccount, c.isSignedIn, c.canShowHome);
        api.released.complete();
        await reading;
        await pumpEventQueue();
        expect(c.canShowHome, isTrue);
        expect(
          before,
          (false, true, true),
          reason: 'La lecture du premier compte ne doit plus retenir le second',
        );
      },
    );
  }
}
