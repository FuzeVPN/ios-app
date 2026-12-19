import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/billing_controller.dart';
import 'package:fuzevpn_ios/core/device_profile.dart';
import 'package:fuzevpn_ios/core/play_billing.dart';
import 'package:fuzevpn_ios/widgets/external_link.dart';
import 'package:fuzevpn_ios/widgets/remote_focus.dart';
import 'package:fuzevpn_ios/widgets/television_remote.dart';
import 'package:qr/qr.dart';

const _device = MethodChannel('com.fuzevpn/device');
final _ring = find.byKey(const ValueKey('remote-focus-ring'));

/// A touch, as on a phone: focus rings disappear until the next key.
Future<void> _touch(WidgetTester tester) async {
  final TestGesture gesture = await tester.startGesture(
    Offset.zero,
    kind: PointerDeviceKind.touch,
  );
  await gesture.cancel();
  await tester.pump();
}

/// The key of the button that holds the primary focus.
Key? _focusedKey() => FocusManager.instance.primaryFocus?.context
    ?.findAncestorWidgetOfExactType<TextButton>()
    ?.key;

Widget _buttons() => MaterialApp(
  builder: (BuildContext context, Widget? child) =>
      RemoteFocusHighlight(child: child!),
  home: Scaffold(
    body: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          TextButton(
            key: const ValueKey('first'),
            onPressed: () {},
            child: const Text('Premier'),
          ),
          TextButton(
            key: const ValueKey('second'),
            onPressed: () {},
            child: const Text('Second'),
          ),
        ],
      ),
    ),
  ),
);

