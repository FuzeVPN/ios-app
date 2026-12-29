// What an account shows once its session, its guest, its address or its
// subscription changed: notices that leave with their cause, a profile read
// again when the server contradicts it, a creation that is never called a
// failure, and a tunnel that can be stopped while the app is still opening.
import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/amneziawg.dart';
import 'package:fuzevpn_ios/core/api_client.dart'
    show ApiClient, IoApiHttpTransport;
import 'package:fuzevpn_ios/core/api_exception.dart';
import 'package:fuzevpn_ios/core/google_auth.dart';
import 'package:fuzevpn_ios/core/google_credentials.dart';
import 'package:fuzevpn_ios/core/guest_accounts.dart';
import 'package:fuzevpn_ios/core/models.dart';
import 'package:fuzevpn_ios/core/play_billing.dart';
import 'package:fuzevpn_ios/core/repositories.dart';
import 'package:fuzevpn_ios/features/auth/guest_claim_page.dart';
import 'package:fuzevpn_ios/features/billing/subscription_card.dart';
import 'package:fuzevpn_ios/features/home/home_shell.dart';
import 'package:fuzevpn_ios/google_auth_controller.dart';
import 'package:fuzevpn_ios/native_vpn_bridge.dart';
import 'package:fuzevpn_ios/widgets/notice_card.dart';

import 'session/support/session_harness.dart' as s;
import 'support/audit5_comptes_harness.dart';
import 'support/interface_harness.dart';

const _token = 'stored-token';
const _email = 'new@example.test';
const _password = 'fixture-password-1';

class _NeverOpens extends Fake implements HttpClient {
  int openings = 0;
  @override
  Duration? connectionTimeout;
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) {
    openings++;
    return Completer<HttpClientRequest>().future;
  }
}

UserProfile _registered({
  String userId = 'registered-user',
  bool? verified = true,
  bool canUseVpn = true,
}) => UserProfile(
  userId: userId,
  email: _email,
  hasSessionCapabilities: true,
  emailVerified: verified,
  canUseVpn: canUseVpn,
);

/// The rules of the server these accounts meet.
class _Server extends AccountsServer
    implements GoogleAuthApiRepository, AmneziaApiRepository {
  /// Whether a purchase context opens the offers.
  bool purchaseAllowed = true;

  /// A credential the server never saw needs the consents (400).
  bool knowsEveryGuest = true;

  /// The profile read waits for this gate.
  Completer<void>? meGate;

  /// Runs with each device registration received.
  VoidCallback? onRegister;

  /// After an accepted creation: /me fails, the answer is lost, no e-mail.
  Object? failureAfterClaim;
  bool loseClaimAnswer = false;
  bool emailSent = true;
  int resent = 0;

  Completer<void>? holdDeletion;
  ApiClient? deletionApi;

  @override
  Future<void> deleteAccount(
    String token, {
    required String currentPassword,
  }) async {
    if (deletionApi != null) {
      await deletionApi!.deleteAccount(token, currentPassword: currentPassword);
      return;
    }
    await super.deleteAccount(token, currentPassword: currentPassword);
    await holdDeletion?.future;
  }

  @override
  Future<UserProfile> me(String token) async {
    await meGate?.future;
    return super.me(token);
  }

  @override
  Future<List<Location>> locations() async => const <Location>[s.frankfurt];

  @override
  Future<BillingPurchaseContext> getPurchaseContext(String token) async =>
      BillingPurchaseContext(
        obfuscatedAccountId: storeOwner,
        purchaseAllowed: purchaseAllowed && !subscription.hasAccess,
      );

  @override
  Future<GuestSessionResult> createGuestSession({
    required String guestCredential,
    bool termsAccepted = false,
    bool privacyAccepted = false,
  }) async {
    if (!knowsEveryGuest &&
        !guests.containsKey(guestCredential) &&
        !(termsAccepted && privacyAccepted) &&
        down['guest'] == null) {
      calls.add('guest');
      throw refusal(400, 'invalid_guest_request');
    }
    return super.createGuestSession(guestCredential: guestCredential);
  }

  @override
  Future<GuestClaimResult> claimGuestAccount({
    required String token,
    required String email,
    required String password,
  }) async {
    calls.add('claim');
    if (down['claim'] case final Object failure) throw failure;
    sessions[token] = _registered(userId: 'guest-1', verified: false);
    if (failureAfterClaim case final Object failure) down['me'] = failure;
    if (loseClaimAnswer) throw const ApiNetworkException();
    return GuestClaimResult(
      emailVerified: false,
      verificationEmailSent: emailSent,
    );
  }

  Completer<void>? resendGate;

  /// A confirmed address is accepted too, without any e-mail.
  @override
  Future<void> resendVerification(String token) async {
    calls.add('resend');
    if (resendGate != null) await resendGate!.future;
    if (down['resend'] case final Object failure) throw failure;
    if (sessions[token]?.hasVerifiedEmail != true) resent++;
  }

  @override
  Future<DeviceConfiguration> registerDevice({
    required String token,
    required String name,
    required String publicKey,
    required String locationId,
    bool requestIpv6 = false,
  }) async {
    calls.add('register');
    onRegister?.call();
    if (down['register'] case final Object failure) throw failure;
    return s.deviceConfiguration;
  }

  @override
  Future<OpenVpnActivation> createOpenVpnProfile({
    required String token,
    required String deviceId,
    required String csrPem,
    bool requestIpv6 = false,
  }) async => s.openVpnActivation;

  @override
  Future<GoogleBrowserContext> createGoogleBrowserContext({
    String? token,
    String? browserContextToken,
  }) async => GoogleBrowserContext(
    browserContextToken: 'browser-fixture',
    authGeneration: 1,
    expiresAt: DateTime.utc(2099),
  );

  @override
  Future<GoogleAuthChallenge> createGoogleChallenge({
    required GoogleBrowserContext browserContext,
    required String purpose,
    String? token,
  }) async => GoogleAuthChallenge(
    challengeId: 'challenge-fixture',
    nonce: 'nonce-fixture',
    contextToken: 'ticket-fixture',
    expiresAt: DateTime.utc(2099),
  );

  @override
  Future<GoogleAuthResult> verifyGoogleCredential({
    required GoogleBrowserContext browserContext,
    required String contextToken,
    required String challengeId,
    required String credential,
  }) async {
    sessions['google-token'] = const UserProfile(
      userId: 'registered-user',
      emailVerified: true,
      authMethods: ['google'],
    );
    return GoogleAuthenticatedResult(
      session: AuthSession(
        accessToken: 'google-token',
        expiresAt: DateTime.utc(2099),
      ),
    );
  }
}

