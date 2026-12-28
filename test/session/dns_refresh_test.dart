import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/api_exception.dart';
import 'package:fuzevpn_ios/core/dns_filter.dart';
import 'package:fuzevpn_ios/core/models.dart';
import 'package:fuzevpn_ios/core/repositories.dart';
import 'package:fuzevpn_ios/core/smart_dns.dart';

import '../support/http_transport_doubles.dart';
import 'support/session_harness.dart';

const _home = '81.2.69.160';
const _away = '81.2.69.170';
const _limited = ApiException(statusCode: 429, errorCode: 'rate_limited');

Future<SessionHarness> _account() async {
  debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
  addTearDown(() => debugDefaultTargetPlatformOverride = null);
  final h = SessionHarness();
  addTearDown(h.close);
  h.store.activeUser = 'registered-b';
  h.store.accountSessions['registered-b'] = session('token-b');
  h.store.deviceIds['registered-b'] = 'device-a';
  await h.controller.initialize();
  expect(h.controller.isSignedIn, isTrue);
  return h;
}

void main() {
  for (final applied in [false, true]) {
    test(
      'SmartDNS first readable confirmation after a lost reply, applied = $applied',
      () async {
        final h = await _account();
        await h.controller.loadSmartDns();
        final release = Completer<void>();
        h.api.onChooseSmartDnsNode = (_, _) async {
          await release.future;
          throw const ApiNetworkException();
        };
        var reads = 0;
        h.api.onSmartDns = (_) async {
          if (++reads == 1) throw const ApiNetworkException();
          return h.api.smartDnsWith(choice: applied ? smartDnsLondon.id : null);
        };
        final save = h.controller.chooseSmartDnsNode(smartDnsLondon.id);
        await h.controller.refreshSmartDns();
        release.complete();
        await save;
        await pumpEventQueue();
        expect(h.api.smartDnsCalls.map((call) => call.$1), [
          'GET',
          'PUT london-01',
          'GET',
          'GET',
        ]);
        expect(h.controller.smartDnsLoadFailed, isFalse);
        expect(
          h.controller.smartDnsFailure,
          applied ? null : SmartDnsFailure.save,
        );
        expect(h.controller.smartDnsNodeFailed, !applied);
      },
    );

    for (final action in ['PUT ip', 'DELETE', 'PUT london-01']) {
      test(
        'SmartDNS delayed refresh after $action, applied elsewhere = $applied',
        () async {
          final h = await _account();
          h.api.smartDnsCallerIp = _away;
          await h.controller.loadSmartDns();
          final release = Completer<void>();
          Future<SmartDnsStatus> refuse() async {
            await release.future;
            throw _limited;
          }

          h.api.onChooseSmartDnsNode = (_, _) => refuse();
          h.api.onRemoveSmartDnsIp = (_) => refuse();
          h.api.onAuthorizeSmartDnsIp = (_) => refuse();
          final save = switch (action) {
            'PUT ip' => h.controller.authorizeSmartDnsIp(),
            'DELETE' => h.controller.removeSmartDnsIp(),
            _ => h.controller.chooseSmartDnsNode(smartDnsLondon.id),
          };
          await pumpEventQueue();
          expect(h.api.smartDnsCalls.last.$1, action);
          await h.controller.refreshSmartDns();
          await h.controller.refreshSmartDns();
          final read = Completer<SmartDnsStatus>();
          h.api.onSmartDns = (_) => read.future;
          release.complete();
          await save;
          expect(h.controller.smartDnsFailure, SmartDnsFailure.rateLimited);
          expect(h.controller.smartDnsBusy, isTrue);
          read.complete(
            h.api.smartDnsWith(
              ip: applied && action == 'PUT ip' ? _away : _home,
              keepIp: !applied || action != 'DELETE',
              choice: applied && action == 'PUT london-01'
                  ? smartDnsLondon.id
                  : null,
            ),
          );
          await pumpEventQueue();
          expect(h.controller.smartDnsBusy, isFalse);
          expect(h.api.smartDnsCalls.map((call) => call.$1), [
            'GET',
            if (action == 'PUT ip') 'GET',
            action,
            'GET',
          ]);
          expect(
            h.controller.smartDnsFailure,
            applied ? null : SmartDnsFailure.rateLimited,
          );
          expect(
            h.controller.smartDnsNodeFailed,
            !applied && action == 'PUT london-01',
          );
          await h.controller.refreshSmartDns();
          expect(h.controller.smartDnsFailure, isNull);
          expect(h.controller.smartDnsNodeFailed, isFalse);
        },
      );
    }

    test(
      'DNS filter queued refresh after refused disable, applied elsewhere = $applied',
      () async {
        final h = await _account();
        h.api.dnsFilterSettings = const DnsFilterSettings(
          adBlocking: true,
          available: false,
        );
        await h.controller.loadAdBlocker();
        final refused = Completer<void>();
        h.api.onUpdateDnsFilter = (_, _) async {
          await refused.future;
          throw _limited;
        };
        final read = Completer<DnsFilterSettings>();
        h.api.onDnsFilter = (_) => read.future;
        final save = h.controller.setAdBlocking(false);
        await h.controller.refreshAdBlocker();
        await h.controller.refreshAdBlocker();
        refused.complete();
        await save;
        final failure = h.controller.adBlockerSaveFailureId;
        expect(failure, isNotNull);
        read.complete(DnsFilterSettings(adBlocking: !applied, available: true));
        await pumpEventQueue();
        expect(h.api.dnsFilterCalls.map((call) => call.$1), [
          'GET',
          'PUT false',
          'GET',
        ]);
        expect(h.controller.adBlockerAvailable, isTrue);
        expect(h.controller.adBlocking, !applied);
        expect(
          h.controller.adBlockerSaveFailureId,
          applied ? isNull : same(failure),
        );
        await h.controller.refreshAdBlocker();
        expect(h.controller.adBlockerSaveFailed, isFalse);
      },
    );
  }

  test(
    'SmartDNS inventory after a refusal can confirm the requested node',
    () async {
      final h = await _account();
      await h.controller.loadSmartDns();
      h.api.onChooseSmartDnsNode = (_, node) async {
        h.api.smartDnsStatus = h.api.smartDnsWith(choice: node);
        throw const ApiException(
          statusCode: 409,
          errorCode: 'smartdns_node_unavailable',
        );
      };
      await h.controller.chooseSmartDnsNode(smartDnsLondon.id);
      expect(h.controller.smartDnsChoice, smartDnsLondon.id);
      expect(h.controller.smartDnsFailure, isNull);
      expect(h.controller.smartDnsNodeFailed, isFalse);
      expect(h.api.smartDnsCalls.map((call) => call.$1), [
        'GET',
        'PUT london-01',
        'GET',
      ]);
    },
  );

  test(
    'SmartDNS does not attribute an address refusal to a different network',
    () async {
      final h = await _account();
      h.api.smartDnsCallerIp = _away;
      await h.controller.loadSmartDns();
      final release = Completer<void>();
      h.api.onAuthorizeSmartDnsIp = (_) async {
        await release.future;
        throw const ApiException(
          statusCode: 409,
          errorCode: 'smartdns_ip_taken',
        );
      };
      final save = h.controller.authorizeSmartDnsIp();
      await pumpEventQueue();
      expect(h.api.smartDnsCalls.last.$1, 'PUT ip');
      h.api.smartDnsCallerIp = _home;
      await h.controller.refreshSmartDns();
      release.complete();
      await save;
      await pumpEventQueue();
      expect(h.controller.smartDnsCurrentIp, _home);
      expect(h.controller.smartDnsFailure, isNull);
      expect(h.api.smartDnsCalls.map((call) => call.$1), [
        'GET',
        'GET',
        'PUT ip',
        'GET',
      ]);
    },
  );

  test(
    'DNS filter save and read failures keep independent identities',
    () async {
      final h = await _account();
      await h.controller.loadAdBlocker();
      h.api.onUpdateDnsFilter = (_, _) async => throw _limited;
      h.api.onDnsFilter = (_) async => throw const ApiNetworkException();
      final save = h.controller.setAdBlocking(true);
      await h.controller.refreshAdBlocker();
      await save;
      await pumpEventQueue();
      final write = h.controller.adBlockerSaveFailureId;
      final read = h.controller.adBlockerLoadFailureId;
      expect(write, isNotNull);
      expect(read, isNotNull);
      await h.controller.loadAdBlocker();
      expect(h.controller.adBlockerSaveFailureId, same(write));
      expect(h.controller.adBlockerLoadFailureId, isNot(same(read)));
      h.api.onDnsFilter = null;
      await h.controller.loadAdBlocker();
      expect(h.controller.adBlockerLoadFailureId, isNull);
      expect(h.controller.adBlockerSaveFailureId, isNull);
    },
  );

  test(
    'DNS refresh and refusal belong to the original session even with the same token',
    () async {
      final h = await _account();
      await h.controller.loadAdBlocker();
      await h.controller.loadSmartDns();
      final release = Completer<void>();
      h.api.onUpdateDnsFilter = (_, _) async {
        await release.future;
        throw _limited;
      };
      h.api.onRemoveSmartDnsIp = (_) async {
        await release.future;
        throw _limited;
      };
      final save = h.controller.setAdBlocking(true);
      final remove = h.controller.removeSmartDnsIp();
      await pumpEventQueue();
      await h.controller.refreshAdBlocker();
      await h.controller.refreshSmartDns();
      await h.controller.signOut();
      await h.controller.signIn(email: 'b@example.test', password: 'x');
      expect(h.controller.token, 'token-b');
      await h.controller.loadSmartDns();
      await h.controller.loadAdBlocker();
      release.complete();
      await Future.wait([save, remove]);
      await pumpEventQueue();
      expect(h.controller.adBlockerSaveFailed, isFalse);
      expect(h.controller.smartDnsFailure, isNull);
      expect(h.api.dnsFilterCalls.map((call) => call.$1), [
        'GET',
        'PUT true',
        'GET',
      ]);
      expect(h.api.smartDnsCalls.map((call) => call.$1), [
        'GET',
        'DELETE',
        'GET',
      ]);
    },
  );

  for (final attempt in [false, true]) {
    test(
      'SmartDNS pending HTTP opening across idle counters, tunnel attempt = $attempt',
      () async {
        final h = await _account();
        h.api.smartDnsCallerIp = _away;
        await h.controller.loadSmartDns();
        final client = DelayedHttpOpening();
        h.api.onAuthorizeSmartDnsIp = (token) => client.sendWith(
          (api) => api.authorizeSmartDnsIp(
            token,
            expectedSourceIp: _away,
            expectedIp: _home,
          ),
        );
        final save = h.controller.authorizeSmartDnsIp();
        await client.opening.future.timeout(const Duration(seconds: 3));
        if (attempt) {
          h.tunnel.emit(
            const VpnRuntimeState(phase: VpnRuntimePhase.connecting),
          );
          h.tunnel.emit(
            const VpnRuntimeState(
              phase: VpnRuntimePhase.error,
              protocol: VpnProtocol.openVpn,
              messageCode: 'openvpn_stop_timeout',
            ),
          );
          await pumpEventQueue();
          expect(h.controller.needsStopConfirmation, isTrue);
        }
        for (final bytes in [1, 2]) {
          h.tunnel.emit(
            VpnRuntimeState(phase: VpnRuntimePhase.idle, receivedBytes: bytes),
          );
        }
        await pumpEventQueue();
        expect(h.controller.smartDnsThroughVpn, isFalse);
        client.opened.complete();
        await save;
        expect(client.requestsClosed, attempt ? 0 : 1);
        expect(client.bytes, attempt ? isZero : greaterThan(0));
        expect(h.controller.smartDnsNeedsLoad, attempt);
        expect(h.controller.smartDnsCurrentIp, attempt ? null : _away);
        expect(h.controller.smartDns?.ip, _home);
      },
    );
  }

  test(
    'SmartDNS keeps a saved relay but drops the intervening network sample',
    () async {
      final h = await _account();
      await h.controller.loadSmartDns();
      final reply = Completer<SmartDnsStatus>();
      h.api.onChooseSmartDnsNode = (_, _) => reply.future;
      final save = h.controller.chooseSmartDnsNode(smartDnsLondon.id);
      await pumpEventQueue();
      expect(h.api.smartDnsCalls.last.$1, 'PUT london-01');
      h.tunnel.emit(const VpnRuntimeState(phase: VpnRuntimePhase.connecting));
      h.tunnel.emit(const VpnRuntimeState(phase: VpnRuntimePhase.idle));
      await pumpEventQueue();
      h.api.smartDnsCallerIp = _away;
      reply.complete(h.api.smartDnsWith(choice: smartDnsLondon.id));
      await save;
      expect(h.controller.smartDnsChoice, smartDnsLondon.id);
      expect(h.controller.smartDnsCurrentIp, isNull);
      expect(h.controller.smartDnsNeedsLoad, isTrue);
      await h.controller.authorizeSmartDnsIp();
      expect(h.api.smartDnsCalls.map((call) => call.$1), [
        'GET',
        'PUT london-01',
      ]);
    },
  );

  test(
    'SmartDNS discards an old IPv6 observation after a short attempt',
    () async {
      final h = await _account();
      h.api.onSmartDns = (_) async => SmartDnsStatus(
        available: true,
        eligible: true,
        currentIpIsIpv6: true,
      );
      await h.controller.loadSmartDns();
      expect(h.controller.smartDnsCurrentIpIsIpv6, isTrue);
      h.tunnel.emit(const VpnRuntimeState(phase: VpnRuntimePhase.preparing));
      h.tunnel.emit(const VpnRuntimeState(phase: VpnRuntimePhase.idle));
      await pumpEventQueue();
      expect(h.controller.smartDnsCurrentIpIsIpv6, isFalse);
      expect(h.controller.smartDnsNeedsLoad, isTrue);
      h.api.onSmartDns = null;
      await h.controller.loadSmartDns();
      expect(h.controller.smartDnsCurrentIp, _home);
      expect(h.controller.smartDnsNeedsLoad, isFalse);
    },
  );
}