void main() {
  group('anneau de focus', () {
    testWidgets('suit la télécommande et disparaît au toucher', (tester) async {
      await tester.pumpWidget(_buttons());
      await _touch(tester);
      expect(_ring, findsNothing);

      // Without a focused control, the first arrow press focuses one.
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.pump();
      expect(_ring, findsOneWidget);
      expect(_focusedKey(), const ValueKey('first'));

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.pump();
      expect(_focusedKey(), const ValueKey('second'));
      expect(_ring, findsOneWidget);

      await _touch(tester);
      await tester.pump();
      expect(_ring, findsNothing);
    });

    testWidgets('rien autour d’un champ de saisie', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          builder: (BuildContext context, Widget? child) =>
              RemoteFocusHighlight(child: child!),
          home: const Scaffold(body: TextField(autofocus: true)),
        ),
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pump();
      await tester.pump();
      expect(
        FocusManager.instance.highlightMode,
        FocusHighlightMode.traditional,
      );
      expect(_ring, findsNothing);
      await _touch(tester);
    });
  });

  group('télécommande TV', () {
    Widget form() => MaterialApp(
      builder: (BuildContext context, Widget? child) =>
          RemoteFocusHighlight(child: TelevisionRemote(child: child!)),
      home: Scaffold(
        body: Column(
          children: <Widget>[
            TextButton(
              key: const ValueKey('first'),
              autofocus: true,
              onPressed: () {},
              child: const Text('Premier'),
            ),
            const TextField(key: ValueKey('email')),
            const TextField(key: ValueKey('password')),
            TextButton(
              key: const ValueKey('submit'),
              onPressed: () {},
              child: const Text('Valider'),
            ),
          ],
        ),
      ),
    );

    bool hasFocus(String key) =>
        FocusManager.instance.primaryFocus?.context
            ?.findAncestorWidgetOfExactType<TextField>()
            ?.key ==
        ValueKey(key);

    // What the page loses at the bottom: the Scaffold shrinks its body.
    double keyboardSpace(WidgetTester tester) =>
        600 - tester.getSize(find.byType(Column)).height;

    testWidgets('le focus se voit dès l’ouverture, sans touche', (
      tester,
    ) async {
      await tester.pumpWidget(form());
      await tester.pump();
      await tester.pump();
      expect(
        FocusManager.instance.highlightMode,
        FocusHighlightMode.traditional,
      );
      expect(_focusedKey(), const ValueKey('first'));
      expect(_ring, findsOneWidget);
      expect(keyboardSpace(tester), 0);
    });

    testWidgets('haut et bas sortent des champs, OK rouvre le clavier', (
      tester,
    ) async {
      await tester.pumpWidget(form());
      await tester.pump();
      Future<void> press(LogicalKeyboardKey key) async {
        await tester.sendKeyEvent(key);
        await tester.pump();
        await tester.pump();
      }

      await press(LogicalKeyboardKey.arrowDown);
      expect(hasFocus('email'), isTrue);
      // The lower half stays free for the TV keyboard.
      expect(keyboardSpace(tester), 300);

      await press(LogicalKeyboardKey.arrowDown);
      expect(hasFocus('password'), isTrue);

      // The keyboard closed with Back: OK brings it back.
      tester.testTextInput.log.clear();
      await press(LogicalKeyboardKey.select);
      expect(
        tester.testTextInput.log.map((MethodCall call) => call.method),
        contains('TextInput.show'),
      );
      expect(hasFocus('password'), isTrue);

      await press(LogicalKeyboardKey.arrowDown);
      expect(_focusedKey(), const ValueKey('submit'));
      expect(keyboardSpace(tester), 0);

      await press(LogicalKeyboardKey.arrowUp);
      expect(hasFocus('password'), isTrue);
      await press(LogicalKeyboardKey.arrowUp);
      await press(LogicalKeyboardKey.arrowUp);
      expect(_focusedKey(), const ValueKey('first'));
    });

    testWidgets('rend le réglage du focus en partant', (tester) async {
      final FocusHighlightStrategy before =
          FocusManager.instance.highlightStrategy;
      await tester.pumpWidget(form());
      expect(
        FocusManager.instance.highlightStrategy,
        FocusHighlightStrategy.alwaysTraditional,
      );
      await tester.pumpWidget(const SizedBox());
      expect(FocusManager.instance.highlightStrategy, before);
    });
  });

  group('profil de l’appareil', () {
    tearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(_device, null),
    );

    void answer(Object? Function(MethodCall call) reply) =>
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(_device, (call) async => reply(call));

    testWidgets('lit une TV Amazon', (tester) async {
      MethodCall? received;
      answer((call) {
        received = call;
        return <String, Object>{'television': true, 'amazon': true};
      });
      expect(
        await DeviceProfile.load(),
        const DeviceProfile(television: true, amazon: true),
      );
      expect(received?.method, 'getProfile');
      expect(received?.arguments, isNull);
    });

    testWidgets('identifie Play seulement sur déclaration explicite', (
      tester,
    ) async {
      for (final source in <Object?>[true, false, 'true', null]) {
        answer(
          (_) => <String, Object?>{
            'television': false,
            'amazon': false,
            'play_install': source,
          },
        );
        expect((await DeviceProfile.load()).playInstall, source == true);
      }
    });

    testWidgets('garde le téléphone sans réponse valable', (tester) async {
      answer((_) => <String, Object>{'television': 'yes', 'amazon': false});
      expect(await DeviceProfile.load(), DeviceProfile.handheld);
      answer((_) => throw PlatformException(code: 'unavailable'));
      expect(await DeviceProfile.load(), DeviceProfile.handheld);
    });
  });

  testWidgets('le QR code tient dans sa place, modules entiers', (
    tester,
  ) async {
    final Uri url = Uri.parse(
      'https://play.google.com/store/account/subscriptions?sku=premium&package=com.fuzevpn',
    );
    await tester.pumpWidget(Center(child: LinkQrCode(url: url)));
    final Finder code = find.byKey(const ValueKey('external-link-qr'));
    expect(tester.getSize(code), const Size.square(168));
    // The same address, encoded as the dialog does, fits with its quiet zone.
    final QrImage image = QrImage(
      QrCode(
        payload: QrPayload.fromString(url.toString()),
        errorCorrectLevel: QrErrorCorrectLevel.medium,
      ),
    );
    expect((168 / (image.moduleCount + 8)).floor(), greaterThanOrEqualTo(3));
  });

  test('Fire TV : aucune offre, le compte abonné se connecte', () async {
    final BillingController billing = BillingController(
      gateway: const UnavailablePlayBillingGateway.otherStore(),
      api: const UnavailableBillingApi(),
      currentAccount: () => null,
    );
    addTearDown(billing.dispose);
    await billing.loadPlans();
    expect(billing.plans, isEmpty);
    expect(billing.messageKey, 'billing.otherStore');
  });
}