class _Google implements GoogleCredentialGateway, GooglePendingAuthStore {
  String? pending;

  @override
  Future<GoogleCredentialCapabilities> getCapabilities() async =>
      const GoogleCredentialCapabilities(supported: true);
  @override
  Future<GoogleCredentialResult> signIn({
    required String requestId,
    required String serverClientId,
    required String nonce,
  }) async => GoogleCredentialResult(requestId: requestId, idToken: 'jwt');
  @override
  Future<void> cancelSignIn({required String requestId}) async {}
  @override
  Future<void> clearCredentialState() async {}
  @override
  Future<String?> readPendingAuthentication() async => pending;
  @override
  Future<void> writePendingAuthentication(String payload) async =>
      pending = payload;
  @override
  Future<void> clearPendingAuthentication() async => pending = null;
}

class _Store extends AccountsStore {
  bool rotateOnRenewal = false;
  @override
  Future<SessionRenewal> ensureFreshSession({
    String? userId,
    bool force = false,
    String? refusedAccessToken,
  }) async {
    if (force && rotateOnRenewal) {
      session = AuthSession(
        accessToken: 'fresh-token',
        expiresAt: DateTime.utc(2099),
      );
    }
    return super.ensureFreshSession(
      userId: userId,
      force: force,
      refusedAccessToken: refusedAccessToken,
    );
  }

  @override
  Future<void> writeCurrentDeviceId({
    required String userId,
    required String deviceId,
  }) async => this.deviceId = deviceId;
}

/// Remembers the reminder of an address to confirm.
class _Preferences extends s.SessionPreferences {
  final verification = <bool>[];

  @override
  Future<String?> readLocale() async => 'fr';

  @override
  Future<void> writeVerificationNeeded({
    required String userId,
    required bool value,
  }) async => verification.add(value);
}

/// Prepares its profiles in the background, as the iPhone does.
class _PreparingTunnel extends s.SessionTunnel implements PreparedVpnGateway {
  @override
  Future<bool> hasCachedProfile({
    required String accountId,
    required String deviceId,
    required String locationId,
    required bool amnezia,
  }) async => false;
  @override
  Future<void> discardPreparedProfile({
    required String accountId,
    required String deviceId,
    required String locationId,
    required bool amnezia,
  }) async {}
}

/// With [profile], its session is already stored. The phone has no device.
class _Harness {
  _Harness({UserProfile? profile, s.SessionTunnel? tunnel})
    : tunnel = tunnel ?? s.SessionTunnel() {
    store.deviceId = null;
    if (profile == null) return;
    server.sessions[_token] = profile;
    store.session = AuthSession(
      accessToken: _token,
      expiresAt: DateTime.utc(2099),
    );
    if (profile.isGuest) {
      store
        ..credential = oldCredential
        ..autoResume = true;
      server.guests[oldCredential] = profile.userId;
    }
  }

  static Future<_Harness> start({
    UserProfile? profile,
    s.SessionTunnel? tunnel,
    BillingSubscription? subscription,
  }) async {
    final h = _Harness(profile: profile, tunnel: tunnel);
    addTearDown(h.close);
    if (subscription != null) h.server.subscription = subscription;
    await h.controller.initialize();
    await pumpEventQueue();
    return h;
  }

  static Future<_Harness> guest() =>
      start(profile: guestProfile('guest-1', canUseVpn: true));

  final server = _Server();
  final store = _Store();
  final s.SessionTunnel tunnel;
  final preferences = _Preferences();
  final shop = LaunchCheckGateway();
  final google = _Google();
  late VpnAppController controller = _open();

  VpnAppController _open() => VpnAppController(
    api: server,
    sessionStore: store,
    preferences: preferences,
    tunnel: tunnel,
    billingApi: server,
    billingGateway: shop,
    googleGateway: google,
    googlePendingStore: google,
  );

  String? get code => controller.notice?.arguments['code'] as String?;

  Future<void> relaunch() async {
    controller.dispose();
    controller = _open();
    await controller.initialize();
    await pumpEventQueue();
  }

  /// The app leaves the screen, then comes back.
  Future<void> away() async {
    controller.billing.onAppLifecycleLeft(hidden: true);
    controller.onAppPaused();
    controller.billing.onAppLifecycleResumed();
    await controller.onAppResumed();
    await pumpEventQueue();
  }

  Future<bool> claim() => controller.claimGuestAccount(
    email: _email,
    password: _password,
    onCredentialsAccepted: () => offered++,
  );
  int offered = 0;

  /// Every session of the account was closed, by a new password for one.
  Future<void> expire() async {
    server.sessions.clear();
    store.refuseRenewal = true;
    await controller.refreshDevices();
    await pumpEventQueue();
    expect(controller.isSignedIn, isFalse);
    expect(code, 'unauthorized');
    store.refuseRenewal = false;
  }

  Future<void> close() async {
    controller.dispose();
    await tunnel.close();
  }
}

/// The controller works outside of the test clock.
Future<T> _live<T>(WidgetTester tester, Future<T> Function() work) async =>
    (await tester.runAsync(work)) as T;

