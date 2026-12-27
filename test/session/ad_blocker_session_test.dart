// The account's ad blocker against the session rules: a guest token renewal
// is not a failure, a save whose answer is lost shows what the server holds,
// a missing route hides the choice and a return to the screen reads it again.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/api_exception.dart';
import 'package:fuzevpn_ios/core/dns_filter.dart';
import 'package:fuzevpn_ios/core/models.dart';
import 'package:fuzevpn_ios/core/repositories.dart';

import '../support/http_transport_doubles.dart' show DelayedHttpOpening;
import 'support/session_harness.dart';

const _idle = VpnRuntimeState(phase: VpnRuntimePhase.idle);
const _lost = ApiNetworkException();

Future<SessionHarness> _signedInGuest() async {
  final h = SessionHarness.guest(session('guest-token'), tunnel: _idle);
  h.store.deviceIds['guest-a'] = 'device-a';
  await h.controller.initialize();
  expect(h.controller.isSignedIn, isTrue, reason: observe(h));
  return h;
}

Future<SessionHarness> _signedInAccount() async {
  final h = SessionHarness();
  h.store.activeUser = 'registered-b';
  h.store.accountSessions['registered-b'] = session('token-b');
  h.store.deviceIds['registered-b'] = 'device-a';
  h.tunnel.state = _idle;
  await h.controller.initialize();
  expect(h.controller.isSignedIn, isTrue, reason: observe(h));
  return h;
}

List<String> _requests(SessionHarness h) =>
    h.api.dnsFilterCalls.map(((String, String) call) => call.$1).toList();

/// Another account request, refused with the first guest token: it renews.
Future<DeviceList> _refusingGuestToken(String token) async {
  if (token == 'guest-token') throw unauthorized;
  return const DeviceList(limit: 2, devices: <VpnDevice>[registeredDevice]);
}

