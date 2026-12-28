part of '../app_controller_test.dart';

class _Audit10GoogleApi extends _GoogleControllerApi
    implements GuestApiRepository {
  int renewals = 0;
  @override
  Future<GuestSessionResult> createGuestSession({
    required String guestCredential,
    bool termsAccepted = false,
    bool privacyAccepted = false,
  }) async {
    renewals++;
    profilesByToken['renewed-google-fixture'] =
        profilesByToken['guest-google-token']!;
    return GuestSessionResult(
      session: _session('renewed-google-fixture'),
      userId: 'guest-google-user',
    );
  }

  @override
  Future<GuestRestoreResult> restoreGuestSession({
    required String purchaseToken,
    required String guestCredential,
  }) => throw UnimplementedError();
  @override
  Future<GuestClaimResult> claimGuestAccount({
    required String token,
    required String email,
    required String password,
  }) => throw UnimplementedError();
}

class _Audit10GoogleBarrier extends _GoogleRenewalSessionStore
    implements GuestSessionRenewalStore {
  @override
  Future<void> replaceGuestSession(
    AuthSession session, {
    required String userId,
  }) async {
    storedSession = session;
  }

  final changing = Completer<void>();
  final changed = Completer<void>();
  @override
  Future<void> writeGuestAutoResume(bool enabled) async {
    if (!enabled && !changing.isCompleted) {
      changing.complete();
      await changed.future;
    }
    await super.writeGuestAutoResume(enabled);
  }
}

void audit10Google() {
  const guest = 'guest-google-user';
  const userToken = 'guest-google-token';
  UserProfile personal(bool verified) => UserProfile(
    userId: guest,
    email: 'account@example.test',
    emailVerified: verified,
    authMethods: const ['google'],
    hasPassword: false,
    hasSessionCapabilities: true,
  );
  Future<void> claim(GoogleAuthController auth) => auth.completeProfile(
    countryCode: 'FR',
    termsAccepted: true,
    privacyAccepted: true,
  );

  for (final (sent, verified) in [
    (true, false),
    (false, true),
    (false, false),
  ]) {
    test(
      'audit10 google claim delivery sent=$sent verified=$verified',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        final h = await _googleHarness(nativeLogout: true);
        addTearDown(h.close);
        final auth = h.controller.googleAuth;
        await auth.begin(GoogleAuthPurpose.claim);
        h.api.claimAction = () async {
          h.api.profilesByToken[userToken] = personal(verified);
          return GoogleGuestClaimResult(
            userId: guest,
            emailVerified: false,
            verificationEmailSent: sent,
          );
        };
        await claim(auth);
        expect(auth.state.step, GoogleAuthStep.authenticated);
        expect(h.controller.mayNeedEmailVerification, !verified);
        expect(h.store.autoResume, isFalse);
        expect(h.controller.isConnected, isTrue);
        final notice = h.controller.notice!;
        expect(
          notice.arguments['code'] == 'account_created_email_unavailable',
          !sent && !verified,
        );
      },
    );
  }

  for (final overlap in [false, true]) {
    test('audit10 google claim obsolete profile overlap=$overlap', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final h = await _googleHarness(nativeLogout: true);
      addTearDown(h.close);
      final auth = h.controller.googleAuth;
      await auth.begin(GoogleAuthPurpose.claim);
      final read = Completer<void>();
      final unblock = Completer<void>();
      h.api.claimAction = () async {
        h.api.profilesByToken[userToken] = personal(false);
        return const GoogleGuestClaimResult(
          userId: guest,
          emailVerified: false,
          verificationEmailSent: true,
        );
      };
      h.api.meAction = (token) async {
        final next = h.api.profilesByToken[token]!;
        if (!read.isCompleted) {
          read.complete();
          await unblock.future;
        }
        return next;
      };
      final action = claim(auth);
      await read.future.timeout(const Duration(seconds: 2));
      if (!overlap) {
        unblock.complete();
        await action;
      }
      h.api.profilesByToken[userToken] = personal(true);
      expect(await h.controller.refreshGuestAccount(), isTrue);
      expect(h.controller.profile?.emailVerified, isTrue);
      expect(h.controller.mayNeedEmailVerification, isFalse);
      if (overlap) {
        unblock.complete();
        await action;
      }
      await pumpEventQueue();
      expect(auth.state.step, GoogleAuthStep.authenticated);
      expect(h.store.guestClearCalls, 1);
      expect(h.controller.token, userToken);
      expect(
        (
          h.controller.profile?.emailVerified,
          h.controller.mayNeedEmailVerification,
        ),
        (true, false),
      );
    });
  }

  for (final duringWrite in [false, true]) {
    test(
      'audit10 google cancel switch during auto-resume write=$duringWrite',
      () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        final h = await _googleHarness();
        h.controller.dispose();
        var clock = DateTime.utc(2090);
        final api = _Audit10GoogleApi()
          ..profilesByToken[userToken] = h.api.profilesByToken[userToken]!
          ..deviceListResult = _devices('guest-google-device');
        final store = _Audit10GoogleBarrier()
          ..storedSession = AuthSession(
            accessToken: userToken,
            expiresAt: clock.add(const Duration(hours: 1)),
            serverClock: () => clock,
          )
          ..deviceIds[guest] = 'guest-google-device'
          ..tunnel = h.tunnel;
        h.controller = VpnAppController(
          api: api,
          sessionStore: store,
          preferences: _FakePreferences(),
          tunnel: h.tunnel,
          googleGateway: h.gateway,
          googlePendingStore: h.gateway,
        );
        addTearDown(h.close);
        await h.controller.initialize();
        expect(store.autoResume, isTrue);
        final auth = h.controller.googleAuth;
        final reading = Completer<void>();
        final read = Completer<void>();
        api.verification = GoogleAuthenticatedResult(
          session: _session('candidate-google-token'),
        );
        api.meAction = (token) async {
          if (token == 'candidate-google-token') {
            reading.complete();
            await read.future;
            return _googleRegisteredProfile('candidate-google-user');
          }
          return api.profilesByToken[token]!;
        };
        final login = auth.begin(GoogleAuthPurpose.authenticate);
        await reading.future.timeout(const Duration(seconds: 2));
        if (duringWrite) {
          read.complete();
          await store.changing.future.timeout(const Duration(seconds: 2));
        }
        final back = auth.cancel();
        if (!duringWrite) read.complete();
        store.changed.complete();
        expect(await back, isTrue);
        await login;
        expect(auth.hasPendingIntent, isFalse);
        expect(h.controller.token, userToken);
        expect(h.controller.isConnected, isTrue);
        expect(store.logouts, isEmpty);
        expect(store.clearSessionCalls, 0);
        expect(store.credential, isNotNull);
        final kept = store.autoResume;
        h.controller.onAppPaused();
        clock = clock.add(const Duration(hours: 1));
        await h.controller.onAppResumed();
        await pumpEventQueue();
        expect(
          (kept, api.renewals, h.controller.token == 'renewed-google-fixture'),
          (true, 1, true),
        );
      },
    );
  }
}
