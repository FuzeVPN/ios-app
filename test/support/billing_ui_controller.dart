import 'package:flutter/foundation.dart';
import 'package:fuzevpn_ios/app_controller.dart';
import 'package:fuzevpn_ios/billing_controller.dart';
import 'package:fuzevpn_ios/core/models.dart';

/// The account card and its real offers route share this registered profile.
class BillingUiController extends ChangeNotifier implements VpnAppController {
  @override
  bool get canManageUnlinkedGuestReceipt => false;
  @override
  bool get canRestoreWithFreshGuestCredential => billing.storeAccountMismatch;
  @override
  bool get needsGuestChoice => false;
  @override
  bool get canSwitchForRestore => true;

  BillingUiController(this.billing, {bool canUseVpn = false})
    : profile = UserProfile(
        userId: 'registered-fixture',
        canUseVpn: canUseVpn,
        email: 'registered@example.invalid',
        firstName: 'Fixture',
      );

  @override
  final BillingController billing;
  @override
  final UserProfile profile;
  @override
  bool get paidProfileUnavailable => false;
  @override
  bool isGuestActionBusy = false;
  @override
  String? guestMessageKey;
  @override
  bool get isSignedIn => true;
  @override
  bool get mayNeedEmailVerification => false;

  void notify() => notifyListeners();

  @override
  void dispose() {
    billing.dispose();
    super.dispose();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
