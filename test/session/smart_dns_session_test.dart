// The account's SmartDNS against the session rules: a guest is not offered
// it, only the address that was shown is authorized and never through the
// VPN, a change whose answer is lost shows what the server holds, a refusal
// says why, a missing route hides it and a return to the screen reads it
// again.
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/api_exception.dart';
import 'package:fuzevpn_ios/core/models.dart';
import 'package:fuzevpn_ios/core/repositories.dart';
import 'package:fuzevpn_ios/core/smart_dns.dart';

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

/// A signed-in account whose SmartDNS state was read once; [authorized] is
/// the address the server holds for it, if any.
Future<SessionHarness> _loaded({String? authorized = '81.2.69.160'}) async {
  final h = await _signedInAccount();
  h.api.smartDnsStatus = h.api.smartDnsWith(
    ip: authorized,
    keepIp: authorized != null,
  );
  await h.controller.loadSmartDns();
  expect(h.controller.smartDns, h.api.smartDnsStatus, reason: observe(h));
  return h;
}

List<String> _requests(SessionHarness h) =>
    h.api.smartDnsCalls.map(((String, String) call) => call.$1).toList();

ApiException _refusal(int statusCode, String code) =>
    ApiException(statusCode: statusCode, errorCode: code);

void main() {
  for (final action in ['PUT ip', 'DELETE ip', 'PUT node']) {
    for (final event in ['no change', 'sign out', 'start VPN']) {
      test('SmartDNS $action pending HTTP opening during $event', () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        const home = '81.2.69.160';
        final h = await _loaded(authorized: action == 'PUT ip' ? null : home);
        addTearDown(h.close);
        final client = DelayedHttpOpening();
        h.api.onAuthorizeSmartDnsIp = (token) => client.sendWith(
          (api) => api.authorizeSmartDnsIp(
            token,
            expectedSourceIp: home,
            expectedIp: null,
          ),
        );
        h.api.onRemoveSmartDnsIp = (token) => client.sendWith(
          (api) => api.removeSmartDnsIp(token, expectedIp: home),
        );
        h.api.onChooseSmartDnsNode = (token, node) => client.sendWith(
          (api) => api.chooseSmartDnsNode(token: token, node: node),
        );

        final change = switch (action) {
          'PUT ip' => h.controller.authorizeSmartDnsIp(),
          'DELETE ip' => h.controller.removeSmartDnsIp(),
          _ => h.controller.chooseSmartDnsNode('philadelphia-01'),
        };
        await client.opening.future.timeout(const Duration(seconds: 3));
        if (event == 'sign out') await h.controller.signOut();
        if (event == 'start VPN') {
          h.tunnel.emit(connectedAt(frankfurt));
          await pumpEventQueue();
          expect(h.controller.smartDnsThroughVpn, isTrue);
        }
        expect(h.controller.isSignedIn, event != 'sign out');
        expect(client.bytes, 0);
        expect(client.requestsClosed, 0);
        client.opened.complete();
        await change;

        if (event == 'sign out' ||
            (event == 'start VPN' && action == 'PUT ip')) {
          expect(client.bytes, 0);
          expect(client.requestsClosed, 0);
          expect(client.aborts, greaterThan(0));
        } else {
          expect(client.bytes, greaterThan(0));
          expect(client.requestsClosed, 1);
        }
        expect(h.controller.smartDnsBusy, isFalse);
        if (event == 'start VPN' && action == 'PUT ip') {
          h.tunnel.emit(_idle);
          await pumpEventQueue();
          expect(h.controller.smartDnsCurrentIp, isNull);
          expect(h.controller.smartDnsNeedsLoad, isTrue);
        }
      });
    }
  }

  test('a guest is not offered SmartDNS and nothing is asked', () async {
    final h = await _signedInGuest();
    addTearDown(h.close);
    expect(h.controller.supportsSmartDns, isFalse);
    expect(h.controller.smartDnsNeedsLoad, isFalse);
    await h.controller.loadSmartDns();
    await h.controller.refreshSmartDns();
    await h.controller.chooseSmartDnsNode('london-01');
    await h.controller.removeSmartDnsIp();
    expect(h.api.smartDnsCalls, isEmpty);
    expect(h.controller.smartDns, isNull);
  });

  test('a session the service limits is not offered SmartDNS', () async {
    final h = await _signedInAccount();
    addTearDown(h.close);
    expect(h.controller.supportsSmartDns, isTrue);
    expect(h.controller.smartDnsNeedsLoad, isTrue);
    h.api.onSmartDns = (String _) async =>
        throw _refusal(409, 'account_login_required');
    await h.controller.loadSmartDns();
    expect(h.controller.supportsSmartDns, isFalse);
    expect(h.controller.smartDnsLoadFailed, isFalse);
    expect(h.controller.isSignedIn, isTrue);
    await h.controller.loadSmartDns();
    expect(_requests(h), <String>['GET']);
  });

  test('a server without the route offers no SmartDNS', () async {
    final h = await _signedInAccount();
    addTearDown(h.close);
    h.api.onSmartDns = (String _) async => throw _refusal(404, 'not_found');
    await h.controller.loadSmartDns();
    expect(h.controller.supportsSmartDns, isFalse);
    expect(h.controller.smartDnsNeedsLoad, isFalse);
    expect(h.controller.smartDnsLoadFailed, isFalse);
    await h.controller.refreshSmartDns();
    await h.controller.loadSmartDns();
    expect(_requests(h), <String>['GET']);
  });

  test('a refused access ends the session like any account request', () async {
    final h = await _signedInAccount();
    addTearDown(h.close);
    h.api.onSmartDns = (String _) async => throw unauthorized;
    await h.controller.loadSmartDns();
    await pumpEventQueue();
    expect(h.controller.isSignedIn, isFalse, reason: observe(h));
    expect(h.controller.supportsSmartDns, isFalse);
    expect(h.controller.smartDns, isNull);
  });

  group('the chosen server', () {
    test('is saved and shown from the server answer', () async {
      final h = await _loaded();
      addTearDown(h.close);
      expect(h.controller.smartDnsChoice, SmartDnsStatus.defaultChoice);
      final answered = Completer<void>();
      h.api.onChooseSmartDnsNode = (String _, String node) async {
        await answered.future;
        return h.api.smartDnsStatus = h.api.smartDnsWith(choice: node);
      };

      final Future<void> save = h.controller.chooseSmartDnsNode(
        'philadelphia-01',
      );
      // Shown at once, and nothing else starts meanwhile.
      expect(h.controller.smartDnsChoice, 'philadelphia-01');
      expect(h.controller.smartDnsBusy, isTrue);
      await h.controller.chooseSmartDnsNode('london-01');
      await h.controller.removeSmartDnsIp();
      await h.controller.loadSmartDns();
      answered.complete();
      await save;
      h.api.onChooseSmartDnsNode = null;

      expect(h.api.smartDnsCalls, <(String, String)>[
        ('GET', 'token-b'),
        ('PUT philadelphia-01', 'token-b'),
      ]);
      expect(h.controller.smartDnsChoice, 'philadelphia-01');
      expect(h.controller.smartDns?.effectiveNode, smartDnsPhiladelphia);
      expect(h.controller.smartDnsBusy, isFalse);
      expect(h.controller.smartDnsFailure, isNull);

      // The same choice again asks nothing.
      await h.controller.chooseSmartDnsNode('philadelphia-01');
      await h.controller.chooseSmartDnsNode(SmartDnsStatus.defaultChoice);
      expect(_requests(h), <String>[
        'GET',
        'PUT philadelphia-01',
        'PUT default',
      ]);
      expect(h.controller.smartDnsChoice, SmartDnsStatus.defaultChoice);
    });

    test('refused as no longer offered, is put back and the servers are read '
        'again', () async {
      final h = await _loaded();
      addTearDown(h.close);
      h.api.onChooseSmartDnsNode = (String _, String _) async {
        // The server left the list meanwhile.
        h.api.smartDnsStatus = SmartDnsStatus(
          available: true,
          eligible: true,
          dnsServers: h.api.smartDnsStatus.dnsServers,
          ip: h.api.smartDnsStatus.ip,
          effectiveNode: smartDnsLondon,
          defaultNode: smartDnsLondon,
          nodes: const <SmartDnsNode>[smartDnsLondon],
        );
        throw _refusal(409, 'smartdns_node_unavailable');
      };
      await h.controller.chooseSmartDnsNode('philadelphia-01');
      expect(_requests(h), <String>['GET', 'PUT philadelphia-01', 'GET']);
      expect(h.controller.smartDnsChoice, SmartDnsStatus.defaultChoice);
      expect(h.controller.smartDns?.nodes, <SmartDnsNode>[smartDnsLondon]);
      expect(h.controller.smartDnsFailure, SmartDnsFailure.nodeUnavailable);
      expect(h.controller.smartDnsLoadFailed, isFalse);
      expect(h.controller.smartDnsBusy, isFalse);

      // The next change clears the message.
      h.api.onChooseSmartDnsNode = null;
      await h.controller.chooseSmartDnsNode('london-01');
      expect(h.controller.smartDnsFailure, isNull);
      expect(h.controller.smartDnsChoice, 'london-01');
    });

    test('refused while SmartDNS is turned off, shows it unavailable', () async {
      final h = await _loaded();
      addTearDown(h.close);
      h.api.onChooseSmartDnsNode = (String _, String _) async =>
          throw _refusal(409, 'smartdns_unavailable');
      await h.controller.chooseSmartDnsNode('philadelphia-01');
      expect(_requests(h), <String>['GET', 'PUT philadelphia-01']);
      expect(h.controller.smartDnsChoice, SmartDnsStatus.defaultChoice);
      expect(h.controller.smartDns?.available, isFalse);
      expect(h.controller.smartDns?.ip, '81.2.69.160');
      expect(h.controller.smartDnsFailure, SmartDnsFailure.save);
    });

    test('refused by the rate limit, says to wait', () async {
      final h = await _loaded();
      addTearDown(h.close);
      h.api.onChooseSmartDnsNode = (String _, String _) async =>
          throw _refusal(429, 'rate_limited');
      await h.controller.chooseSmartDnsNode('philadelphia-01');
      expect(_requests(h), <String>['GET', 'PUT philadelphia-01']);
      expect(h.controller.smartDnsChoice, SmartDnsStatus.defaultChoice);
      expect(h.controller.smartDnsFailure, SmartDnsFailure.rateLimited);
      expect(h.controller.smartDns?.available, isTrue);
    });

    test('refused for another reason, is put back without reading', () async {
      final h = await _loaded();
      addTearDown(h.close);
      h.api.onChooseSmartDnsNode = (String _, String _) async =>
          throw _refusal(400, 'invalid_request');
      await h.controller.chooseSmartDnsNode('philadelphia-01');
      expect(_requests(h), <String>['GET', 'PUT philadelphia-01']);
      expect(h.controller.smartDnsChoice, SmartDnsStatus.defaultChoice);
      expect(h.controller.smartDnsFailure, SmartDnsFailure.save);
      expect(h.controller.smartDnsLoadFailed, isFalse);
    });
  });

  group('a change whose answer is lost', () {
    test('shows the new choice when the server applied it', () async {
      final h = await _loaded();
      addTearDown(h.close);
      h.api.onChooseSmartDnsNode = (String _, String node) async {
        h.api.smartDnsStatus = h.api.smartDnsWith(choice: node);
        throw _lost;
      };
      await h.controller.chooseSmartDnsNode('philadelphia-01');
      expect(_requests(h), <String>['GET', 'PUT philadelphia-01', 'GET']);
      expect(h.controller.smartDnsChoice, 'philadelphia-01');
      expect(h.controller.smartDnsFailure, isNull);
      expect(h.controller.smartDnsLoadFailed, isFalse);
      expect(h.controller.smartDnsBusy, isFalse);
    });

    test('puts back and says so when the server kept the choice', () async {
      final h = await _loaded();
      addTearDown(h.close);
      h.api.onChooseSmartDnsNode = (String _, String _) async => throw _lost;
      await h.controller.chooseSmartDnsNode('philadelphia-01');
      expect(_requests(h), <String>['GET', 'PUT philadelphia-01', 'GET']);
      expect(h.controller.smartDnsChoice, SmartDnsStatus.defaultChoice);
      expect(h.controller.smartDnsFailure, SmartDnsFailure.save);
    });

    test('shows no state while the server value cannot be read', () async {
      final h = await _loaded();
      addTearDown(h.close);
      h.api
        ..onRemoveSmartDnsIp = ((String _) async {
          h.api.smartDnsStatus = h.api.smartDnsWith(keepIp: false);
          throw _refusal(504, 'api_error');
        })
        ..onSmartDns = ((String _) async => throw _lost);
      await h.controller.removeSmartDnsIp();
      expect(_requests(h), <String>['GET', 'DELETE', 'GET']);
      expect(h.controller.smartDns, isNull);
      expect(h.controller.smartDnsChoice, isNull);
      expect(h.controller.smartDnsLoadFailed, isTrue);
      expect(h.controller.smartDnsFailure, isNull);
      expect(h.controller.smartDnsNeedsLoad, isFalse);

      // Nothing changes on a state that is not known.
      await h.controller.chooseSmartDnsNode('philadelphia-01');
      expect(_requests(h), <String>['GET', 'DELETE', 'GET']);

      h.api.onSmartDns = null;
      await h.controller.loadSmartDns();
      expect(h.controller.smartDns?.ip, isNull);
      expect(h.controller.smartDnsLoadFailed, isFalse);
    });
  });

  group('the authorized address', () {
    test('a server-side replacement needs its own confirmation', () async {
      final h = await _loaded();
      addTearDown(h.close);
      const replacement = '81.2.69.161';
      h.api.smartDnsStatus = h.api.smartDnsWith(ip: replacement);
      await h.controller.removeSmartDnsIp(confirmedIp: '81.2.69.160');
      expect(_requests(h), ['GET', 'DELETE', 'GET']);
      expect(h.api.smartDnsStatus.ip, replacement);
      expect(h.controller.smartDns?.ip, replacement);
      expect(h.controller.smartDnsFailure, SmartDnsFailure.save);

      await h.controller.removeSmartDnsIp(confirmedIp: replacement);
      expect(_requests(h), ['GET', 'DELETE', 'GET', 'DELETE']);
      expect(h.controller.smartDns?.ip, isNull);
      expect(h.controller.smartDnsFailure, isNull);
    });

    test('an already removed address needs no further change', () async {
      final h = await _loaded();
      addTearDown(h.close);
      h.api.smartDnsStatus = h.api.smartDnsWith(keepIp: false);
      await h.controller.removeSmartDnsIp();
      expect(_requests(h), ['GET', 'DELETE']);
      expect(h.controller.smartDns?.ip, isNull);
      expect(h.controller.smartDnsFailure, isNull);
    });

    test('an unreadable conflict clears the stale target until retry', () async {
      final h = await _loaded();
      addTearDown(h.close);
      h.api.smartDnsStatus = h.api.smartDnsWith(ip: '81.2.69.161');
      h.api.onSmartDns = (_) async => throw _lost;
      await h.controller.removeSmartDnsIp();
      expect(h.controller.smartDns, isNull);
      expect(h.controller.smartDnsLoadFailed, isTrue);
      await h.controller.removeSmartDnsIp();
      expect(_requests(h), ['GET', 'DELETE', 'GET']);
      h.api.onSmartDns = null;
      await h.controller.loadSmartDns();
      expect(h.controller.smartDns?.ip, '81.2.69.161');
      expect(h.controller.smartDnsLoadFailed, isFalse);
    });

    test('is withdrawn and the chosen server kept', () async {
      final h = await _loaded();
      addTearDown(h.close);
      await h.controller.chooseSmartDnsNode('philadelphia-01');
      final Future<void> removal = h.controller.removeSmartDnsIp();
      expect(h.controller.smartDnsBusy, isTrue);
      await removal;
      expect(h.api.smartDnsCalls.last, ('DELETE', 'token-b'));
      expect(h.controller.smartDns?.ip, isNull);
      expect(h.controller.smartDnsChoice, 'philadelphia-01');
      expect(h.controller.smartDnsFailure, isNull);
      expect(h.controller.smartDnsBusy, isFalse);

      // Nothing is left to withdraw.
      await h.controller.removeSmartDnsIp();
      expect(_requests(h), <String>['GET', 'PUT philadelphia-01', 'DELETE']);
    });

    test('kept by a refusal, stays shown with the reason', () async {
      final h = await _loaded();
      addTearDown(h.close);
      h.api.onRemoveSmartDnsIp = (String _) async =>
          throw _refusal(429, 'rate_limited');
      await h.controller.removeSmartDnsIp();
      expect(h.controller.smartDns?.ip, '81.2.69.160');
      expect(h.controller.smartDnsFailure, SmartDnsFailure.rateLimited);
    });
  });

  group('the address of the home', () {
    for (final previous in <String?>[null, '81.2.69.161']) {
      const replacement = '81.2.69.162';
      test('another device changes $previous before the GET', () async {
        final h = await _loaded(authorized: previous);
        addTearDown(h.close);
        h.api.smartDnsStatus = h.api.smartDnsWith(ip: replacement);
        await h.controller.authorizeSmartDnsIp();
        expect(_requests(h), ['GET', 'GET']);
        expect(h.api.smartDnsStatus.ip, replacement);
        expect(h.api.smartDnsStatus.changesLeft, 3);
        expect(h.controller.smartDns?.ip, replacement);
        expect(h.controller.smartDnsFailure, SmartDnsFailure.save);

        await h.controller.authorizeSmartDnsIp();
        expect(_requests(h), ['GET', 'GET', 'GET', 'PUT ip']);
        expect(h.controller.smartDns?.ip, '81.2.69.160');
        expect(h.controller.smartDns?.changesLeft, 2);
      });

      test('another device changes $previous after the GET', () async {
        final h = await _loaded(authorized: previous);
        addTearDown(h.close);
        h.api.onSmartDns = (_) async {
          final before = h.api.smartDnsWith();
          h.api.onSmartDns = null;
          h.api.smartDnsStatus = h.api.smartDnsWith(ip: replacement);
          return before;
        };
        await h.controller.authorizeSmartDnsIp();
        expect(_requests(h), ['GET', 'GET', 'PUT ip', 'GET']);
        expect(h.api.smartDnsStatus.ip, replacement);
        expect(h.api.smartDnsStatus.changesLeft, 3);
        expect(h.controller.smartDns?.ip, replacement);
        expect(h.controller.smartDnsFailure, SmartDnsFailure.save);
      });
    }

    test('a conflict refreshes the source without authorizing it', () async {
      final h = await _loaded(authorized: null);
      addTearDown(h.close);
      h.api.onSmartDns = (_) async {
        final before = h.api.smartDnsWith();
        h.api.smartDnsCallerIp = '81.2.69.161';
        return before;
      };
      await h.controller.authorizeSmartDnsIp();
      expect(_requests(h), ['GET', 'GET', 'PUT ip', 'GET']);
      expect(h.controller.smartDnsCurrentIp, '81.2.69.161');
      expect(h.controller.smartDns?.ip, isNull);
      expect(h.controller.smartDns?.changesLeft, 3);
      expect(h.controller.smartDnsFailure, SmartDnsFailure.save);
      h.api.onSmartDns = null;
      await h.controller.authorizeSmartDnsIp();
      expect(h.controller.smartDns?.ip, '81.2.69.161');
      expect(h.controller.smartDns?.changesLeft, 2);
      expect(h.controller.smartDnsFailure, isNull);
    });

    test('a lost preflight GET cannot be a lost authorization', () async {
      final h = await _loaded(authorized: '81.2.69.161');
      addTearDown(h.close);
      h.api.onSmartDns = (_) async => throw _lost;
      await h.controller.authorizeSmartDnsIp();
      expect(_requests(h), ['GET', 'GET']);
      expect(h.controller.smartDns?.ip, '81.2.69.161');
      expect(h.controller.smartDnsFailure, SmartDnsFailure.save);
      expect(h.controller.smartDnsLoadFailed, isFalse);
    });

    test('a tunnel cycle invalidates even a matching preflight', () async {
      final h = await _loaded(authorized: null);
      addTearDown(h.close);
      final reply = Completer<SmartDnsStatus>();
      h.api.onSmartDns = (_) => reply.future;
      final change = h.controller.authorizeSmartDnsIp();
      await pumpEventQueue();
      expect(_requests(h), ['GET', 'GET']);
      h.tunnel.emit(connectedAt(frankfurt));
      await pumpEventQueue();
      h.tunnel.emit(_idle);
      await pumpEventQueue();
      reply.complete(h.api.smartDnsWith());
      await change;
      expect(_requests(h), ['GET', 'GET']);
      expect(h.controller.smartDnsCurrentIp, isNull);
      expect(h.controller.smartDnsNeedsLoad, isTrue);
    });

    test('is authorized as shown, once read again', () async {
      final h = await _loaded(authorized: null);
      addTearDown(h.close);
      expect(h.controller.smartDns?.ip, isNull);
      expect(h.controller.smartDnsCurrentIp, '81.2.69.160');

      final Future<void> authorization = h.controller.authorizeSmartDnsIp();
      expect(h.controller.smartDnsBusy, isTrue);
      await authorization;

      expect(h.api.smartDnsCalls, <(String, String)>[
        ('GET', 'token-b'),
        ('GET', 'token-b'),
        ('PUT ip', 'token-b'),
      ]);
      expect(h.controller.smartDns?.ip, '81.2.69.160');
      expect(h.controller.smartDns?.currentIpMatches, isTrue);
      expect(h.controller.smartDns?.changesLeft, 2);
      expect(h.controller.smartDnsFailure, isNull);
      expect(h.controller.smartDnsBusy, isFalse);

      // The authorized address is not authorized again.
      await h.controller.authorizeSmartDnsIp();
      expect(_requests(h), <String>['GET', 'GET', 'PUT ip']);
    });

    test('replaces the address of another network', () async {
      final h = await _loaded(authorized: '81.2.69.161');
      addTearDown(h.close);
      expect(h.controller.smartDns?.currentIpMatches, isFalse);
      await h.controller.authorizeSmartDnsIp();
      expect(_requests(h), <String>['GET', 'GET', 'PUT ip']);
      expect(h.controller.smartDns?.ip, '81.2.69.160');
      expect(h.controller.smartDnsFailure, isNull);
    });

    test('changed since it was shown, is not authorized', () async {
      final h = await _loaded(authorized: null);
      addTearDown(h.close);
      // The device left the Wi-Fi of the home meanwhile.
      h.api.smartDnsCallerIp = '81.2.69.170';
      await h.controller.authorizeSmartDnsIp();
      expect(_requests(h), <String>['GET', 'GET']);
      expect(h.controller.smartDns?.ip, isNull);
      expect(h.controller.smartDnsCurrentIp, '81.2.69.170');
      expect(h.controller.smartDnsFailure, SmartDnsFailure.save);
      expect(h.controller.smartDnsBusy, isFalse);

      // The address now shown can be authorized.
      await h.controller.authorizeSmartDnsIp();
      expect(_requests(h), <String>['GET', 'GET', 'GET', 'PUT ip']);
      expect(h.controller.smartDns?.ip, '81.2.69.170');
      expect(h.controller.smartDnsFailure, isNull);
    });

    test('unknown to the service, offers nothing to authorize', () async {
      final h = await _signedInAccount();
      addTearDown(h.close);
      h.api.smartDnsCallerIp = null;
      await h.controller.loadSmartDns();
      expect(h.controller.smartDnsCurrentIp, isNull);
      await h.controller.authorizeSmartDnsIp();
      expect(_requests(h), <String>['GET']);
    });

    test('is never read or authorized through the VPN', () async {
      final h = await _loaded(authorized: null);
      addTearDown(h.close);
      h.tunnel.emit(connectedAt(frankfurt));
      await pumpEventQueue();
      expect(h.controller.smartDnsThroughVpn, isTrue);
      expect(h.controller.smartDnsCurrentIp, isNull);
      await h.controller.authorizeSmartDnsIp();
      expect(_requests(h), <String>['GET']);

      // Read through the tunnel, the address is a server's: it is not shown,
      // and the state is read again once the tunnel has stopped.
      h.api.smartDnsCallerIp = '51.15.0.10';
      await h.controller.refreshSmartDns();
      expect(h.controller.smartDns?.currentIp, '51.15.0.10');
      expect(h.controller.smartDnsCurrentIp, isNull);
      expect(h.controller.smartDnsNeedsLoad, isFalse);

      h.tunnel.emit(_idle);
      await pumpEventQueue();
      expect(h.controller.smartDnsThroughVpn, isFalse);
      expect(h.controller.smartDnsCurrentIp, isNull);
      expect(h.controller.smartDnsNeedsLoad, isTrue);
      h.api.smartDnsCallerIp = '81.2.69.160';
      await h.controller.loadSmartDns();
      expect(h.controller.smartDnsNeedsLoad, isFalse);
      expect(h.controller.smartDnsCurrentIp, '81.2.69.160');
    });

    // NetworkExtension can retain a tunnel after a stop it
    // did not confirm. The state read meanwhile may name a server's address:
    // it is not offered, and it is read again once the stop is confirmed.
    for (final VpnRuntimeState confirmed in <VpnRuntimeState>[
      _idle,
      const VpnRuntimeState(
        phase: VpnRuntimePhase.error,
        protocol: VpnProtocol.wireGuard,
        messageCode: 'wireguard_stop_timeout',
        noTunnelLeft: true,
      ),
    ]) {
      test('on iOS, is not read through a tunnel whose stop is unconfirmed, '
          'then read again (${confirmed.phase.name})', () async {
        debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
        addTearDown(() => debugDefaultTargetPlatformOverride = null);
        final h = await _loaded(authorized: null);
        addTearDown(h.close);
        h.tunnel.emit(
          VpnRuntimeState(
            phase: VpnRuntimePhase.error,
            protocol: VpnProtocol.wireGuard,
            messageCode: 'wireguard_stop_timeout',
            locationId: frankfurt.id,
          ),
        );
        await pumpEventQueue();
        expect(h.controller.needsStopConfirmation, isTrue, reason: observe(h));
        expect(h.controller.smartDnsThroughVpn, isTrue);
        expect(h.controller.smartDnsCurrentIp, isNull);
        await h.controller.authorizeSmartDnsIp();
        expect(_requests(h), <String>['GET']);

        // Read through the retained tunnel, the address is a server's.
        h.api.smartDnsCallerIp = '51.15.0.10';
        await h.controller.refreshSmartDns();
        expect(h.controller.smartDns?.currentIp, '51.15.0.10');
        expect(h.controller.smartDnsCurrentIp, isNull);
        expect(h.controller.smartDnsNeedsLoad, isFalse);

        h.tunnel.emit(confirmed);
        await pumpEventQueue();
        expect(h.controller.smartDnsThroughVpn, isFalse);
        expect(h.controller.smartDnsCurrentIp, isNull);
        expect(h.controller.smartDnsNeedsLoad, isTrue);
        h.api.smartDnsCallerIp = '81.2.69.160';
        await h.controller.loadSmartDns();
        expect(h.controller.smartDnsNeedsLoad, isFalse);
        expect(h.controller.smartDnsCurrentIp, '81.2.69.160');
      });
    }

    test('refused by the service, says why and authorizes nothing', () async {
      for (final (String code, SmartDnsFailure failure)
          in <(String, SmartDnsFailure)>[
            ('smartdns_ip_is_vpn', SmartDnsFailure.vpn),
            ('smartdns_ipv4_required', SmartDnsFailure.ipv4Required),
            ('smartdns_ip_not_public', SmartDnsFailure.notPublic),
            ('smartdns_ip_taken', SmartDnsFailure.taken),
            (
              'smartdns_ip_unverified',
              SmartDnsFailure.temporarilyUnavailable,
            ),
            ('confirmation_required', SmartDnsFailure.save),
          ]) {
        final h = await _loaded(authorized: null);
        addTearDown(h.close);
        h.api.onAuthorizeSmartDnsIp = (String _) async =>
            throw _refusal(code == 'confirmation_required' ? 400 : 409, code);
        await h.controller.authorizeSmartDnsIp();
        expect(_requests(h), <String>['GET', 'GET', 'PUT ip'], reason: code);
        expect(h.controller.smartDns?.ip, isNull, reason: code);
        expect(h.controller.smartDnsFailure, failure, reason: code);
        expect(h.controller.smartDnsBusy, isFalse, reason: code);
        expect(h.controller.isSignedIn, isTrue, reason: code);
      }
    });

    test('refused without a subscription, shows the account as such', () async {
      final h = await _loaded(authorized: null);
      addTearDown(h.close);
      h.api.onAuthorizeSmartDnsIp = (String _) async =>
          throw _refusal(403, 'subscription_required');
      await h.controller.authorizeSmartDnsIp();
      expect(h.controller.smartDns?.eligible, isFalse);
      expect(h.controller.smartDns?.ip, isNull);
      expect(h.controller.smartDnsFailure, isNull);
    });

    test('refused after three changes, shows when the next one is', () async {
      final h = await _loaded(authorized: null);
      addTearDown(h.close);
      h.api.onAuthorizeSmartDnsIp = (String _) async => throw const ApiException(
        statusCode: 429,
        errorCode: 'smartdns_ip_change_limited',
        retryAfterSeconds: 3600,
      );
      final DateTime before = DateTime.now().toUtc();
      await h.controller.authorizeSmartDnsIp();
      expect(h.controller.smartDnsFailure, SmartDnsFailure.changeLimited);
      expect(h.controller.smartDns?.changesLeft, 0);
      final DateTime next = h.controller.smartDns!.nextChangeAt!;
      expect(next.isBefore(before.add(const Duration(minutes: 59))), isFalse);
      expect(next.isAfter(before.add(const Duration(minutes: 61))), isFalse);
    });

    test('whose authorization answer is lost, shows what the server '
        'holds', () async {
      final h = await _loaded(authorized: null);
      addTearDown(h.close);
      h.api.onAuthorizeSmartDnsIp = (String _) async {
        h.api.smartDnsStatus = h.api.smartDnsWith(ip: '81.2.69.160');
        throw _lost;
      };
      await h.controller.authorizeSmartDnsIp();
      expect(_requests(h), <String>['GET', 'GET', 'PUT ip', 'GET']);
      expect(h.controller.smartDns?.ip, '81.2.69.160');
      expect(h.controller.smartDnsFailure, isNull);

      // Kept by the server, the previous state is put back and says so.
      final other = await _loaded(authorized: null);
      addTearDown(other.close);
      other.api.onAuthorizeSmartDnsIp = (String _) async => throw _lost;
      await other.controller.authorizeSmartDnsIp();
      expect(other.controller.smartDns?.ip, isNull);
      expect(other.controller.smartDnsFailure, SmartDnsFailure.save);
    });
  });

  test('a return to the screen reads the state again', () async {
    final h = await _signedInAccount();
    addTearDown(h.close);
    // Nothing is read before the screen asked once.
    await h.controller.refreshSmartDns();
    expect(h.api.smartDnsCalls, isEmpty);
    await h.controller.loadSmartDns();
    expect(h.controller.smartDns?.ip, '81.2.69.160');
    expect(h.controller.smartDnsNeedsLoad, isFalse);

    // The address was replaced in the customer area meanwhile.
    h.api.smartDnsStatus = SmartDnsStatus(
      available: false,
      eligible: true,
      dnsServers: const <String>['51.15.0.10'],
      ip: '81.2.69.161',
    );
    await h.controller.refreshSmartDns();
    expect(_requests(h), <String>['GET', 'GET']);
    expect(h.controller.smartDns?.ip, '81.2.69.161');
    expect(h.controller.smartDns?.available, isFalse);

    // A failed read keeps the last answer and says so.
    h.api.onSmartDns = (String _) async => throw _lost;
    await h.controller.refreshSmartDns();
    expect(h.controller.smartDns?.ip, '81.2.69.161');
    expect(h.controller.smartDnsLoadFailed, isTrue);

    h.api.onSmartDns = null;
    await h.controller.loadSmartDns();
    expect(h.controller.smartDnsLoadFailed, isFalse);
  });

  test('audit7 SmartDNS must not send a new PUT after sign-out', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final h = await _loaded(authorized: null);
    addTearDown(h.close);
    final answer = Completer<SmartDnsStatus>();
    final current = h.api.smartDnsWith();
    h.api.onSmartDns = (_) => answer.future;
    final change = h.controller.authorizeSmartDnsIp();
    await pumpEventQueue();
    expect(_requests(h), ['GET', 'GET']);
    await h.controller.signOut();
    expect(h.controller.isSignedIn, isFalse);
    expect(_requests(h), ['GET', 'GET']);
    answer.complete(current);
    await change;
    expect(_requests(h), ['GET', 'GET']);
  });

  test('another account session reads its own state', () async {
    final h = await _loaded();
    addTearDown(h.close);
    await h.controller.signOut();
    await pumpEventQueue();
    expect(h.controller.isSignedIn, isFalse, reason: observe(h));
    expect(h.controller.smartDns, isNull);
    expect(h.controller.supportsSmartDns, isFalse);
  });
}
