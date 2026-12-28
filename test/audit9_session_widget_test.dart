import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/app.dart';
import 'package:fuzevpn_ios/widgets/account_deletion_dialog.dart';

import 'session/support/session_harness.dart' as harness;
import 'support/interface_harness.dart';

void main() {
  setUpAll(loadAppFonts);

  for (final frameDuringEnd in [true, false]) {
    testWidgets(
      'audit9 session dialogue de suppression après expiration, image intermédiaire = $frameDuringEnd',
      (tester) async {
        usePhone(tester, phone15);
        final h = await InterfaceHarness.account(hasPassword: true);
        addTearDown(h.close);
        await tester.pumpWidget(
          FuzeVpnApp(controller: h.controller, autoInitialize: false),
        );
        await tester.pumpAndSettle();
        final warning = find.byKey(const ValueKey('delete-account-warning'));
        final field = find.byKey(const ValueKey('delete-account-password'));
        unawaited(
          showAccountDeletionRequest(
            tester.element(find.byType(Scaffold).first),
            h.controller,
          ),
        );
        await tester.pumpAndSettle();
        expect(warning, findsOneWidget);
        await tester.enterText(field, 'fixture');
        await tester.pump();
        final clear = Completer<void>();
        h.store.onClear = () => clear.future;
        h.api.onDevices = (_) async => throw harness.unauthorized;
        final refresh = h.controller.refreshDevices();
        if (frameDuringEnd) {
          await tester.pump();
          expect(h.controller.sessionTermination?.inProgress, isTrue);
        }
        clear.complete();
        await refresh;
        await tester.pumpAndSettle();
        expect(h.controller.isSignedIn, isFalse);
        expect(h.controller.sessionTermination, isNull);
        expect(h.api.deletions, 0);
        expect(
          warning,
          findsNothing,
          reason: 'La confirmation du compte expiré doit être fermée',
        );
        expect(field, findsNothing);
      },
      variant: iosOnly,
    );
  }
}
