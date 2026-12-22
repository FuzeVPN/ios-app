// The connection button and the titles of the home screen at the text sizes
// of iOS: a word too wide shrinks, it is never cut in two.
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/core/repositories.dart';
import 'package:fuzevpn_ios/features/home/home_shell.dart';
import 'package:fuzevpn_ios/l10n/generated/app_localizations.dart';

import 'session/support/session_harness.dart';
import 'support/interface_harness.dart';

/// The words of [paragraph] drawn on more than one line. A line may still end
/// after a hyphen.
List<String> _cutWords(RenderParagraph paragraph) {
  final text = paragraph.text.toPlainText();
  return [
    for (final word in RegExp(r'[^\s\-/·]+').allMatches(text))
      if ({
            for (final box in paragraph.getBoxesForSelection(
              TextSelection(baseOffset: word.start, extentOffset: word.end),
            ))
              box.top.round(),
          }.length >
          1)
        word[0]!,
  ];
}

void main() {
  setUpAll(loadAppFonts);

  test('the check sees a word cut in two', () {
    final paragraph = RenderParagraph(
      const TextSpan(
        text: 'Se connecter',
        style: TextStyle(fontFamily: 'Archivo', fontSize: 40),
      ),
      textDirection: TextDirection.ltr,
    )..layout(const BoxConstraints(maxWidth: 120));
    expect(_cutWords(paragraph), ['connecter']);
    paragraph.layout(const BoxConstraints(maxWidth: 400));
    expect(_cutWords(paragraph), isEmpty);
    paragraph.dispose();
  });

  for (final phone in const [phoneSe1, phoneSe, phone15]) {
    for (final language in const ['fr', 'en', 'de', 'es', 'ro']) {
      testWidgets('$phone, $language: no word is cut', (tester) async {
        final copy = lookupAppLocalizations(Locale(language));
        usePhone(tester, phone);
        final h = await InterfaceHarness.account();
        addTearDown(h.close);
        await h.showHome(tester, locale: Locale(language));

        Future<void> check(String state, String action) async {
          for (final scale in accessibilityScales) {
            tester.platformDispatcher.textScaleFactorTestValue = scale;
            await tester.pumpAndSettle();
            for (final (part, text) in [
              (find.byType(PrimaryVpnAction), action),
              (find.byType(ConnectionLocationSelector), 'Frankfurt'),
              if (state == 'connected')
                (find.byType(TunnelMetricsCard), copy.connection_details),
              (find.byType(ProtocolOptions), copy.connection_advancedOptions),
            ]) {
              final label = find.descendant(
                of: part,
                matching: find.text(text),
              );
              final reason = '$state x$scale "$text"';
              await tester.dragUntilVisible(
                label,
                find.byType(ListView),
                const Offset(0, -80),
              );
              await tester.pumpAndSettle();
              expect(label, findsOneWidget, reason: reason);
              expect(
                _cutWords(tester.renderObject<RenderParagraph>(label)),
                isEmpty,
                reason: reason,
              );
            }
            tester
                .state<ScrollableState>(find.byType(Scrollable).first)
                .position
                .jumpTo(0);
            await tester.pumpAndSettle();
            expect(tester.takeException(), isNull, reason: '$state x$scale');
          }
        }

        await check('disconnected', copy.connection_connect);
        h.tunnel.emit(connectedAt(h.controller.selectedLocation!));
        await tester.pumpAndSettle();
        await check('connected', copy.connection_disconnect);
        // Stops the counters.
        h.tunnel.emit(const VpnRuntimeState(phase: VpnRuntimePhase.idle));
        await tester.pumpAndSettle();
      }, variant: iosOnly);
    }
  }
}
