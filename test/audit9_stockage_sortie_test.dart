import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/repositories.dart';
import 'package:fuzevpn_ios/native_vpn_bridge.dart';

import 'session/support/session_harness.dart';

enum _Result { queued, unsent, readError }

class _LogoutStore extends SessionStore implements SessionRenewalStore {
  _LogoutStore(super.tunnel, this.result) : super(nativeModel: true);
  final _Result result;
  int attempts = 0;
  int queued = 0;

  @override
  Future<bool> logoutSession({
    String? userId,
    String? accessToken,
    SessionEndCause? deletion,
  }) async {
    attempts++;
    // La lecture échoue une fois. Le coffre est ensuite disponible
    // pour retenter la mise en file et la purge.
    if (attempts == 1) {
      if (result == _Result.unsent) return false;
      if (result == _Result.readError) {
        throw const NativeVpnException('secure_storage_read_failed');
      }
    }
    if (stored == null) return false;
    queued++;
    return true;
  }
}

void main() {
  for (final result in _Result.values) {
    test('audit9 recovery logout after native ${result.name}', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final tunnel = SessionTunnel();
      final store = _LogoutStore(tunnel, result)
        ..activeUser = guestA.userId
        ..accountSessions[guestA.userId] = session('token-a0')
        ..autoResume = true
        ..credential = guestCredential
        ..readFailure = const NativeVpnException('secure_storage_read_failed');
      final api = SessionApi();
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
      expect(controller.token, isNull);
      await controller.signOut();
      await pumpEventQueue();
      debugPrint(
        'audit9 native=${store.attempts} queued=${store.queued} '
        'Dart=${api.logoutTokens.length} cleared=${store.stored == null}',
      );
      expect(store.stored, isNull);
      expect(controller.sessionTermination, isNull);
      expect(store.queued + api.logoutTokens.length, greaterThan(0));
    });
  }
}
