import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/api_exception.dart';
import 'package:fuzevpn_ios/core/models.dart';
import 'package:fuzevpn_ios/core/repositories.dart';

import 'session/support/session_harness.dart';

class _OfflineLogout extends SessionApi {
  @override
  Future<void> logout(String token) async {
    logoutTokens.add(token);
    throw const ApiNetworkException();
  }
}

class _DelayBinding extends SessionStore implements SessionRenewalStore {
  _DelayBinding(super.tunnel) : super(nativeModel: true);
  final ready = Completer<void>();
  final resume = Completer<void>();
  final trace = <String>[];

  @override
  Future<void> writeSession(AuthSession value, {String? userId}) async {
    expect(userId, accountB.userId);
    trace.add('liaison soumise');
    ready.complete();
    await resume.future;
    trace.add('liaison terminée');
    await super.writeSession(value, userId: userId);
  }

  @override
  Future<bool> logoutSession({
    String? userId,
    String? accessToken,
    SessionEndCause? deletion,
  }) async {
    expect(userId, isNull);
    expect(accessToken, 'token-b');
    trace.add('sortie non enregistrée');
    return false;
  }
}

void main() {
  test(
    'audit10 stockage ordre réel des appels à la sortie pendant la liaison',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final tunnel = SessionTunnel();
      final store = _DelayBinding(tunnel)
        ..activeUser = accountB.userId
        ..accountSessions[accountB.userId] = session(
          'token-b',
          DateTime.now().add(const Duration(minutes: 50)),
        );
      store.onClear = () async {
        store.trace.add('purge');
      };
      final api = _OfflineLogout()
        ..meScript['token-b'] = [const ApiNetworkException(), accountB];
      final controller = VpnAppController(
        api: api,
        sessionStore: store,
        preferences: SessionPreferences(),
        tunnel: tunnel,
      );
      addTearDown(() async {
        controller.dispose();
        await tunnel.close();
      });
      await controller.initialize();
      expect(controller.hasPendingAccountRestoration, isTrue);
      final restore = controller.retryAccountRestoration();
      await store.ready.future.timeout(const Duration(seconds: 5));
      expect(controller.hasPendingAccountRestoration, isTrue);
      expect(controller.isRestoringAccount, isTrue);
      final end = controller.signOut();
      await pumpEventQueue();
      expect(store.causes, isEmpty);
      expect(api.logoutTokens, ['token-b']);
      store.resume.complete();
      await Future.wait([end, restore]);
      debugPrint('audit10 stockage appels : ${store.trace.join(" / ")}');
      expect(store.trace, [
        'liaison soumise',
        'sortie non enregistrée',
        'liaison terminée',
        'purge',
      ]);
      expect(store.causes, [SessionEndCause.voluntary]);
      expect(controller.sessionTermination, isNull);
    },
  );
}
