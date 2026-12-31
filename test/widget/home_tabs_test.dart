import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fuzevpn_ios/core/models.dart';
import 'package:fuzevpn_ios/core/play_billing.dart';
import 'package:fuzevpn_ios/core/repositories.dart';
import 'package:fuzevpn_ios/features/home/home_shell.dart';

import '../session/support/session_harness.dart';
import '../support/interface_harness.dart';

Location _place(String city, {String id = 'x'}) =>
    Location(id: id, city: city, countryCode: 'FR', displayName: city);

void main() {
  testWidgets('a place is named by the catalogue, else device, else choice', (
    tester,
  ) async {
    usePhone(tester, phone15);
    final h = await InterfaceHarness.account();
    final controller = h.controller;
    await controller.connect();
    expect(controller.currentDeviceId, registeredDevice.deviceId);
    void device(Location location) => controller.deviceList = DeviceList(
      limit: 2,
      devices: [
        VpnDevice(
          deviceId: registeredDevice.deviceId,
          name: '',
          location: location,
          createdAt: null,
        ),
      ],
    );
    Future<void> expectCity(String city) async {
      await tester.pumpWidget(
        interfaceApp(
          controller,
          home: () => Scaffold(
            body: ConnectionLocationSelector(
              controller: controller,
              onPressed: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(city), findsOneWidget);
    }

    final other = _place('Lyon', id: 'y');
    controller
      ..locations = [other, _place('Catalogue')]
      ..selectedLocation = _place('Choix')
      ..tunnelState = connectedAt(_place('Catalogue'));
    device(_place('Appareil'));
    await expectCity('Catalogue');
    controller.locations = [other];
    await expectCity('Appareil');
    device(other);
    await expectCity('Choix');
    controller.selectedLocation = other;
    await expectCity(french.connection_chooseLocation);
    controller
      ..tunnelState = const VpnRuntimeState(phase: VpnRuntimePhase.idle)
      ..selectedLocation = null;
    await expectCity(french.connection_chooseLocation);
    await tester.pumpWidget(const SizedBox.shrink());
    await h.close();
  }, variant: iosOnly);

  testWidgets('tabs mount on demand and retain the search across visits', (
    tester,
  ) async {
    usePhone(tester, phone15);
    final h = await InterfaceHarness.account();
    addTearDown(h.close);
    await h.showHome(tester);

    Future<void> visit(String label) async {
      await tester.tap(find.text(label).last);
      await tester.pumpAndSettle();
    }

    final locations = find.byType(LocationsPage, skipOffstage: false);
    final account = find.byType(AccountPage, skipOffstage: false);
    final connection = find.byType(ConnectionPage);
    final initialBounds = tester.getRect(connection);
    expect(locations, findsNothing);
    expect(account, findsNothing);

    // A subscription update belongs to the controller, even on first launch.
    h.billing.subscription = const BillingSubscription(
      status: 'active',
      hasAccess: true,
    );
    await h.controller.billing.refreshSubscription();
    await tester.pumpAndSettle();
    expect(h.controller.billing.subscription?.hasAccess, isTrue);
    expect(account, findsNothing);

    final selector = find.byType(ConnectionLocationSelector);
    await tester.ensureVisible(selector);
    await tester.pumpAndSettle();
    await tester.tap(selector.hitTestable());
    await tester.pumpAndSettle();
    final state = tester.state(locations);
    final search = find.byKey(const ValueKey('locations-search'));
    await tester.enterText(search, 'Frank');
    await tester.pumpAndSettle();
    expect(account, findsNothing);

    await visit(french.nav_account);
    expect(find.text(french.billing_active), findsOneWidget);
    expect(tester.state(locations), same(state));
    await visit(french.nav_locations);
    expect(tester.state(locations), same(state));
    final field = tester.widget<TextField>(search);
    expect(field.controller!.text, 'Frank');
    expect(field.focusNode!.hasFocus, isFalse);
    expect(account, findsOneWidget);
    await visit(french.nav_connection);
    expect(tester.getRect(connection), initialBounds);
    await tester.pumpWidget(const SizedBox.shrink());
  }, variant: iosOnly);
}
