import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/features/auth/auth_page.dart';
import 'session/support/session_harness.dart';
import 'support/interface_harness.dart' as ui;

void main() {
  for (final (language, address) in const [
    ('fr', '123@example.test'),
    ('ar', 'abc@example.test'),
    ('ar', '123@example.test'),
    ('he', '123@example.test'),
    ('fa', '123@example.test'),
    ('ur', '123@example.test'),
    ('ps', '123@example.test'),
  ]) {
    testWidgets('audit9 l10n input order $language $address', (tester) async {
      await ui.loadAppFonts();
      ui.usePhone(tester, ui.phone15);
      final h = SessionHarness();
      addTearDown(h.close);
      await h.controller.initialize();
      await tester.pumpWidget(
        ui.interfaceApp(
          h.controller,
          locale: Locale(language),
          home: () =>
              AuthenticationPage(controller: h.controller, loginOnly: true),
        ),
      );
      await tester.pumpAndSettle();
      final field = find.byKey(const ValueKey('auth-login-email'));
      await tester.ensureVisible(field);
      await tester.enterText(field, address);
      await tester.pumpAndSettle();
      final editable = find.descendant(
        of: field,
        matching: find.byType(EditableText),
      );
      final render = tester.state<EditableTextState>(editable).renderEditable;
      expect(tester.widget<TextFormField>(field).controller!.text, address);
      expect(tester.state<FormFieldState<String>>(field).isValid, isTrue);
      double x(int index) => render
          .getBoxesForSelection(
            TextSelection(baseOffset: index, extentOffset: index + 1),
          )
          .single
          .left;
      final positions = <double>[x(0), x(3), x(4)];
      final direction = render.textDirection;
      await tester.pumpWidget(const SizedBox.shrink());
      expect(
        positions,
        orderedEquals([...positions]..sort()),
        reason: '$language $direction $address, x(local, @, domain)',
      );
    }, variant: ui.iosOnly);
  }
}