void main() {
  setUpAll(loadAppFonts);

  void onIos() {
    setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.iOS);
    tearDown(() => debugDefaultTargetPlatformOverride = null);
  }

  group('audit7 session', () {
    onIos();

    test(
      'claim accepted before restart clears its stale guest credential',
      () async {
        final h = await _Harness.guest();
        h.server.failureAfterClaim = networkDown;
        expect(await h.claim(), isTrue);
        await pumpEventQueue();
        h.server.down.remove('me');
        await h.relaunch();
        expect(h.controller.profile?.isGuest, isFalse);
        expect(h.store.autoResume, isFalse);
        expect(h.store.credential, isNull);
      },
    );

    for (final (label, body, expected) in [
      ('a 401 with a missing error body does not replay a password', '', 1),
      (
        'control: a named password refusal is never replayed',
        '{"error":"invalid_current_password"}',
        1,
      ),
      (
        'control: an explicit session refusal can be retried',
        '{"error":"unauthorized"}',
        2,
      ),
    ]) {
      test(label, () async {
        final h = await _Harness.start(profile: _registered());
        h.server.once['deletion'] = [
          ApiException.fromResponse(statusCode: 401, body: body),
          refusal(401, 'invalid_current_password'),
        ];
        // The native side returns a fresh token if renewal is requested.
        h.store.rotateOnRenewal = true;
        h.server.sessions['fresh-token'] = _registered();
        await h.controller.requestAccountDeletion(
          h.controller.sessionIdentity!,
          password: _password,
        );
        expect(
          h.server.count('deletion'),
          expected,
          reason: 'rotated=${h.controller.token != _token}',
        );
      });
    }

    test(
      'a revoked guest at expiry can leave the expired session after reconnecting',
      () async {
        final h = _Harness(profile: guestProfile('guest-1', canUseVpn: true));
        addTearDown(h.close);
        var now = DateTime.utc(2099);
        h.store.session = AuthSession.fromJson({
          'access_token': _token,
          'expires_at': now.add(const Duration(hours: 1)).toIso8601String(),
        }, serverClock: () => now);
        h.server.subscription = activeSubscription;
        await h.controller.initialize();
        await pumpEventQueue();
        expect(h.controller.canShowHome, isTrue);
        expect(h.controller.isConnected, isFalse);
        now = now.add(const Duration(hours: 1));
        h.server.sessions.clear();
        h.server.refusedCredentials[oldCredential] = unauthorized;
        h.server.down['subscription'] = unauthorized;
        await h.away();
        await h.controller.connect();
        await h.controller.connect();
        await pumpEventQueue();
        expect(
          h.controller.isSignedIn,
          isFalse,
          reason:
              'notice=${h.controller.notice?.messageKey}; calls=${h.server.calls}',
        );
      },
    );

    test(
      'a second refused form never offers its credentials for the first account',
      () async {
        final h = await _Harness.start(
          profile: guestProfile('guest-1', canUseVpn: true),
          subscription: activeSubscription,
        );
        h.server.failureAfterClaim = networkDown;
        expect(await h.claim(), isTrue);
        await pumpEventQueue();
        expect(h.offered, 1);
        expect(h.controller.canShowHome, isTrue);
        h.server.down.remove('me');
        h.server.down['claim'] = refusal(409, 'account_login_required');
        var offered = false;
        final ok = await h.controller.claimGuestAccount(
          email: 'different@example.test',
          password: 'different-password-1',
          onCredentialsAccepted: () => offered = true,
        );
        expect(
          (ok, offered),
          (false, false),
          reason: 'profile A=${h.controller.profile?.email == _email}',
        );
      },
    );

    test(
      'an accepted deletion supersedes a concurrent expiry of that session',
      () async {
        final h = await _Harness.start(profile: _registered());
        final gate = h.server.holdDeletion = Completer<void>();
        final deletion = h.controller.requestAccountDeletion(
          h.controller.sessionIdentity!,
          password: _password,
        );
        await pumpEventQueue();
        expect(h.server.count('deletion'), 1);
        expect(h.controller.deletingAccount, isTrue);
        h.server.sessions.clear();
        h.store.refuseRenewal = true;
        final refresh = h.controller.refreshDevices();
        await pumpEventQueue();
        gate.complete();
        await refresh;
        await deletion;
        await pumpEventQueue();
        expect(h.controller.isSignedIn, isFalse);
        expect(
          h.store.causes,
          contains(SessionEndCause.deletedAccount),
          reason:
              'notice=${h.controller.notice?.messageKey}; code=${h.code}; purges=${h.store.purges}',
        );
        expect(h.controller.notice?.messageKey, 'account.deletionAccepted');
      },
    );

    test(
      'a confirmed address plus failed read does not promise a new email',
      () async {
        final h = await _Harness.start(profile: _registered(verified: false));
        h.server.sessions[_token] = _registered();
        h.server.down['me'] = networkDown;
        await h.controller.resendVerification();
        expect(h.server.count('resend'), 1);
        expect(h.server.resent, 0);
        expect(h.code, isNot('verification_email_sent'));
      },
    );

    test(
      'the timeout of an unopened connection cannot imply account deletion',
      () async {
        final h = await _Harness.start(profile: _registered());
        final client = _NeverOpens();
        h.server.deletionApi = ApiClient(
          transport: IoApiHttpTransport(
            client: client,
            requestTimeout: const Duration(milliseconds: 200),
          ),
        );
        final result = await h.controller.requestAccountDeletion(
          h.controller.sessionIdentity!,
          password: _password,
        );
        expect(client.openings, greaterThan(0));
        expect(result?.messageKey, 'account.deletionFailed');
        h.server.sessions.clear();
        h.store.refuseRenewal = true;
        await h.controller.refreshDevices();
        await pumpEventQueue();
        expect(
          h.store.causes,
          isNot(contains(SessionEndCause.deletedAccount)),
          reason:
              'notice=${h.controller.notice?.messageKey}; purges=${h.store.purges}',
        );
      },
    );
  });

  group('audit7 verification email', () {
    onIos();
    test('concurrent resends share their pending request', () async {
      final h = await _Harness.start(profile: _registered(verified: false));
      final hold = h.server.resendGate = Completer<void>();
      final first = h.controller.resendVerification();
      await pumpEventQueue();
      expect(h.server.count('resend'), 1);
      final second = h.controller.resendVerification();
      await pumpEventQueue();
      final posts = h.server.count('resend');
      hold.complete();
      await Future.wait([first, second]);
      expect(posts, 1, reason: 'One request is still in progress');
      expect(h.server.resent, 1);
    });
  });

  group('opening the app over a running VPN', () {
    Future<_Harness> opening(
      WidgetTester tester,
      VpnRuntimeState state, {
      Phone phone = phone15,
      double textScale = 1,
    }) async {
      usePhone(tester, phone, textScale: textScale);
      final h = _Harness(profile: _registered())
        ..server.meGate = Completer<void>()
        ..tunnel.state = state;
      addTearDown(h.close);
      await tester.pumpWidget(FuzeVpnApp(controller: h.controller));
      await tester.pump(const Duration(seconds: 1));
      expect(h.controller.isInitializing, isTrue);
      return h;
    }

    for (final (phone, scale) in const [
      (phone15, 1.0),
      (phoneSe, 1.0),
      (phoneSe1, 3.12),
    ]) {
      testWidgets('a silent API hides neither its state nor its stop '
          '($phone, $scale)', (tester) async {
        final h = await opening(
          tester,
          s.connectedAt(s.frankfurt),
          phone: phone,
          textScale: scale,
        );
        expect(
          tester
              .widget<Text>(find.byKey(const ValueKey('startup-vpn-status')))
              .data,
          french.status_connected,
        );
        final stop = find.byKey(const ValueKey('startup-disconnect-vpn'));
        await tester.ensureVisible(stop);
        await tester.pump();
        await tester.tap(stop);
        await tester.pump(const Duration(seconds: 1));
        expect(h.tunnel.disconnectCalls, 1);
        expect(stop, findsNothing);
        expect(tester.takeException(), isNull);
        // The opening ends as usual, on the account it was waiting for.
        h.server.meGate!.complete();
        await tester.pump(const Duration(seconds: 1));
        expect(h.controller.isInitializing, isFalse);
        expect(h.controller.isSignedIn, isTrue);
        expect(h.controller.tunnelState.phase, VpnRuntimePhase.idle);
        await tester.pumpWidget(const SizedBox.shrink());
      }, variant: iosOnly);
    }

    testWidgets('without a tunnel there is nothing to stop', (tester) async {
      final h = await opening(
        tester,
        const VpnRuntimeState(phase: VpnRuntimePhase.idle),
      );
      expect(find.byType(OutlinedButton), findsNothing);
      expect(find.byKey(const ValueKey('startup-vpn-status')), findsNothing);
      h.server.meGate!.complete();
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpWidget(const SizedBox.shrink());
    }, variant: iosOnly);
  });

  group('a guest brought back', () {
    onIos();

    test('a first purchase that never reached the server announces no outage '
        'at the next openings', () async {
      final h = await _Harness.start();
      h.server.knowsEveryGuest = false;
      await h.controller.billing.loadPlans();
      final plan = h.controller.billing.plans.first;
      h.server.down['guest'] = networkDown;
      expect(await h.controller.beginGuestPurchase(plan), isFalse);
      final credential = h.store.credential;
      expect(credential, isNotNull);
      h.server.down.remove('guest');
      await h.relaunch();
      expect(h.controller.guestMessageKey, isNull);
      await h.away();
      expect(h.controller.guestMessageKey, isNull);
      expect(h.controller.notice, isNull);
      expect(h.server.count('guest'), greaterThanOrEqualTo(3));
      // Nothing was given up: the next purchase opens that same guest.
      expect(h.store.credential, credential);
      expect(h.store.autoResume, isTrue);
      await h.controller.billing.loadPlans();
      await h.controller.beginGuestPurchase(h.controller.billing.plans.first);
      expect(h.controller.profile?.isGuest, isTrue);
      expect(h.store.credential, credential);
      expect(h.shop.launches, 1);
    });

    test('a guest the server closed is no outage either', () async {
      final h = _Harness();
      addTearDown(h.close);
      h.store
        ..credential = oldCredential
        ..autoResume = true;
      h.server.refusedCredentials[oldCredential] = unauthorized;
      await h.controller.initialize();
      expect(h.server.count('guest'), 1);
      expect(h.controller.guestMessageKey, 'guest.credentialRejected');
      expect(h.controller.needsGuestChoice, isTrue);
      expect(h.controller.isSignedIn, isFalse);
      expect(h.store.credential, oldCredential);
    });

    test(
      'a real outage is still announced, then leaves with the recovery',
      () async {
        final h = _Harness(profile: guestProfile('guest-1', canUseVpn: true));
        addTearDown(h.close);
        h.store.session = null;
        h.server.down['guest'] = networkDown;
        await h.controller.initialize();
        expect(h.controller.isSignedIn, isFalse);
        expect(h.controller.guestMessageKey, 'guest.serviceUnavailable');
        h.server.down.remove('guest');
        await h.away();
        expect(h.controller.profile?.isGuest, isTrue);
        expect(h.controller.guestMessageKey, isNull);
      },
    );

    test('the recovery withdraws its own message only', () async {
      final h = _Harness(profile: guestProfile('guest-1', canUseVpn: true));
      addTearDown(h.close);
      h.store.session = null;
      h.server.down['guest'] = networkDown;
      await h.controller.initialize();
      // A restoration the user asked for meanwhile: same text or not, its
      // answer is not the recovery's to withdraw.
      expect(await h.controller.restoreGuestPurchases(), isFalse);
      expect(h.controller.guestMessageKey, 'billing.restoreEmpty');
      h.server.down.remove('guest');
      await h.away();
      expect(h.controller.profile?.isGuest, isTrue);
      expect(h.controller.guestMessageKey, 'billing.restoreEmpty');
    });

    /// The guest session expired and the app opened without a network.
    Future<s.SessionHarness> pending({VpnRuntimeState? tunnel}) async {
      final h = s.SessionHarness.guest(
        s.session('token-a0', s.pastExpiry),
        tunnel: tunnel ?? const VpnRuntimeState(phase: VpnRuntimePhase.idle),
      );
      addTearDown(h.close);
      h.api.createFailures.add(const ApiNetworkException());
      await h.controller.initialize();
      expect(h.controller.hasPendingAccountRestoration, isTrue);
      expect(h.controller.notice?.messageKey, 'guest.serviceUnavailable');
      return h;
    }

    test('a retry that fails again says so', () async {
      final h = await pending();
      h.api.createFailures.add(const ApiNetworkException());
      await h.controller.retryAccountRestoration();
      expect(h.controller.hasPendingAccountRestoration, isTrue);
      expect(h.controller.notice?.messageKey, 'guest.serviceUnavailable');
      // And the next one works.
      await h.controller.retryAccountRestoration();
      expect(h.controller.isSignedIn, isTrue);
      expect(h.controller.notice, isNull);
      expect(h.controller.guestMessageKey, isNull);
    });

    test('a refused retry ends the session at once, and says why', () async {
      final h = await pending();
      h.api.createFailures.add(s.unauthorized);
      await h.controller.retryAccountRestoration();
      expect(h.controller.hasPendingAccountRestoration, isFalse);
      expect(h.controller.notice?.arguments['code'], 'unauthorized');
      expect(h.store.causes, [SessionEndCause.expired]);
    });

    test('a refused retry never stops the tunnel still running', () async {
      final h = await pending(tunnel: s.connectedAt(s.frankfurt));
      h.api.createFailures.addAll([s.unauthorized, s.unauthorized]);
      await h.controller.retryAccountRestoration();
      expect(h.tunnel.disconnectCalls, 0);
      expect(h.controller.isConnected, isTrue);
      expect(h.controller.hasPendingAccountRestoration, isTrue);
      expect(h.controller.notice?.arguments['code'], 'unauthorized');
      // Stopped by the user, the next retry ends it.
      await h.controller.requestUserDisconnect();
      await pumpEventQueue();
      await h.controller.retryAccountRestoration();
      expect(h.controller.hasPendingAccountRestoration, isFalse);
      expect(h.controller.notice?.arguments['code'], 'unauthorized');
    });

    test('a return to the app that brings the guest back removes the notice; '
        'one that does not keeps saying it', () async {
      final h = await pending();
      h.api.createFailures.addAll([
        const ApiNetworkException(),
        s.unauthorized,
      ]);
      await h.controller.onAppResumed();
      expect(h.controller.notice?.messageKey, 'guest.serviceUnavailable');
      await h.controller.onAppResumed();
      expect(h.controller.hasPendingAccountRestoration, isTrue);
      expect(h.controller.notice?.arguments['code'], 'unauthorized');
      await h.controller.onAppResumed();
      await pumpEventQueue();
      expect(h.controller.isSignedIn, isTrue);
      expect(h.controller.notice, isNull);
      expect(h.controller.guestMessageKey, isNull);
    });

    test('signing out during a retry leaves no notice of it', () async {
      final h = await pending();
      final gate = Completer<void>();
      h.api
        ..onCreate = (() => gate.future)
        ..createFailures.add(const ApiNetworkException());
      final retry = h.controller.retryAccountRestoration();
      await pumpEventQueue();
      await h.controller.signOut();
      gate.complete();
      await retry;
      await pumpEventQueue();
      expect(h.controller.hasPendingAccountRestoration, isFalse);
      expect(h.controller.notice, isNull);
    });
  });

  group('an expired session signed in again', () {
    onIos();

    Future<_Harness> expired() async {
      final h = await _Harness.start(profile: _registered());
      await h.expire();
      return h;
    }

    test('with Google, the expiry notice is gone', () async {
      final h = await expired();
      await h.controller.googleAuth.begin(GoogleAuthPurpose.authenticate);
      await pumpEventQueue();
      expect(h.controller.profile?.isGuest, isFalse);
      expect(h.controller.notice, isNull);
    });

    test('with a purchase already made, the expiry notice is gone', () async {
      final h = await expired();
      h.shop.owned = [storePurchase('1')];
      await h.controller.restoreGuestPurchases();
      await pumpEventQueue();
      expect(h.controller.profile?.isGuest, isTrue);
      expect(h.controller.notice, isNull);
    });

    test('with a new purchase, the expiry notice is gone', () async {
      final h = await expired();
      await h.controller.billing.loadPlans();
      await h.controller.beginGuestPurchase(h.controller.billing.plans.first);
      await pumpEventQueue();
      expect(h.controller.profile?.isGuest, isTrue);
      expect(h.controller.notice, isNull);
    });

    test('nobody signed in again: a return to the app, or a restoration that '
        'fails, keeps it', () async {
      final h = await expired();
      await h.away();
      expect(h.code, 'unauthorized');
      h.shop.owned = [storePurchase('1')];
      h.server.down['guest-restore'] = networkDown;
      await h.controller.restoreGuestPurchases();
      expect(h.controller.isSignedIn, isFalse);
      expect(h.code, 'unauthorized');
    });
  });

  group('an account created by a guest', () {
    onIos();

    void expectCreated(_Harness h, {bool emailUnsent = false}) {
      expect(h.controller.guestMessageKey, isNull);
      if (emailUnsent) {
        expect(h.code, 'account_created_email_unavailable');
      } else {
        expect(h.controller.notice?.messageKey, 'guest.claimSuccess');
      }
    }

    void expectConverted(_Harness h) {
      expect(h.controller.profile?.isGuest, isFalse);
      expect(h.controller.profile?.canManageAccount, isTrue);
      expect(h.controller.mayNeedEmailVerification, isTrue);
      expect(h.store.credential, isNull);
      expect(h.store.autoResume, isFalse);
      expect(h.controller.token, _token);
    }

    test('is announced by a notice, not by a guest message', () async {
      final h = await _Harness.guest();
      expect(await h.claim(), isTrue);
      expectConverted(h);
      expectCreated(h);
      expect(h.offered, 1);
    });

    test('says when its confirmation e-mail was not sent', () async {
      final h = await _Harness.guest();
      h.server.emailSent = false;
      expect(await h.claim(), isTrue);
      expectConverted(h);
      expectCreated(h, emailUnsent: true);
    });

    for (final (name, failure) in <(String, Object)>[
      ('the network', networkDown),
      ('a 500', refusal(500, 'server_error')),
      ('a 503', refusal(503)),
      ('a 429', refusal(429, 'rate_limited')),
    ]) {
      test(
        'is never called a failure when only its profile is lost to $name',
        () async {
          final h = await _Harness.guest();
          h.server
            ..failureAfterClaim = failure
            ..emailSent = name != 'a 500';
          final unsent = !h.server.emailSent;
          expect(await h.claim(), isTrue);
          await pumpEventQueue();
          expect(h.offered, 1);
          expectCreated(h, emailUnsent: unsent);
          // The profile follows at the next return, without a second notice.
          h.controller.clearNotice();
          h.server.down.remove('me');
          await h.away();
          expectConverted(h);
          expect(h.controller.notice, isNull);
        },
      );
    }

    test(
      'is announced as soon as it is read, its own answer once lost',
      () async {
        final h = await _Harness.guest();
        h.server
          ..failureAfterClaim = networkDown
          ..loseClaimAnswer = true;
        expect(await h.claim(), isFalse);
        expect(h.offered, 0);
        expect(h.controller.guestMessageKey, 'guest.claimError');
        h.server.down.remove('me');
        await h.away();
        expectConverted(h);
        expectCreated(h);
      },
    );

    test('refused by an outage still says so while the subscription is read '
        'again', () async {
      final h = await _Harness.start(
        profile: guestProfile('guest-1', canUseVpn: true),
        subscription: activeSubscription,
      );
      h.server.down['claim'] = refusal(503);
      expect(await h.claim(), isFalse);
      expect(h.controller.guestMessageKey, 'guest.serviceUnavailable');
      await h.controller.billing.refreshSubscription();
      await pumpEventQueue();
      expect(h.controller.billing.subscription?.hasAccess, isTrue);
      expect(h.controller.guestMessageKey, 'guest.serviceUnavailable');
      h.controller.leaveGuestClaim();
      expect(h.controller.guestMessageKey, isNull);
    });

    test('blocks duplicate attempts while its profile is lost', () async {
      final h = await _Harness.guest();
      h.server.failureAfterClaim = networkDown;
      expect(await h.claim(), isTrue);
      await pumpEventQueue();
      expect(h.controller.awaitingClaimedProfile, isTrue);
      expect(await h.claim(), isFalse);
      expect(h.server.count('claim'), 1);
      expect(h.offered, 1);
      expectCreated(h);
    });

    test('keeps the guest when a paid web order awaits completion', () async {
      final h = await _Harness.guest();
      h.server.down['claim'] = refusal(409, 'guest_claim_pending');
      final before = h.controller.profile;
      final reads = h.server.count('me');
      expect(await h.claim(), isFalse);
      expect(h.offered, 0);
      expect(h.controller.profile, same(before));
      expect(h.controller.token, _token);
      expect(h.store.credential, oldCredential);
      expect(h.store.autoResume, isTrue);
      expect(h.server.count('me'), reads);
      expect(h.controller.guestMessageKey, 'guest.webClaimPending');
      expect(h.controller.canSubmitGuestClaim, isTrue);
      h.controller.leaveGuestClaim();
      expect(h.controller.guestMessageKey, isNull);
    });

    test('is not announced to the session that replaced it', () async {
      final h = await _Harness.guest();
      final gate = Completer<void>();
      h.server.meGate = gate;
      final claim = h.claim();
      await pumpEventQueue();
      final leaving = h.controller.signOut();
      gate.complete();
      expect(await claim, isFalse);
      await leaving;
      await pumpEventQueue();
      expect(h.controller.notice, isNull);
      expect(h.controller.isSignedIn, isFalse);
    });
  });

  group('an address still to be confirmed', () {
    onIos();

    for (final before in [true, false]) {
      test('confirmation preserves an unrelated rate limit '
          'when the resend failure arrives before=$before', () async {
        final h = await _Harness.start(profile: _registered(verified: false));
        h.server.down['resend'] = refusal(429, 'rate_limited');
        final gate = h.server.resendGate = Completer<void>();
        final pending = h.controller.resendVerification();
        await pumpEventQueue();
        expect(h.server.count('resend'), 1);
        if (before) {
          gate.complete();
          await pending;
          expect(h.code, 'rate_limited');
        }
        const other = AppNotice(
          titleKey: 'notice.api.title',
          messageKey: 'notice.retryAfter',
          arguments: {'code': 'rate_limited', 'seconds': 87},
        );
        h.controller.notice = other;
        h.server.sessions[_token] = _registered();
        await h.controller.refreshGuestAccount();
        if (!before) {
          gate.complete();
          await pending;
        }
        expect(h.controller.mayNeedEmailVerification, isFalse);
        expect(h.controller.notice, same(other));
        expect(h.controller.isResendingVerification, isFalse);
      });
    }

    test('confirmation retires a generic failure from the resend', () async {
      final h = await _Harness.start(profile: _registered(verified: false));
      h.server.down['resend'] = refusal(429, 'rate_limited');
      await h.controller.resendVerification();
      expect(h.code, 'rate_limited');
      h.server.sessions[_token] = _registered();
      await h.controller.refreshGuestAccount();
      expect(h.controller.notice, isNull);
    });

    test('the reminder goes once it is confirmed elsewhere, even with the '
        'VPN right', () async {
      final h = await _Harness.start(profile: _registered(verified: false));
      expect(h.controller.mayNeedEmailVerification, isTrue);
      await h.controller.resendVerification();
      expect(h.code, 'verification_email_sent');
      expect(h.server.resent, 1);
      h.server.sessions[_token] = _registered();
      await h.away();
      expect(h.controller.mayNeedEmailVerification, isFalse);
      expect(h.preferences.verification.last, isFalse);
      expect(h.controller.notice, isNull);
    });

    test(
      'a resend announces no e-mail once the address is confirmed',
      () async {
        final h = await _Harness.start(profile: _registered(verified: false));
        h.server.sessions[_token] = _registered();
        await h.controller.resendVerification();
        expect(h.server.count('resend'), 1);
        expect(h.server.resent, 0);
        expect(h.controller.notice, isNull);
        expect(h.controller.mayNeedEmailVerification, isFalse);
      },
    );

    test('unknown email status only confirms receipt', () async {
      final h = await _Harness.start(profile: _registered(verified: false));
      h.server.sessions[_token] = _registered(verified: null);
      await h.controller.resendVerification();
      expect(h.controller.notice?.messageKey, 'verification.requestReceived');
      h.server.sessions[_token] = _registered();
      await h.controller.refreshGuestAccount();
      expect(h.controller.notice, isNull);
    });

    test('a failed profile read confirms only the resend request', () async {
      final h = await _Harness.start(profile: _registered(verified: false));
      h.server.down['me'] = networkDown;
      await h.controller.resendVerification();
      expect(h.controller.notice?.messageKey, 'verification.requestReceived');
      expect(h.controller.mayNeedEmailVerification, isTrue);
    });

    for (final protocol in ['wireguard', 'openvpn']) {
      test('a $protocol connection confirms no address', () async {
        final h = _Harness(profile: _registered(verified: false));
        addTearDown(h.close);
        h.preferences.protocol = protocol;
        await h.controller.initialize();
        h.preferences.verification.clear();
        await h.controller.connect();
        await pumpEventQueue();
        expect(h.controller.isConnected, isTrue);
        expect(h.controller.mayNeedEmailVerification, isTrue);
        expect(h.preferences.verification, isNot(contains(false)));
      });
    }

    test(
      'it is asked before any subscription, unless this account may buy',
      () async {
        final h = _Harness(
          profile: _registered(verified: false, canUseVpn: false),
        );
        addTearDown(h.close);
        h.server.purchaseAllowed = false;
        await h.controller.initialize();
        await pumpEventQueue();
        await h.controller.connect();
        expect(h.code, 'email_verification_required');
        // Confirmed elsewhere: the return withdraws the request.
        h.server
          ..purchaseAllowed = true
          ..sessions[_token] = _registered(canUseVpn: false);
        await h.away();
        expect(h.controller.notice, isNull);
        await h.controller.connect();
        expect(h.controller.notice?.messageKey, 'guest.premiumRequired');

        // A former guest may buy before confirming.
        final former = await _Harness.start(
          profile: _registered(verified: false, canUseVpn: false),
        );
        expect(former.controller.billing.purchaseAllowed, isTrue);
        await former.controller.connect();
        expect(former.controller.notice?.messageKey, 'guest.premiumRequired');
      },
    );
  });

  group('on screen, an account created by a guest', () {
    testWidgets('only a completed web payment offers help on the claim page', (
      tester,
    ) async {
      usePhone(tester, phoneSe);
      final h = await _live(tester, _Harness.guest);
      h.server.down['claim'] = refusal(409, 'guest_claim_pending');
      await tester.pumpWidget(
        interfaceApp(h.controller, home: () => const Scaffold()),
      );
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      unawaited(
        navigator.push<void>(
          MaterialPageRoute<void>(
            builder: (_) => GuestClaimPage(controller: h.controller),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final email = find.byKey(const ValueKey('guest-claim-email'));
      final password = find.byKey(const ValueKey('guest-claim-password'));
      await tester.enterText(email, _email);
      await tester.enterText(password, _password);
      final submit = find.byKey(const ValueKey('guest-claim-submit'));
      await tester.ensureVisible(submit);
      await tester.pumpAndSettle();
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(h.server.count('claim'), 1);
      final paid = find.text(french.notice_api_message('guest_claim_pending'));
      final help = find.byKey(const ValueKey('guest-claim-contact-support'));
      expect(paid.hitTestable(), findsOneWidget);
      expect(help.hitTestable(), findsOneWidget);
      expect(tester.widget<TextFormField>(email).controller!.text, _email);
      expect(h.controller.profile?.isGuest, isTrue);
      h.server.down['claim'] = refusal(409, 'guest_checkout_pending');
      await tester.enterText(email, 'pending@example.test');
      await tester.ensureVisible(submit);
      await tester.pumpAndSettle();
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(h.server.count('claim'), 2);
      expect(h.controller.guestMessageKey, 'guest.webCheckoutPending');
      final inProgress = french.notice_api_message('guest_checkout_pending');
      expect(find.text(inProgress).hitTestable(), findsOneWidget);
      expect(paid, findsNothing);
      expect(help, findsNothing);
      expect(h.controller.token, _token);
      expect(h.store.credential, oldCredential);
      expect(h.controller.canSubmitGuestClaim, isTrue);
      await navigator.maybePop();
      await tester.pumpAndSettle();
      expect(h.controller.guestMessageKey, isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    }, variant: iosOnly);

    testWidgets('retries the profile without another account creation', (
      tester,
    ) async {
      usePhone(tester, phone15);
      final h = _Harness(profile: guestProfile('guest-1', canUseVpn: true));
      addTearDown(h.close);
      unawaited(h.controller.initialize());
      await tester.pump(const Duration(seconds: 1));
      expect(h.controller.isInitializing, isFalse);
      h.server.failureAfterClaim = networkDown;
      final accepted = h.claim();
      // Let the automatic profile retry finish before tapping the manual one.
      await tester.pump(const Duration(seconds: 1));
      expect(await accepted, isTrue);
      await tester.pumpWidget(
        interfaceApp(
          h.controller,
          home: () => Scaffold(body: AccountPage(controller: h.controller)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('guest-create-account')), findsNothing);
      expect(
        find.byKey(const ValueKey('guest-existing-subscriber-sign-in')),
        findsNothing,
      );
      expect(find.text(french.guest_claimSuccess), findsOneWidget);
      h.controller.clearNotice();
      await tester.pumpAndSettle();
      expect(find.text(french.guest_claimSuccess), findsOneWidget);
      final refresh = find.byKey(const ValueKey('guest-claim-refresh-profile'));
      await tester.ensureVisible(refresh);
      await tester.pumpAndSettle();
      await tester.tap(refresh);
      await tester.pumpAndSettle();
      expect(find.text(french.guest_serviceUnavailable), findsOneWidget);
      h.server.down.remove('me');
      await tester.tap(refresh);
      await tester.pumpAndSettle();
      expect(refresh, findsNothing);
      expect(find.text(_email), findsOneWidget);
      expect(h.controller.awaitingClaimedProfile, isFalse);
      expect(h.server.count('claim'), 1);
      expect(h.offered, 1);
      await tester.pumpWidget(const SizedBox.shrink());
    }, variant: iosOnly);

    testWidgets('leaves its refusal on its own page', (tester) async {
      usePhone(tester, phone15);
      final h = await _live(tester, _Harness.guest);
      h.server
        ..down['claim'] = refusal(409, 'email_exists')
        ..subscription = noSubscription
        ..sessions[_token] = guestProfile('guest-1');
      await tester.pumpWidget(
        interfaceApp(h.controller, home: () => const Scaffold()),
      );
      NavigatorState navigator() => tester.state(find.byType(Navigator).first);
      Future<void> open(Widget page) async {
        unawaited(
          navigator().push<void>(MaterialPageRoute<void>(builder: (_) => page)),
        );
        // Not until it settles: the offers may still be loading.
        await tester.pump();
        await tester.pump(const Duration(seconds: 1));
      }

      Future<void> back() async {
        expect(await navigator().maybePop(), isTrue);
        await tester.pumpAndSettle();
      }

      final refused = find.textContaining('Cette adresse est déjà utilisée');
      await open(GuestClaimPage(controller: h.controller));
      expect(await h.claim(), isFalse);
      await tester.pumpAndSettle();
      expect(refused, findsOneWidget);
      await back();
      expect(h.controller.guestMessageKey, isNull);
      await open(GuestClaimPage(controller: h.controller));
      expect(find.byType(GuestClaimPage), findsOneWidget);
      expect(refused, findsNothing);
      await back();
      await open(SubscriptionPaywallPage(controller: h.controller));
      expect(find.byType(SubscriptionPaywallPage), findsOneWidget);
      expect(refused, findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    }, variant: iosOnly);

    testWidgets('is announced in the tone of a confirmation', (tester) async {
      usePhone(tester, phone15);
      final h = _Harness();
      addTearDown(h.close);
      Future<Color?> tone(String titleKey, String messageKey) async {
        final notice = AppNotice(titleKey: titleKey, messageKey: messageKey);
        await tester.pumpWidget(
          interfaceApp(
            h.controller,
            home: () => Scaffold(
              body: NoticeCard(notice: notice, onDismiss: () {}),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final title = find.descendant(
          of: find.byType(NoticeCard),
          matching: find.byType(Text),
        );
        return tester.widget<Text>(title.first).style?.color;
      }

      final created = await tone('settings.account', 'guest.claimSuccess');
      expect(find.text(french.guest_claimSuccess), findsOneWidget);
      expect(
        created,
        await tone('settings.account', 'account.deletionAccepted'),
      );
      expect(
        created,
        isNot(await tone('billing.title', 'guest.serviceUnavailable')),
      );
    }, variant: iosOnly);
  });

  group('on screen, an address still to be confirmed', () {
    testWidgets('a slow read never announces an unconfirmed resend', (
      tester,
    ) async {
      final h = await _live(
        tester,
        () => _Harness.start(profile: _registered(verified: false)),
      );
      h.server.sessions[_token] = _registered();
      final hold = h.server.meGate = Completer<void>();
      final request = h.controller.resendVerification();
      await tester.pump();
      expect(h.controller.isResendingVerification, isTrue);
      await tester.pump(const Duration(seconds: 6));
      await request;
      expect(h.controller.isResendingVerification, isFalse);
      expect(h.server.resent, 0);
      expect(h.controller.notice?.messageKey, 'verification.requestReceived');
      hold.complete();
      await tester.pump();
      expect(h.controller.notice, isNull);
      expect(h.controller.mayNeedEmailVerification, isFalse);
    }, variant: iosOnly);

    testWidgets('resend is disabled until success or failure', (tester) async {
      usePhone(tester, phone15);
      final h = await _live(
        tester,
        () => _Harness.start(profile: _registered(verified: false)),
      );
      await h.showHome(tester);
      final resend = find.widgetWithText(
        TextButton,
        french.verification_resend,
      );
      for (final refused in [true, false]) {
        final gate = h.server.resendGate = Completer<void>();
        if (refused) {
          h.server.down['resend'] = refusal(429, 'rate_limited');
        } else {
          h.server.down.remove('resend');
        }
        await scrollToSee(tester, resend);
        expect(tester.widget<TextButton>(resend).enabled, isTrue);
        await tester.tap(resend);
        await tester.pumpAndSettle();
        expect(tester.widget<TextButton>(resend).enabled, isFalse);
        expect(h.controller.isResendingVerification, isTrue);
        gate.complete();
        await tester.pumpAndSettle();
        // The result above the reminder can scroll it out of the lazy list.
        await scrollToSee(tester, resend);
        expect(tester.widget<TextButton>(resend).enabled, isTrue);
        expect(h.controller.isResendingVerification, isFalse);
        expect(h.code, refused ? 'rate_limited' : 'verification_email_sent');
      }
      expect(h.server.count('resend'), 2);
      await tester.pumpWidget(const SizedBox.shrink());
    }, variant: iosOnly);

    testWidgets('the refused connection offers to send the e-mail again', (
      tester,
    ) async {
      usePhone(tester, phoneSe);
      final h = await _live(tester, () async {
        final h = _Harness(
          profile: _registered(verified: false, canUseVpn: false),
        );
        h.server.purchaseAllowed = false;
        await h.controller.initialize();
        await pumpEventQueue();
        return h;
      });
      addTearDown(h.close);
      await h.showHome(tester);
      final connect = find.widgetWithText(
        FilledButton,
        french.connection_connect,
      );
      await scrollToSee(tester, connect);
      await tester.tap(connect);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('connection-error-subscribe')),
        findsNothing,
      );
      final resend = find.byKey(
        const ValueKey('connection-error-resend-verification'),
      );
      await scrollToSee(tester, resend);
      await tester.tap(resend);
      await tester.pumpAndSettle();
      expect(h.server.resent, 1);
      expect(h.code, 'verification_email_sent');
      expect(resend, findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    }, variant: iosOnly);
  });

  group('a subscription that ended while the app stayed open', () {
    onIos();

    BillingSubscription paid(String provider, {bool ended = false}) =>
        BillingSubscription(
          status: ended ? 'expired' : 'active',
          hasAccess: !ended,
          provider: provider,
          expiresAt: DateTime.utc(ended ? 2026 : 2099),
        );

    void end(_Harness h, String provider) {
      h.server
        ..subscription = paid(provider, ended: true)
        ..sessions[_token] = _registered(canUseVpn: false)
        ..down['register'] = refusal(403, 'subscription_required');
    }

    for (final provider in ['sumup', 'app_store']) {
      test(
        'is known at the return, wherever it was bought ($provider)',
        () async {
          final h = await _Harness.start(
            profile: _registered(),
            subscription: paid(provider),
          );
          expect(h.controller.billing.subscription?.hasAccess, isTrue);
          end(h, provider);
          await h.away();
          expect(h.controller.profile?.canUseVpn, isFalse);
          await h.controller.connect();
          expect(h.controller.notice?.messageKey, 'guest.premiumRequired');
          expect(h.server.count('register'), 0);
        },
      );
    }

    test(
      'a right kept without a subscription is read once, not in a loop',
      () async {
        final h = await _Harness.start(
          profile: _registered(),
          subscription: paid('sumup'),
        );
        h.server.subscription = paid('sumup', ended: true);
        final before = h.server.count('me');
        await h.away();
        await h.away();
        expect(h.controller.profile?.canUseVpn, isTrue);
        expect(h.server.count('me') - before, 1);
      },
    );

    test('a connection the server refuses for it shows the offer, not an '
        'outage', () async {
      final h = await _Harness.start(
        profile: _registered(),
        subscription: paid('sumup'),
      );
      end(h, 'sumup');
      await h.controller.connect();
      expect(h.server.count('register'), 1);
      expect(h.controller.notice?.titleKey, 'billing.title');
      expect(h.controller.notice?.messageKey, 'guest.premiumRequired');
      await pumpEventQueue();
      expect(h.controller.profile?.canUseVpn, isFalse);
      expect(h.controller.notice?.messageKey, 'guest.premiumRequired');
      // The next tap asks the server nothing.
      await h.controller.connect();
      expect(h.server.count('register'), 1);
    });

    test('a refusal the profile contradicts leaves nothing behind', () async {
      final h = await _Harness.start(
        profile: _registered(),
        subscription: paid('sumup'),
      );
      h.server.down['register'] = refusal(403, 'subscription_required');
      await h.controller.connect();
      await pumpEventQueue();
      expect(h.controller.profile?.canUseVpn, isTrue);
      expect(h.controller.notice, isNull);
    });

    test('a refused preparation reads the profile once, silently', () async {
      final h = _Harness(profile: _registered(), tunnel: _PreparingTunnel());
      addTearDown(h.close);
      h.server
        ..subscription = paid('sumup')
        ..down['register'] = refusal(403, 'subscription_required');
      await h.controller.initialize();
      await pumpEventQueue(times: 60);
      // The profile still says yes: neither is asked again at once.
      expect(h.server.count('register'), 1);
      expect(h.server.count('me'), 2);
      expect(h.controller.notice, isNull);

      final ended = _Harness(
        profile: _registered(),
        tunnel: _PreparingTunnel(),
      );
      addTearDown(ended.close);
      ended.server
        ..subscription = paid('sumup')
        ..down['register'] = refusal(403, 'subscription_required')
        ..onRegister = () =>
            ended.server.sessions[_token] = _registered(canUseVpn: false);
      await ended.controller.initialize();
      await pumpEventQueue(times: 60);
      expect(ended.controller.profile?.canUseVpn, isFalse);
      expect(ended.controller.notice, isNull);
    });
  });
}

extension on _Harness {
  Future<void> showHome(WidgetTester tester) async {
    await tester.pumpWidget(
      interfaceApp(controller, home: () => HomeShell(controller: controller)),
    );
    await tester.pumpAndSettle();
  }
}
