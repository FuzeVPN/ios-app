import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/l10n/generated/app_localizations.dart';
import 'package:fuzevpn_ios/widgets/external_link.dart';

import '../support/interface_harness.dart';

final _copy = find.byKey(const ValueKey('copy-external-link'));
final _uri = Uri.parse('https://example.invalid/privacy');

Future<void> _open(
  WidgetTester tester,
  Locale locale, {
  Phone phone = phoneSe,
  double scale = 1.94,
}) async {
  const launcher = MethodChannel('plugins.flutter.io/url_launcher');
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(launcher, (_) async => false);
  addTearDown(() => messenger.setMockMethodCallHandler(launcher, null));
  usePhone(tester, phone, textScale: scale);
  final h = await InterfaceHarness.signedOut();
  addTearDown(h.close);
  await tester.pumpWidget(
    interfaceApp(
      h.controller,
      locale: locale,
      home: () => Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () => openExternalLink(context, _uri),
            child: const Text('Open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadAppFonts);

  for (final (language, phone, scale) in [
    ('fr', phoneSe1, 1.94),
    ('en', phoneSe, 2.76),
    ('ar', phoneSe, 1.94),
  ]) {
    testWidgets('retries reveal one fresh result above the URL ($language)', (
      tester,
    ) async {
      var copied = false;
      useClipboard(tester, works: () => copied);
      await _open(tester, Locale(language), phone: phone, scale: scale);
      final labels = AppLocalizations.of(tester.element(_copy));
      final scroll = tester.state<ScrollableState>(
        find
            .descendant(
              of: find.byType(AlertDialog),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      final seen = <int>{};
      for (final success in [false, false, true, true, false]) {
        copied = success;
        // Retry from the QR code, including after an identical result.
        scroll.position.jumpTo(scroll.position.maxScrollExtent);
        await tester.pumpAndSettle();
        await tester.tap(_copy);
        await tester.pumpAndSettle();
        final label = success
            ? labels.externalLink_copied
            : labels.externalLink_copyFailed;
        final message = find.text(label);
        expect(fullySeen(tester, message), isTrue);
        expect(
          tester.getBottomLeft(message).dy,
          lessThan(tester.getTopLeft(find.byType(SelectableText)).dy),
        );
        expect(announced(tester), [label]);
        expect(seen.add(liveRegions(tester).single), isTrue);
        expect(_copy.hitTestable(), findsOneWidget);
      }
    }, variant: iosOnly);
  }

  testWidgets('pre-frame taps share a pending copy and closing cancels UI', (
    tester,
  ) async {
    final messenger = tester.binding.defaultBinaryMessenger;
    final gate = Completer<void>();
    var calls = 0;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        calls++;
        await gate.future;
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    await _open(tester, const Locale('fr'));
    await tester.tap(_copy);
    await tester.tap(_copy);
    await tester.pumpAndSettle();
    expect(calls, 1);
    final point = tester.getCenter(find.text(french.action_close));
    await tester.tapAt(point);
    await tester.tapAt(point);
    await tester.pumpAndSettle();
    gate.complete();
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text(french.externalLink_copied), findsNothing);
    expect(find.text('Open').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, variant: iosOnly);
}
