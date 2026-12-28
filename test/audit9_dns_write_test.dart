import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/core/api_client.dart';

import 'session/support/session_harness.dart';
import 'support/http_transport_doubles.dart';

void main() {
  for (final smart in [true, false]) {
    for (final sent in [true, false]) {
      test(
        'audit9 DNS ${smart ? 'SmartDNS' : 'filter'} unknown outcome with HTTP body sent = $sent',
        () async {
          debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
          addTearDown(() => debugDefaultTargetPlatformOverride = null);
          final h = SessionHarness();
          addTearDown(h.close);
          h.store.activeUser = 'registered-b';
          h.store.accountSessions['registered-b'] = session('token-b');
          h.store.deviceIds['registered-b'] = 'device-a';
          await h.controller.initialize();
          expect(h.controller.isSignedIn, isTrue);
          final wire = MemoryHttpRequest(
            () async => throw const SocketException('after write'),
          );
          final transport = IoApiHttpTransport(
            client: MemoryHttpClient(() async {
              if (!sent) throw const SocketException('before write');
              return wire;
            }),
          );
          addTearDown(transport.close);
          final api = ApiClient(
            transport: transport,
            baseUri: Uri.parse('https://fixture.invalid/'),
          );
          bool? definitelyNotSent;
          Future<T> track<T>(Future<T> request) async {
            try {
              return await request;
            } on ApiNetworkException catch (error) {
              definitelyNotSent = error.definitelyNotSent;
              rethrow;
            }
          }

          if (smart) {
            await h.controller.loadSmartDns();
            expect(h.controller.smartDns?.ip, '81.2.69.160');
            h.api.onRemoveSmartDnsIp = (token) =>
                track(api.removeSmartDnsIp(token, expectedIp: '81.2.69.160'));
            h.api.onSmartDns = (_) async => throw const ApiNetworkException();
            await h.controller.removeSmartDnsIp();
          } else {
            await h.controller.loadAdBlocker();
            expect(h.controller.adBlocking, isFalse);
            h.api.onUpdateDnsFilter = (token, value) =>
                track(api.updateDnsFilter(token: token, adBlocking: value));
            h.api.onDnsFilter = (_) async => throw const ApiNetworkException();
            await h.controller.setAdBlocking(true);
          }
          expect(wire.bytes.isNotEmpty, sent);
          expect(wire.closeCalls, sent ? 1 : 0);
          expect(definitelyNotSent, !sent);
          final calls = smart ? h.api.smartDnsCalls : h.api.dnsFilterCalls;
          final reads = calls.where((call) => call.$1 == 'GET').length;
          if (smart) {
            expect(
              [
                h.controller.smartDns?.ip,
                h.controller.smartDnsFailure,
                h.controller.smartDnsLoadFailed,
                reads,
              ],
              sent
                  ? [null, null, true, 2]
                  : ['81.2.69.160', SmartDnsFailure.save, false, 1],
            );
          } else {
            expect([
              h.controller.adBlocking,
              h.controller.adBlockerSaveFailed,
              h.controller.adBlockerLoadFailed,
              reads,
            ], sent ? [null, false, true, 2] : [false, true, false, 1]);
          }
        },
      );
    }
  }
}
