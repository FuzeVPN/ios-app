part of '../app_controller_test.dart';

class _GoogleResumeWrites extends _GoogleRenewalSessionStore {
  final disabled = Completer<void>();
  final release = Completer<void>();
  final restoring = Completer<void>();
  final restored = Completer<void>();
  final writes = <bool>[];
  bool holdRestore = false;

  @override
  Future<void> writeGuestAutoResume(bool enabled) async {
    writes.add(enabled);
    if (!enabled && !disabled.isCompleted) {
      disabled.complete();
      await release.future;
    } else if (enabled && holdRestore) {
      restoring.complete();
      await restored.future;
    }
    await super.writeGuestAutoResume(enabled);
  }
}

void googleClaimRaceTests() {
  const guest = 'guest-google-user';
  const access = 'guest-google-token';
  UserProfile personal({
    bool verified = false,
    bool entitled = true,
    String email = 'account@example.test',
  }) => UserProfile(
    userId: guest,
    email: email,
    emailVerified: verified,
    authMethods: const ['google'],
    hasPassword: false,
    hasSessionCapabilities: true,
    canUseVpn: entitled,
  );
  Future<void> submit(GoogleAuthController auth) => auth.completeProfile(
    countryCode: 'BE',
    termsAccepted: true,
    privacyAccepted: true,
  );

  group('Google claim reconciliation', () {
    setUp(() {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
    });

    for (final mode in [
      'reopen',
      'disabled',
      'logout',
      'logout during repair',
    ]) {
      test('guest after cancelled switch and $mode', () async {
        final store = _GoogleResumeWrites();
        final h = await _googleHarness(sessionStore: store);
        addTearDown(h.close);
        store.autoResume = mode != 'disabled';
        store.holdRestore = mode == 'logout during repair';
        h.api.profilesByToken['other'] = _googleRegisteredProfile('other-id');
        h.api.verification = GoogleAuthenticatedResult(
          session: _session('other'),
        );
        final auth = h.controller.googleAuth;
        final login = auth.begin(GoogleAuthPurpose.authenticate);
        await store.disabled.future.timeout(const Duration(seconds: 2));
        final back = auth.cancel();
        Future<void>? logout;
        if (mode == 'logout') logout = h.controller.signOut();
        store.release.complete();
        if (store.holdRestore) {
          await store.restoring.future.timeout(const Duration(seconds: 2));
          logout = h.controller.signOut();
          store.restored.complete();
        }
        await login;
        expect(await back, isTrue);
        await logout;
        expect(store.autoResume, mode == 'reopen');
        if (mode == 'disabled' || mode == 'logout') {
          expect(store.writes, [false]);
        }
        h.controller.dispose();
        h.controller = h.newController();
        await h.controller.initialize();
        expect(h.controller.token, logout == null ? access : isNull);
        expect(store.autoResume, mode == 'reopen');
        expect(h.api.cancelCalls, 1);
      });
    }

    for (final delivery in ['unknown', 'retry profile', 'back']) {
      test('verification delivery and resend after $delivery', () async {
        final h = await _googleHarness();
        addTearDown(h.close);
        final auth = h.controller.googleAuth;
        await auth.begin(GoogleAuthPurpose.claim);
        final response = Completer<GoogleGuestClaimResult>();
        final started = Completer<void>();
        h.api.claimAction = () {
          started.complete();
          return response.future;
        };
        final claim = submit(auth);
        await started.future;
        final back = delivery == 'back' ? auth.cancel() : null;
        h.api.profilesByToken[access] = personal();
        if (delivery == 'retry profile') {
          h.api.meAction = (_) async => throw const ApiNetworkException();
        }
        response.complete(
          GoogleGuestClaimResult(
            userId: guest,
            emailVerified: false,
            verificationEmailSent: delivery == 'unknown' ? null : false,
          ),
        );
        await claim;
        if (back != null) expect(await back, isTrue);
        if (delivery == 'retry profile') {
          expect(auth.state.step, GoogleAuthStep.uncertain);
          h.api.meAction = null;
          await auth.resume();
        }
        expect(auth.state.step, GoogleAuthStep.authenticated);
        if (delivery == 'unknown') {
          expect(h.controller.notice?.messageKey, 'guest.claimSuccess');
        } else {
          expect(
            h.controller.notice?.arguments['code'],
            'account_created_email_unavailable',
          );
        }
        expect(h.controller.mayNeedEmailVerification, isTrue);
        var sends = 0;
        h.api.hooks['resendVerification'] = () async {
          sends++;
        };
        await h.controller.resendVerification();
        expect(sends, 1);
        expect(h.api.claimCalls, 1);
        expect(
          h.controller.notice?.arguments['code'],
          'verification_email_sent',
        );
        expect(h.store.guestClearCalls, 1);
        expect(h.controller.token, access);
        expect(h.controller.isConnected, isTrue);
      });
    }

    for (final sameAddress in [true, false]) {
      test(
        'earlier confirmation keeps newer rights, same email=$sameAddress',
        () async {
          final h = await _googleHarness();
          addTearDown(h.close);
          final auth = h.controller.googleAuth;
          await auth.begin(GoogleAuthPurpose.claim);
          final reading = Completer<void>();
          final earlier = Completer<UserProfile>();
          h.api.meAction = (_) async {
            if (reading.isCompleted) {
              return personal(
                entitled: false,
                email: sameAddress
                    ? 'Account@example.test'
                    : 'new@example.test',
              );
            }
            reading.complete();
            return earlier.future;
          };
          final claim = submit(auth);
          await reading.future.timeout(const Duration(seconds: 2));
          expect(await h.controller.refreshGuestAccount(), isTrue);
          earlier.complete(personal(verified: true));
          await claim;
          expect(auth.state.step, GoogleAuthStep.authenticated);
          expect(h.controller.profile?.canUseVpn, isFalse);
          expect(h.controller.profile?.hasVerifiedEmail, sameAddress);
          expect(h.controller.mayNeedEmailVerification, !sameAddress);
          expect(h.store.guestClearCalls, 1);
        },
      );
    }
  });
}
