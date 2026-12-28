import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/core/api_exception.dart';

import '../support/interface_harness.dart';

void main() {
  setUpAll(loadAppFonts);
  for (final (label, status, body, header, message) in [
    ('truncated', 429, '{"error":', '60', french.notice_retryAfter(60)),
    (
      'complete',
      429,
      '{"error":"rate_limited","retry_after_seconds":60}',
      null,
      french.notice_retryAfter(60),
    ),
    ('no delay', 429, '', null, french.notice_tryAgainLater),
    ('invalid delay', 429, '<html>', '-1', french.notice_tryAgainLater),
    ('server error', 500, '', '60', french.notice_api_message('api_error')),
  ]) {
    testWidgets(
      'audit10 API message on connection and device refresh ($label)',
      (tester) async {
        final failure = ApiException.fromResponse(
          statusCode: status,
          body: body,
          retryAfterHeader: header,
        );
        final code = label == 'complete' ? 'rate_limited' : 'api_error';
        final notice = ApiErrorMessages.fromFailure(failure);
        expect(failure.code, code);
        expect(notice.machineCode, code);
        expect(notice.diagnosticCode, 'API-HTTP-$status · $code');

        usePhone(tester, phone15);
        final h = await InterfaceHarness.account();
        addTearDown(h.close);
        await h.showHome(tester);
        h.api.onRegister = (_, _) async => throw failure;
        await h.controller.connect();
        await tester.pumpAndSettle();
        expect(h.api.registered, hasLength(1));
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('connection-error-notice')),
            matching: find.text(message),
          ),
          findsOneWidget,
        );
        h.controller.clearNotice();
        await tester.tap(find.text(french.nav_account));
        await tester.pumpAndSettle();
        final manage = find.text(french.devices_manage);
        await scrollToSee(tester, manage);
        await tester.tap(manage);
        await tester.pumpAndSettle();
        h.api.onDevices = (_) async => throw failure;
        await scrollToSee(
          tester,
          find.byKey(const ValueKey('refresh-devices')),
        );
        await tapKey(tester, 'refresh-devices');
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('refresh-devices-failure')),
            matching: find.text(message),
          ),
          findsOneWidget,
        );
      },
      variant: iosOnly,
    );
  }
}
