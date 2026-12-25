import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/core/models.dart';
import 'package:fuzevpn_ios/core/repositories.dart';

import 'session/support/session_harness.dart';
import 'support/interface_harness.dart';

void main() {
  setUpAll(loadAppFonts);

  testWidgets('the home page says that the location kept for this device is '
      'unavailable', (tester) async {
    usePhone(tester, phoneSe1, textScale: 1.35);
    late final InterfaceHarness h;
    await tester.runAsync(() async => h = await InterfaceHarness.account());
    addTearDown(h.close);
    h.api.onDevices = (_) async => DeviceList(
      limit: 2,
      devices: [
        VpnDevice(
          deviceId: 'device-a',
          name: 'iPhone',
          location: Location(
            id: frankfurt.id,
            city: frankfurt.city,
            countryCode: frankfurt.countryCode,
            displayName: frankfurt.displayName,
          ),
          createdAt: null,
          profiles: const [
            VpnProfile(protocol: VpnProtocol.wireGuard, status: 'active'),
          ],
        ),
      ],
    );
    h.controller.currentDeviceId = 'device-a';
    await h.controller.refreshDevices();
    await h.showHome(tester);
    final notice = find.text(
      french.connection_locationUnavailable(frankfurt.displayName),
    );
    expect(notice, findsNothing);

    h.api.catalogue = const [paris];
    await h.controller.refreshLocations();
    await tester.pumpAndSettle();
    expect(h.controller.selectedLocation?.id, frankfurt.id);
    expect(notice, findsOneWidget);
    await scrollToSee(tester, notice);
    // Said once: the card's own label does not repeat it.
    expect(
      spoken(tester).where(
        (data) => data.label.contains(
          french.connection_locationUnavailable(frankfurt.displayName),
        ),
      ),
      hasLength(1),
    );

    // The tunnel that runs there is not unavailable.
    h.tunnel.emit(connectedAt(frankfurt));
    await tester.pumpAndSettle();
    expect(notice, findsNothing);
    h.tunnel.emit(const VpnRuntimeState(phase: VpnRuntimePhase.idle));
    await tester.pumpAndSettle();
    expect(notice, findsOneWidget);

    h.api.catalogue = const [frankfurt, paris];
    await h.controller.refreshLocations();
    await tester.pumpAndSettle();
    expect(notice, findsNothing);
  }, variant: iosOnly);

  test('iOS keeps the app running during its connection work', () {
    final module = File(
      'ios/Runner/Platform/PlatformModule.swift',
    ).readAsStringSync();
    final start = module.indexOf('case "setAppRequest":');
    final handler = module.substring(
      start,
      module.indexOf('case "setNotificationLocale":'),
    );
    final end = handler.indexOf('appRequest?.end()');
    final next = handler.indexOf(
      'appRequest = pending ? TunnelBackgroundActivity(',
    );
    // The period before is released first: iOS ends an app that keeps one.
    expect(end, greaterThan(0));
    expect(next, greaterThan(end));
    expect(handler, contains(': nil'));
    expect(
      module,
      contains('private var appRequest: TunnelBackgroundActivity?'),
    );
  });
}