void main() {
  for (final leave in [false, true]) {
    test('DNS filter opening across sign out = $leave', () async {
      final h = await _signedInAccount();
      addTearDown(h.close);
      await h.controller.loadAdBlocker();
      final client = DelayedHttpOpening();
      h.api.onUpdateDnsFilter = (token, enabled) => client.sendWith(
        (api) => api.updateDnsFilter(token: token, adBlocking: enabled),
      );
      final change = h.controller.setAdBlocking(true);
      await client.opening.future.timeout(const Duration(seconds: 3));
      if (leave) await h.controller.signOut();
      expect(h.controller.isSignedIn, !leave);
      expect(client.bytes, 0);
      client.opened.complete();
      await change;
      expect(client.requestsClosed, leave ? 0 : 1);
      expect(client.aborts, leave ? 1 : 0);
      expect(client.bytes, leave ? isZero : greaterThan(0));
    });
  }

  group('a guest token renewal', () {
    test('renews a refused read and reads with the new token', () async {
      final h = await _signedInGuest();
      addTearDown(h.close);
      h.api.onDnsFilter = (String token) async {
        if (token == 'guest-token') throw unauthorized;
        return const DnsFilterSettings(adBlocking: true, available: true);
      };
      await h.controller.loadAdBlocker();
      await pumpEventQueue();
      expect(h.api.dnsFilterCalls, <(String, String)>[
        ('GET', 'guest-token'),
        ('GET', 'token-a1'),
      ], reason: observe(h));
      expect(h.controller.token, 'token-a1');
      expect(h.controller.adBlocking, isTrue);
      expect(h.controller.adBlockerLoadFailed, isFalse);
      expect(h.controller.adBlockerBusy, isFalse);
      expect(h.controller.notice, isNull);
      expect(h.store.clears, isEmpty);
    });

    test('renews a refused save and saves once more', () async {
      final h = await _signedInGuest();
      addTearDown(h.close);
      await h.controller.loadAdBlocker();
      h.api.onUpdateDnsFilter = (String token, bool adBlocking) async {
        if (token == 'guest-token') throw unauthorized;
        return h.api.dnsFilterSettings = DnsFilterSettings(
          adBlocking: adBlocking,
          available: true,
        );
      };
      await h.controller.setAdBlocking(true);
      await pumpEventQueue();
      expect(h.api.dnsFilterCalls, <(String, String)>[
        ('GET', 'guest-token'),
        ('PUT true', 'guest-token'),
        ('PUT true', 'token-a1'),
      ], reason: observe(h));
      expect(h.controller.adBlocking, isTrue);
      expect(h.controller.adBlockerSaveFailed, isFalse);
      expect(h.store.clears, isEmpty);
    });

    test(
      'renewed by another request, a late refusal reads once more',
      () async {
        final h = await _signedInGuest();
        addTearDown(h.close);
        final refused = Completer<void>();
        h.api
          ..onDnsFilter = ((String token) async {
            if (token == 'guest-token') {
              await refused.future;
              throw unauthorized;
            }
            return const DnsFilterSettings(adBlocking: true, available: true);
          })
          ..onDevices = _refusingGuestToken;
        final Future<void> load = h.controller.loadAdBlocker();
        await pumpEventQueue();
        await h.controller.refreshDevices();
        expect(h.controller.token, 'token-a1', reason: observe(h));
        refused.complete();
        await load;
        expect(h.api.createdCredentials, <String>[guestCredential]);
        expect(h.api.dnsFilterCalls, <(String, String)>[
          ('GET', 'guest-token'),
          ('GET', 'token-a1'),
        ], reason: observe(h));
        expect(h.controller.adBlocking, isTrue);
        expect(h.controller.adBlockerLoadFailed, isFalse);
        expect(h.controller.adBlockerBusy, isFalse);
        expect(h.store.clears, isEmpty);
      },
    );

    test('refused while another request\'s renewal stores its token, reads '
        'with the new token once it is adopted', () async {
      final h = await _signedInGuest();
      addTearDown(h.close);
      final refused = Completer<void>();
      final stored = Completer<void>();
      h.api
        ..onDnsFilter = ((String token) async {
          if (token == 'guest-token') {
            await refused.future;
            throw unauthorized;
          }
          return const DnsFilterSettings(adBlocking: true, available: true);
        })
        ..onDevices = _refusingGuestToken;
      h.store.onReplace = () => stored.future;
      final Future<void> load = h.controller.loadAdBlocker();
      await pumpEventQueue();
      final Future<void> devices = h.controller.refreshDevices();
      await pumpEventQueue();
      // The old operation is retired; the new token is not adopted yet.
      expect(h.store.replacements, <String>['token-a1'], reason: observe(h));
      expect(h.controller.token, 'guest-token');
      refused.complete();
      await pumpEventQueue();
      expect(h.api.dnsFilterCalls, <(String, String)>[
        ('GET', 'guest-token'),
      ], reason: observe(h));
      stored.complete();
      await devices;
      await load;
      expect(h.controller.token, 'token-a1');
      expect(h.api.createdCredentials, <String>[guestCredential]);
      expect(h.api.dnsFilterCalls, <(String, String)>[
        ('GET', 'guest-token'),
        ('GET', 'token-a1'),
      ], reason: observe(h));
      expect(h.controller.adBlocking, isTrue);
      expect(h.controller.adBlockerLoadFailed, isFalse);
      expect(h.controller.notice, isNull);
      expect(h.store.clears, isEmpty);
    });

    test(
      'renewed by another request, a save answered meanwhile holds',
      () async {
        final h = await _signedInGuest();
        addTearDown(h.close);
        await h.controller.loadAdBlocker();
        final answered = Completer<void>();
        h.api
          ..onUpdateDnsFilter = ((String _, bool adBlocking) async {
            await answered.future;
            return h.api.dnsFilterSettings = DnsFilterSettings(
              adBlocking: adBlocking,
              available: true,
            );
          })
          ..onDevices = _refusingGuestToken;
        final Future<void> save = h.controller.setAdBlocking(true);
        await pumpEventQueue();
        await h.controller.refreshDevices();
        expect(h.controller.token, 'token-a1', reason: observe(h));
        answered.complete();
        await save;
        expect(h.api.dnsFilterCalls, <(String, String)>[
          ('GET', 'guest-token'),
          ('PUT true', 'guest-token'),
        ], reason: observe(h));
        expect(h.controller.adBlocking, isTrue);
        expect(h.controller.adBlockerSaveFailed, isFalse);
        expect(h.controller.adBlockerBusy, isFalse);
      },
    );

    test('refused again fails once, without another renewal', () async {
      final h = await _signedInGuest();
      addTearDown(h.close);
      h.api.onDnsFilter = (String _) async => throw unauthorized;
      await h.controller.loadAdBlocker();
      await pumpEventQueue();
      expect(h.api.createdCredentials, <String>[guestCredential]);
      expect(h.api.dnsFilterCalls, <(String, String)>[
        ('GET', 'guest-token'),
        ('GET', 'token-a1'),
      ], reason: observe(h));
      expect(h.controller.adBlockerLoadFailed, isTrue);
      expect(h.controller.adBlockerBusy, isFalse);
      expect(h.controller.isSignedIn, isTrue);
      expect(h.store.clears, isEmpty);
    });
  });

  group('a save whose answer is lost', () {
    test('shows the new choice when the server applied it', () async {
      final h = await _signedInAccount();
      addTearDown(h.close);
      await h.controller.loadAdBlocker();
      h.api.onUpdateDnsFilter = (String _, bool adBlocking) async {
        h.api.dnsFilterSettings = DnsFilterSettings(
          adBlocking: adBlocking,
          available: true,
        );
        throw _lost;
      };
      await h.controller.setAdBlocking(true);
      expect(_requests(h), <String>['GET', 'PUT true', 'GET']);
      expect(h.controller.adBlocking, isTrue);
      expect(h.controller.adBlockerSaveFailed, isFalse);
      expect(h.controller.adBlockerLoadFailed, isFalse);
      expect(h.controller.adBlockerBusy, isFalse);
    });

    test('puts back and says so when the server kept the choice', () async {
      final h = await _signedInAccount();
      addTearDown(h.close);
      await h.controller.loadAdBlocker();
      h.api.onUpdateDnsFilter = (String _, bool _) async => throw _lost;
      await h.controller.setAdBlocking(true);
      expect(_requests(h), <String>['GET', 'PUT true', 'GET']);
      expect(h.controller.adBlocking, isFalse);
      expect(h.controller.adBlockerSaveFailed, isTrue);
    });

    test('shows no choice while the server value cannot be read', () async {
      final h = await _signedInAccount();
      addTearDown(h.close);
      await h.controller.loadAdBlocker();
      h.api
        ..onUpdateDnsFilter = ((String _, bool adBlocking) async {
          h.api.dnsFilterSettings = DnsFilterSettings(
            adBlocking: adBlocking,
            available: true,
          );
          throw const ApiException(statusCode: 504, errorCode: 'api_error');
        })
        ..onDnsFilter = ((String _) async => throw _lost);
      await h.controller.setAdBlocking(true);
      expect(_requests(h), <String>['GET', 'PUT true', 'GET']);
      expect(h.controller.adBlocking, isNull);
      expect(h.controller.adBlockerLoadFailed, isTrue);
      expect(h.controller.adBlockerSaveFailed, isFalse);
      expect(h.controller.adBlockerNeedsLoad, isFalse);

      h.api.onDnsFilter = null;
      await h.controller.loadAdBlocker();
      expect(h.controller.adBlocking, isTrue);
      expect(h.controller.adBlockerLoadFailed, isFalse);
    });

    test('control: a refusal puts back the choice without reading', () async {
      final h = await _signedInAccount();
      addTearDown(h.close);
      await h.controller.loadAdBlocker();
      h.api.onUpdateDnsFilter = (String _, bool _) async =>
          throw const ApiException(statusCode: 429, errorCode: 'rate_limited');
      await h.controller.setAdBlocking(true);
      expect(_requests(h), <String>['GET', 'PUT true']);
      expect(h.controller.adBlocking, isFalse);
      expect(h.controller.adBlockerSaveFailed, isTrue);
      expect(h.controller.adBlockerLoadFailed, isFalse);
    });
  });

  test('a server without the route offers no ad blocker', () async {
    final h = await _signedInAccount();
    addTearDown(h.close);
    expect(h.controller.supportsAdBlocker, isTrue);
    h.api.onDnsFilter = (String _) async =>
        throw const ApiException(statusCode: 404, errorCode: 'not_found');
    await h.controller.loadAdBlocker();
    expect(h.controller.supportsAdBlocker, isFalse);
    expect(h.controller.adBlockerNeedsLoad, isFalse);
    expect(h.controller.adBlockerLoadFailed, isFalse);
    await h.controller.refreshAdBlocker();
    await h.controller.loadAdBlocker();
    expect(_requests(h), <String>['GET']);
  });

  test('a return to the screen reads the choice again', () async {
    final h = await _signedInAccount();
    addTearDown(h.close);
    // Nothing is read before the screen asked once.
    await h.controller.refreshAdBlocker();
    expect(h.api.dnsFilterCalls, isEmpty);
    await h.controller.loadAdBlocker();
    expect(h.controller.adBlocking, isFalse);
    expect(h.controller.adBlockerAvailable, isTrue);

    // Changed on another device, then turned off for everyone.
    h.api.dnsFilterSettings = const DnsFilterSettings(
      adBlocking: true,
      available: false,
    );
    await h.controller.refreshAdBlocker();
    expect(_requests(h), <String>['GET', 'GET']);
    expect(h.controller.adBlocking, isTrue);
    expect(h.controller.adBlockerAvailable, isFalse);

    // A failed read keeps the last answer and says so.
    h.api.onDnsFilter = (String _) async => throw _lost;
    await h.controller.refreshAdBlocker();
    expect(h.controller.adBlocking, isTrue);
    expect(h.controller.adBlockerLoadFailed, isTrue);
  });
}
