// Distinguish an admission already requested at Back from another admission
// first requested after Back. No StoreKit or backend is contacted.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/guest_accounts.dart';
import 'package:fuzevpn_ios/core/play_billing.dart';

import 'session/support/session_harness.dart' as session;
import 'support/audit5_comptes_harness.dart';

class _Gate {
  final entered = Completer<void>();
  final released = Completer<void>();
  Future<void> wait() async {
    if (!entered.isCompleted) entered.complete();
    await released.future;
  }
}

class _Shop extends AppStoreGateway {
  _Gate? gate;
  @override
  Future<List<PlayPurchase>> queryOwnedPurchases() async {
    await gate?.wait();
    return super.queryOwnedPurchases();
  }
}

class _Server extends AccountsServer {
  _Gate? gate;
  final requests = <String>[];

  @override
  Future<GuestSessionResult> createGuestSession({
    required String guestCredential,
    bool termsAccepted = false,
    bool privacyAccepted = false,
  }) async {
    requests.add(guestCredential == oldCredential ? 'retained' : 'new');
    await gate?.wait();
    return super.createGuestSession(
      guestCredential: guestCredential,
      termsAccepted: termsAccepted,
      privacyAccepted: privacyAccepted,
    );
  }

  @override
  Future<GuestRestoreResult> restoreGuestSession({
    required String purchaseToken,
    required String guestCredential,
  }) async {
    requests.add('restore');
    final result = await super.restoreGuestSession(
      purchaseToken: purchaseToken,
      guestCredential: guestCredential,
    );
    subscription = activeSubscription;
    sessions[result.session.accessToken] = guestProfile(
      result.userId,
      canUseVpn: true,
    );
    return result;
  }
}

void main() {
  setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.iOS);
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  for (final discovery in [true, false]) {
    for (final alternate in [false, true]) {
      final step = discovery ? 'inventory' : 'retained request';
      final alternative = discovery ? 'receipt' : 'refused';
      test('audit9 guest G6 Back at $step, $alternative=$alternate', () async {
        final tunnel = session.SessionTunnel();
        final api = _Server();
        final shop = _Shop();
        final store = AccountsStore()..deviceId = null;
        if (!discovery) store.credential = oldCredential;
        final app = VpnAppController(
          api: api,
          sessionStore: store,
          preferences: session.SessionPreferences(),
          tunnel: tunnel,
          billingGateway: shop,
        );
        addTearDown(() async {
          app.dispose();
          await tunnel.close();
        });
        await app.initialize();
        await app.billing.loadPlans();
        expect(app.isSignedIn, isFalse);
        final gate = _Gate();
        if (discovery) {
          if (alternate) shop.owned = [storePurchase('101')];
          shop.gate = gate;
        } else {
          if (alternate) api.refusedCredentials[oldCredential] = unauthorized;
          api.gate = gate;
        }
        final preparing = app.beginGuestPurchase(app.billing.plans.first);
        await gate.entered.future.timeout(const Duration(seconds: 2));
        final atExit = List<String>.of(api.requests);
        expect(atExit, discovery ? <String>[] : ['retained']);
        // SubscriptionPaywallPage._leave on Back.
        app.billing.cancelPurchasePreparation();
        gate.released.complete();
        await preparing;
        await pumpEventQueue();
        expect(shop.launches, 0);
        expect(app.isGuestActionBusy, isFalse);
        expect(
          api.requests,
          atExit,
          reason:
              'signed in=${app.isSignedIn}, auto resume=${store.autoResume}',
        );
        expect(app.isSignedIn, !discovery && !alternate);
      });
    }
  }
}
