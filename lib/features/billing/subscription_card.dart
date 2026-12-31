import 'dart:async';

import 'package:flutter/material.dart';

import '../../app_controller.dart';
import '../../app_theme.dart';
import '../../billing_controller.dart';
import '../../core/platform_features.dart';
import '../../core/play_billing.dart';
import '../../l10n/app_copy.dart';
import '../../l10n/app_formats.dart';
import '../../l10n/generated/app_localizations.dart';
import '../../widgets/fuze_brand.dart';
import '../../widgets/fuze_design.dart';
import '../../widgets/guest_recovery_choice.dart';
import '../../widgets/notice_card.dart';
import '../../widgets/verification_banner.dart';
import '../../widgets/vpn_disclosure_text.dart';
import '../auth/auth_page.dart';
import '../auth/guest_claim_page.dart';
import 'premium_offer_widgets.dart';

/// A failed restore can coexist with an unanswered Ask to Buy request.
/// Do not repeat an existing notice or promise access that is already active.
bool showPendingPayment(BillingController billing, String? message) =>
    billing.hasUnsettledPurchase &&
    billing.subscription?.hasAccess != true &&
    message != 'billing.pending' &&
    (message == null || billing.approvalAsked);

/// One source for both the button and its destination on all three screens.
VoidCallback? subscriptionManagementAction(VpnAppController app) {
  final billing = app.billing;
  if (!billing.supportsPlay) return null;
  if (app.canRestoreWithFreshGuestCredential) return null;
  if (app.canManageUnlinkedGuestReceipt) {
    return app.openUnlinkedGuestReceiptManagement;
  }
  // An expired plan alone does not block a new subscription.
  return billing.canManagePlaySubscription &&
          (billing.subscription?.hasAccess == true ||
              billing.playCheckoutBlocked)
      ? billing.openManagement
      : null;
}

bool _canRefreshAccess(VpnAppController app, bool needsProfile) =>
    !app.isGuestActionBusy &&
    (app.billing.canRefreshSubscription ||
        (needsProfile && app.billing.isLoadingCatalog));

/// Access is confirmed, but the VPN right still depends on the profile.
/// A pending store catalogue does not own the profile request.
class PaidAccessRefresh extends StatelessWidget {
  const PaidAccessRefresh({
    super.key,
    required this.controller,
    required this.buttonKey,
    required this.onRefresh,
  });

  final VpnAppController controller;
  final Key buttonKey;
  final VoidCallback? onRefresh;

  @override
  Widget build(BuildContext context) {
    final billing = controller.billing;
    final failure = BillingController.endedByAnswer(billing.messageKey)
        ? billing.messageKey
        : controller.paidProfileUnavailable
        ? 'guest.serviceUnavailable'
        : null;
    final status =
        failure ??
        (controller.isGuestActionBusy || billing.isCheckingAccess
            ? 'billing.checkingAccess'
            : null);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (status != null && status != controller.guestMessageKey) ...[
          _BillingMessage(messageKey: status),
          const SizedBox(height: 12),
        ],
        OutlinedButton.icon(
          key: buttonKey,
          onPressed: _canRefreshAccess(controller, true) ? onRefresh : null,
          icon: const Icon(Icons.refresh),
          label: Text(context.copy('billing.refresh')),
        ),
      ],
    );
  }
}

/// Billing listens to its own state, independently of tunnel traffic updates.
class SubscriptionCard extends StatelessWidget {
  const SubscriptionCard({
    super.key,
    required this.appController,
    this.onUseVpn,
  });

  final VpnAppController appController;
  final VoidCallback? onUseVpn;
  BillingController get controller => appController.billing;

  Future<void> _refreshAccess() async {
    final revision = controller.accountRevision;
    final access = controller.subscription?.hasAccess;
    if (access == true && appController.profile?.canUseVpn == false) {
      return appController.refreshPaidAccess();
    }
    await controller.refreshSubscription();
    // A changed entitlement already schedules a profile read. Only an
    // unchanged answer can require a separate refresh for this gesture.
    if (revision == controller.accountRevision &&
        controller.subscription?.hasAccess == access &&
        appController.profile?.canUseVpn == false) {
      await appController.refreshGuestAccount();
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: controller,
    builder: (context, _) {
      final subscription = controller.subscription;
      final hasAccess = subscription?.hasAccess ?? false;
      final canRestore = !controller.isBusy && !appController.isGuestActionBusy;
      final needsProfile =
          hasAccess && appController.profile?.canUseVpn == false;
      final canRefresh = _canRefreshAccess(appController, needsProfile);
      final manage = subscriptionManagementAction(appController);
      final message = controller.messageKey;
      // Access can be confirmed at checkout too. Do not repeat the title or
      // provider as a second message below the card.
      final repeated =
          hasAccess &&
          (message == 'billing.active' ||
              message == _subscriptionManagerKey(subscription));
      final subtitle = controller.isCheckingAccess
          ? context.copy('billing.checkingAccess')
          : hasAccess
          ? _subscriptionManager(context, subscription)
          : context.copy(
              controller.supportsPlay
                  ? 'billing.subtitle'
                  : 'billing.otherStore',
            );
      final scheme = Theme.of(context).colorScheme;
      return Card(
        key: const ValueKey('account-subscription'),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              const FuzeEyebrow('FuzeVPN'),
              const SizedBox(height: 12),
              Text(
                context.copy(hasAccess ? 'billing.active' : 'billing.title'),
                style: Theme.of(context).textTheme.titleLarge,
              ),
              if (subtitle != null) ...[
                const SizedBox(height: 8),
                Text(
                  subtitle,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
              if (hasAccess && subscription?.expiresAt != null) ...<Widget>[
                const SizedBox(height: 8),
                Text(
                  context.copy(
                    'billing.accessUntil',
                    arguments: <String, Object?>{
                      'date': _subscriptionDate(
                        context,
                        subscription!.expiresAt!,
                      ),
                    },
                  ),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
              if (message != null && !repeated) ...<Widget>[
                const SizedBox(height: 16),
                _BillingMessage(messageKey: message),
              ] else if (controller.playCheckoutBlockedMessageKey
                  case final String blockKey) ...<Widget>[
                const SizedBox(height: 16),
                _BillingMessage(
                  key: const ValueKey('subscription-play-block'),
                  messageKey: blockKey,
                ),
              ],
              if (showPendingPayment(controller, message)) ...<Widget>[
                const SizedBox(height: 16),
                const _BillingMessage(
                  key: ValueKey('subscription-unsettled'),
                  messageKey: 'billing.pending',
                ),
              ] else if (message == null &&
                  !controller.playCheckoutBlocked &&
                  controller.otherPaymentDue) ...<Widget>[
                const SizedBox(height: 16),
                const _BillingMessage(
                  key: ValueKey('subscription-payment-due'),
                  messageKey: 'billing.otherPaymentDue',
                ),
              ],
              if (needsProfile &&
                  appController.paidProfileUnavailable &&
                  !BillingController.endedByAnswer(message) &&
                  appController.guestMessageKey !=
                      'guest.serviceUnavailable') ...[
                const SizedBox(height: 16),
                const _BillingMessage(messageKey: 'guest.serviceUnavailable'),
              ],
              const SizedBox(height: 20),
              // Play refuses a checkout while a premium receipt exists; offer
              // its management instead of a purchase that must fail.
              if (!hasAccess &&
                  controller.supportsPlay &&
                  !controller.playCheckoutBlocked)
                FilledButton.icon(
                  key: const ValueKey('subscription-open'),
                  onPressed: controller.isBusy || controller.deletingAccount
                      ? null
                      : () => Navigator.of(context).push<void>(
                          MaterialPageRoute<void>(
                            builder: (_) => SubscriptionPaywallPage(
                              controller: appController,
                              onUseVpn: onUseVpn,
                              accountOwner:
                                  appController.profile?.isGuest == false
                                  ? controller.accountIdentity
                                  : null,
                            ),
                          ),
                        ),
                  icon: const Icon(Icons.workspace_premium_outlined),
                  label: Text(
                    context.copy('billing.subscribe'),
                    textAlign: TextAlign.center,
                  ),
                )
              else if (manage != null)
                FilledButton.icon(
                  key: const ValueKey('subscription-manage'),
                  onPressed: controller.isBusy ? null : manage,
                  icon: const Icon(Icons.open_in_new),
                  label: Text(
                    context.copy('billing.manage'),
                    textAlign: TextAlign.center,
                  ),
                ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                alignment: WrapAlignment.center,
                children: <Widget>[
                  if (appController.canRestoreWithFreshGuestCredential)
                    TextButton(
                      key: const ValueKey('subscription-switch-account'),
                      onPressed: canRestore && appController.canSwitchForRestore
                          ? () => openFuzeSignIn(context, appController)
                          : null,
                      child: Text(context.copy('action.login')),
                    ),
                  if (controller.supportsPlay)
                    TextButton(
                      key: const ValueKey('subscription-restore'),
                      onPressed: !canRestore
                          ? null
                          : !appController.canRestoreWithFreshGuestCredential
                          ? appController.restoreAccountPurchases
                          : appController.canSwitchForRestore
                          ? appController.restoreWithFreshGuestCredential
                          : null,
                      child: Text(
                        context.copy(
                          controller.isRestoring
                              ? 'billing.restoring'
                              : 'billing.restore',
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  TextButton(
                    key: const ValueKey('subscription-refresh'),
                    onPressed: canRefresh ? _refreshAccess : null,
                    child: Text(
                      context.copy('billing.refresh'),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    },
  );
}

/// A real page can present Play plans before a Fuze identity exists.
class SubscriptionPaywallPage extends StatefulWidget {
  const SubscriptionPaywallPage({
    super.key,
    required this.controller,
    this.accountOwner,
    this.onUseVpn,
  });
  final VpnAppController controller;
  final VoidCallback? onUseVpn;
  // Only for a registered account's card. Guest recovery may switch accounts.
  final Object? accountOwner;

  @override
  State<SubscriptionPaywallPage> createState() =>
      _SubscriptionPaywallPageState();
}

class _SubscriptionPaywallPageState extends State<SubscriptionPaywallPage> {
  PlaySubscriptionPlan? _selectedOffer;
  bool _purchaseRequested = false;
  // That purchase succeeded, and its right was still to be read: reading the
  // access again erases the message that said so.
  bool _purchaseSucceeded = false;
  // The shared notice then answers this page: an earlier one is not shown.
  bool _verificationResent = false;
  // Until it is requested, the page shows the catalogue as loading.
  bool _catalogRequested = false;
  // The account it was requested for, and whether a purchase or a restore
  // asked for here runs: it may open another account, and says what came of it.
  int _catalogAccount = 0;
  bool _acting = false;
  bool _left = false;
  String? _lastMessage;
  // The account's address was to be confirmed, then was: the refusal of the
  // purchase is to be read again.
  bool _addressAwaited = false;
  bool _refusalOutdated = false;
  // Around the result of a purchase or of a restore and the button below it.
  final _resultStart = GlobalKey();
  final _resultEnd = GlobalKey();

  @override
  void initState() {
    super.initState();
    widget.controller.billing.addListener(_onBillingChanged);
    widget.controller.addListener(_onAccountChanged);
    _addressAwaited = widget.controller.mayNeedEmailVerification;
    // Loading notifies at once: the account card under this page cannot be
    // marked for a rebuild while this one is being built.
    WidgetsBinding.instance.addPostFrameCallback((_) => _requestCatalog());
  }

  /// Once, and only when billing is free: the check of the receipts at a launch
  /// may still run, and a request would be ignored meanwhile.
  void _requestCatalog() {
    if (!mounted || _left || _catalogRequested) return;
    final billing = widget.controller.billing;
    if (billing.isBusy || billing.subscription?.hasAccess == true) return;
    _catalogAccount = billing.accountRevision;
    setState(() => _catalogRequested = true);
    unawaited(
      billing.loadPlans(keepMessage: billing.returnedVerificationError),
    );
  }

  /// A guest found again on the return to the app empties the catalogue. It is
  /// requested once more for that account, after the check of its receipts. An
  /// account with the access, or whose purchase is being settled, is offered
  /// nothing: a request would only erase what that check has just said.
  /// [asked]: the message on screen answers an action of this page.
  void _requestCatalogAgain({bool asked = false}) {
    final billing = widget.controller.billing;
    bool settled() => _catalogAccount == billing.accountRevision;
    if (!_catalogRequested || settled()) return;
    if (_acting) return;
    if (billing.catalogLoaded) {
      _catalogAccount = billing.accountRevision;
      return;
    }
    // That check starts only once the change of account is published.
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        if (!mounted ||
            _left ||
            settled() ||
            _acting ||
            billing.isBusy ||
            billing.catalogLoaded ||
            billing.subscription?.hasAccess == true ||
            billing.hasUnsettledPurchase ||
            widget.controller.isGuestActionBusy) {
          return;
        }
        _catalogAccount = billing.accountRevision;
        unawaited(
          billing.loadPlans(
            keepMessage: asked || billing.messageKey == 'billing.inactive',
          ),
        );
      })
      ..ensureVisualUpdate();
  }

  void _onBillingChanged() {
    if (_left) return;
    final billing = widget.controller.billing;
    if (widget.accountOwner != null &&
        !identical(widget.accountOwner, billing.accountIdentity)) {
      // Remove only this route, without cancelling the new customer's work.
      _left = true;
      _selectedOffer = null;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final route = ModalRoute.of(context);
        if (route != null && route.isActive) {
          Navigator.of(context).removeRoute(route);
        }
      });
      return;
    }
    if (_offerWithdrawn(billing, _selectedOffer)) {
      _selectedOffer = null;
    }
    // The App Store sheet answers after the purchase call has returned.
    final message = billing.messageKey;
    if (_purchaseRequested && message != null && message != _lastMessage) {
      unawaited(_showResult());
    }
    _lastMessage = message;
    _requestCatalog();
    _requestCatalogAgain();
    _readRefusalAgain();
  }

  void _onAccountChanged() {
    if (_left) return;
    final controller = widget.controller;
    final awaited = controller.mayNeedEmailVerification;
    _refusalOutdated =
        !awaited &&
        controller.isSignedIn &&
        (_addressAwaited || _refusalOutdated);
    _addressAwaited = awaited;
    _requestCatalogAgain();
    _readRefusalAgain();
  }

  /// The account may be read long after the resend, or without the app having
  /// left the screen. Once for each confirmation, when billing is free.
  void _readRefusalAgain() {
    final billing = widget.controller.billing;
    if (!_refusalOutdated || !_catalogRequested || billing.isBusy) return;
    _refusalOutdated = false;
    if (billing.purchaseBlockedMessageKey == 'billing.purchaseRefused') {
      unawaited(billing.loadPlans());
    }
  }

  @override
  void didUpdateWidget(SubscriptionPaywallPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.billing.removeListener(_onBillingChanged);
      oldWidget.controller.removeListener(_onAccountChanged);
      widget.controller.billing.addListener(_onBillingChanged);
      widget.controller.addListener(_onAccountChanged);
      _addressAwaited = widget.controller.mayNeedEmailVerification;
      _refusalOutdated = false;
      _selectedOffer = null;
    }
  }

  @override
  void dispose() {
    widget.controller.billing.removeListener(_onBillingChanged);
    widget.controller.removeListener(_onAccountChanged);
    _leave();
    super.dispose();
  }

  /// Gives up the purchase whose payment sheet is not open yet. Once: a later
  /// purchase, on another page, is not this one's to cancel.
  void _leave() {
    if (_left) return;
    _left = true;
    widget.controller.billing.cancelPurchasePreparation();
  }

  /// The selected offer, unless something prevents its purchase.
  PlaySubscriptionPlan? get _purchasableOffer {
    final controller = widget.controller;
    final billing = controller.billing;
    final prevented =
        controller.needsGuestChoice ||
        controller.canRestoreWithFreshGuestCredential ||
        controller.isGuestActionBusy ||
        billing.isBusy ||
        billing.subscription?.hasAccess == true ||
        (controller.isSignedIn && !billing.purchaseAllowed);
    return prevented ? null : billing.offeredPlan(_selectedOffer);
  }

  Future<void> _purchase() async {
    // A second gesture can arrive before the first selection is painted.
    final controller = widget.controller;
    final billing = controller.billing;
    final plan = _purchasableOffer;
    if (_left || _acting || plan == null) return;
    setState(() {
      _purchaseRequested = true;
      _purchaseSucceeded = false;
    });
    await _act(() async {
      if (!controller.isSignedIn || controller.profile?.isGuest == true) {
        await controller.beginGuestPurchase(plan);
      } else {
        await billing.purchase(plan);
      }
    });
    await _showResult();
  }

  Future<T> _act<T>(Future<T> Function() action) async {
    final billing = widget.controller.billing;
    final account = billing.accountRevision;
    // The catalogue of this account is still to be requested.
    final owed = _catalogAccount != account;
    _acting = true;
    try {
      return await action();
    } finally {
      _acting = false;
      // Renewal discards the previous catalogue. An empty restore can
      // leave this guest eligible to buy on the page already open.
      final changed = account != billing.accountRevision;
      final needsOffers =
          changed && !billing.catalogLoaded && billing.purchaseAllowed;
      if ((owed && !changed) || needsOffers) {
        if (mounted) _requestCatalogAgain(asked: true);
      } else {
        _catalogAccount = billing.accountRevision;
      }
    }
  }

  /// Scrolls just enough to show the result and the button below it, or the
  /// result first when both do not fit. Opening the guest account empties the
  /// catalogue for a moment: the page shortens and loses its position.
  Future<void> _showResult() async {
    await WidgetsBinding.instance.endOfFrame;
    for (final (anchor, policy) in [
      (_resultEnd, ScrollPositionAlignmentPolicy.keepVisibleAtEnd),
      (_resultStart, ScrollPositionAlignmentPolicy.keepVisibleAtStart),
    ]) {
      final target = anchor.currentContext;
      if (target == null || !target.mounted) return;
      await Scrollable.ensureVisible(target, alignmentPolicy: policy);
    }
  }

  Future<void> _restorePurchases() async {
    final controller = widget.controller;
    // A guest never activated restores as without an account: the receipt may
    // belong to the guest that paid on another device.
    if (controller.canRestoreWithFreshGuestCredential) {
      await _act(controller.restoreWithFreshGuestCredential);
      return _showResult();
    }
    if (controller.canShowHome) {
      controller.dismissGuestOutcome();
      await _act(controller.restoreAccountPurchases);
      return _showResult();
    }
    // A purchase that waits for an approval or its verification may still
    // succeed after this restore, whatever this one answers.
    setState(
      () => _purchaseRequested =
          _purchaseRequested &&
          (controller.billing.hasUnsettledPurchase ||
              controller.billing.approvalAsked),
    );
    final restored = await _act(controller.restoreGuestPurchases);
    if (!mounted || !restored || controller.profile?.canUseVpn != true) {
      return _showResult();
    }
    // The purchase that waited succeeded meanwhile: this page tells so, and
    // the account creation may be open above it.
    if (_purchaseRequested &&
        controller.billing.messageKey == 'billing.success') {
      return _showResult();
    }
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  /// The right read with the profile may only be late. Still missing, the
  /// access itself may have ended.
  Future<void> _refreshAccess() async {
    final controller = widget.controller;
    _purchaseSucceeded |= controller.billing.messageKey == 'billing.success';
    await controller.refreshPaidAccess();
  }

  Future<void> _resendVerification() async {
    final controller = widget.controller;
    await controller.resendVerification();
    if (!mounted) return;
    setState(() => _verificationResent = true);
    await _showResult();
  }

  void _signIn() => openFuzeSignIn(context, widget.controller);

  void _useVpn() {
    if (ModalRoute.isCurrentOf(context) != true) return;
    widget.onUseVpn?.call();
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  /// Back counts at once, without waiting for the end of the transition.
  @override
  Widget build(BuildContext context) => PopScope<Object?>(
    onPopInvokedWithResult: (didPop, _) {
      if (didPop) _leave();
    },
    child: _offers(context),
  );

  Widget _offers(BuildContext context) => AnimatedBuilder(
    animation: Listenable.merge([widget.controller, widget.controller.billing]),
    builder: (context, _) {
      final controller = widget.controller;
      final billing = controller.billing;
      final profile = controller.profile;
      final hasAccess = billing.subscription?.hasAccess == true;
      final activated =
          _purchaseRequested &&
          (_purchaseSucceeded || billing.messageKey == 'billing.success') &&
          profile?.isGuest == true &&
          profile?.canUseVpn == true &&
          hasAccess;
      final loadingCatalog =
          !hasAccess && (!_catalogRequested || billing.isLoadingCatalog);
      final busy =
          loadingCatalog || controller.isGuestActionBusy || billing.isBusy;
      // An external transaction can already grant access before the open
      // sheet returns. The server check and the VPN remain usable meanwhile.
      final accessBusy =
          loadingCatalog ||
          controller.isGuestActionBusy ||
          (!billing.canRefreshSubscription &&
              !(hasAccess && billing.isLoadingCatalog));
      final needsProfile = hasAccess && profile?.canUseVpn != true;
      final showProgress =
          accessBusy && !loadingCatalog && !billing.isManaging && !needsProfile;
      final progressKey = billing.isRestoring
          ? 'billing.restoring'
          : 'billing.verifying';
      final guestMessage = controller.guestMessageKey;
      final showGuestMessage =
          guestMessage != null &&
          !(showProgress &&
              (guestMessage == progressKey ||
                  guestMessage == 'billing.verifying'));
      final selected = billing.offeredPlan(_selectedOffer);
      final canPurchase = !loadingCatalog && _purchasableOffer != null;
      final manage = subscriptionManagementAction(controller);
      final blockedKey = busy ? null : billing.purchaseBlockedMessageKey;
      // The service refuses an account whose address is not confirmed: the
      // page then says what to do instead of asking to try later.
      final confirmAddress =
          blockedKey == 'billing.purchaseRefused' &&
          controller.mayNeedEmailVerification;
      return Scaffold(
        key: const ValueKey('subscription-paywall-page'),
        appBar: AppBar(title: const FuzeBrand(emblemSize: 28)),
        body: SafeArea(
          child: SingleChildScrollView(
            key: const ValueKey('subscription-selection'),
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
            child: Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: activated ? 560 : 1120),
                child: activated
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: _activation(context),
                      )
                    : PremiumOfferLayout(
                        introduction: PremiumIntroduction(
                          hasTrial: selected != null
                              ? selected.freeTrialDays != null
                              : billing.plans.any(
                                  (plan) => plan.freeTrialDays != null,
                                ),
                          active: hasAccess,
                          showNoAccount:
                              !controller.isSignedIn ||
                              profile?.isGuest == true,
                        ),
                        checkout: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (loadingCatalog)
                              _BillingProgress(
                                label: context.copy('billing.loadingPlans'),
                              )
                            else if (!hasAccess)
                              PremiumPlanChoices(
                                plans: billing.plans,
                                selected: selected,
                                onSelected: busy
                                    ? null
                                    : (plan) {
                                        if (_acting ||
                                            !billing.confirmOffer(plan)) {
                                          return;
                                        }
                                        if (controller.guestMessageKey ==
                                            'billing.offerChanged') {
                                          controller.dismissGuestOutcome();
                                        }
                                        setState(() => _selectedOffer = plan);
                                      },
                              ),
                            if (needsProfile)
                              PaidAccessRefresh(
                                controller: controller,
                                buttonKey: const ValueKey(
                                  'subscription-access-refresh',
                                ),
                                onRefresh: _refreshAccess,
                              ),
                            // Above the messages: the result of a purchase or
                            // of a restore appears next to their buttons.
                            if (!hasAccess && billing.plans.isNotEmpty) ...[
                              const SizedBox(height: 16),
                              _CheckoutDetails(plan: selected),
                            ],
                            SizedBox(key: _resultStart),
                            if (showGuestMessage) ...[
                              const SizedBox(height: 12),
                              _BillingMessage(messageKey: guestMessage),
                            ],
                            if (billing.messageKey != null) ...[
                              // The guest flow may relay the same message.
                              if (billing.messageKey !=
                                      controller.guestMessageKey &&
                                  !(showProgress &&
                                      billing.messageKey == progressKey) &&
                                  !(needsProfile &&
                                      BillingController.endedByAnswer(
                                        billing.messageKey,
                                      )) &&
                                  !(confirmAddress &&
                                      billing.messageKey == blockedKey)) ...[
                                const SizedBox(height: 12),
                                _BillingMessage(
                                  messageKey: billing.messageKey!,
                                ),
                              ],
                            ] else if (billing.playCheckoutBlockedMessageKey
                                case final String blockKey) ...[
                              if (blockKey != controller.guestMessageKey) ...[
                                const SizedBox(height: 12),
                                _BillingMessage(
                                  key: const ValueKey(
                                    'subscription-play-block',
                                  ),
                                  messageKey: blockKey,
                                ),
                              ],
                            ] else if (!loadingCatalog &&
                                !hasAccess &&
                                billing.plans.isEmpty)
                              const _BillingMessage(
                                messageKey: 'billing.unavailable',
                              )
                            else if (blockedKey != null &&
                                !confirmAddress &&
                                blockedKey != controller.guestMessageKey) ...[
                              const SizedBox(height: 12),
                              _BillingMessage(
                                key: const ValueKey('subscription-blocked'),
                                messageKey: blockedKey,
                              ),
                            ],
                            if (controller.guestMessageKey !=
                                    'billing.pending' &&
                                showPendingPayment(
                                  billing,
                                  billing.messageKey,
                                )) ...[
                              const SizedBox(height: 12),
                              const _BillingMessage(
                                key: ValueKey('subscription-unsettled'),
                                messageKey: 'billing.pending',
                              ),
                            ],
                            if (confirmAddress) ...[
                              if (_verificationResent &&
                                  controller.notice != null) ...[
                                const SizedBox(height: 12),
                                NoticeCard.fromController(
                                  controller,
                                  key: const ValueKey(
                                    'subscription-verification-notice',
                                  ),
                                ),
                              ],
                              const SizedBox(height: 12),
                              VerificationBanner(
                                key: const ValueKey(
                                  'subscription-verification',
                                ),
                                controller: controller,
                                onResend: _resendVerification,
                              ),
                            ],
                            if (billing.supportsPlay &&
                                !loadingCatalog &&
                                !hasAccess &&
                                (billing.plans.isEmpty ||
                                    blockedKey != null)) ...[
                              const SizedBox(height: 12),
                              OutlinedButton.icon(
                                key: const ValueKey('subscription-retry-plans'),
                                onPressed: busy ? null : billing.loadPlans,
                                icon: const Icon(Icons.refresh),
                                label: Text(context.copy('action.retry')),
                              ),
                            ],
                            if (showProgress) ...[
                              const SizedBox(height: 16),
                              _BillingProgress(
                                label: context.copy(progressKey),
                              ),
                            ],
                            if (!hasAccess && billing.plans.isNotEmpty) ...[
                              const SizedBox(height: 20),
                              FilledButton(
                                key: const ValueKey('subscription-continue'),
                                onPressed: canPurchase ? _purchase : null,
                                child: Text(
                                  context.copy(
                                    selected?.freeTrialDays != null
                                        ? 'billing.trialStart'
                                        : 'billing.continue',
                                  ),
                                  textAlign: TextAlign.center,
                                ),
                              ),
                            ],
                            if (hasAccess && profile?.canUseVpn == true) ...[
                              const SizedBox(height: 16),
                              FilledButton(
                                key: const ValueKey('subscription-use-vpn'),
                                onPressed: accessBusy ? null : _useVpn,
                                child: Text(
                                  context.copy('guest.useVpn'),
                                  textAlign: TextAlign.center,
                                ),
                              ),
                            ],
                            SizedBox(key: _resultEnd, height: 8),
                            if (billing.supportsPlay)
                              TextButton(
                                key: const ValueKey(
                                  'subscription-selection-restore',
                                ),
                                onPressed:
                                    busy || !controller.canSwitchForRestore
                                    ? null
                                    : _restorePurchases,
                                child: Text(
                                  context.copy('billing.restore'),
                                  textAlign: TextAlign.center,
                                ),
                              ),
                            if (controller.needsGuestChoice ||
                                controller.canRestoreWithFreshGuestCredential ||
                                (controller.guestMessageKey ==
                                        'guest.loginRequired' &&
                                    (!controller.isSignedIn ||
                                        profile?.isGuest == true ||
                                        profile?.profileRedacted == true)) ||
                                (!billing.supportsPlay &&
                                    !controller.isSignedIn))
                              OutlinedButton(
                                key: const ValueKey('subscription-sign-in'),
                                onPressed:
                                    busy || !controller.canSwitchForRestore
                                    ? null
                                    : _signIn,
                                child: Text(
                                  context.copy('action.login'),
                                  textAlign: TextAlign.center,
                                ),
                              ),
                            if (controller.needsGuestChoice)
                              GuestRecoveryChoice(controller: controller),
                            if (manage != null)
                              OutlinedButton(
                                key: const ValueKey(
                                  'subscription-paywall-manage',
                                ),
                                onPressed: busy ? null : manage,
                                child: Text(
                                  context.copy('billing.manage'),
                                  textAlign: TextAlign.center,
                                ),
                              ),
                          ],
                        ),
                      ),
              ),
            ),
          ),
        ),
      );
    },
  );

  List<Widget> _activation(BuildContext context) => [
    const SizedBox(height: 24),
    Center(
      child: Container(
        padding: const EdgeInsets.all(28),
        decoration: const BoxDecoration(
          color: FuzeVpnTheme.signal,
          shape: BoxShape.circle,
        ),
        child: const FuzeEmblem(size: 72, color: FuzeVpnTheme.ink),
      ),
    ),
    const SizedBox(height: 32),
    FuzePageHeader(
      key: const ValueKey('guest-activation'),
      title: context.copy('guest.activationTitle'),
      description: context.copy('guest.activationDescription'),
    ),
    FilledButton(
      key: const ValueKey('guest-activation-use-vpn'),
      onPressed: _useVpn,
      child: Text(context.copy('guest.useVpn'), textAlign: TextAlign.center),
    ),
    if (widget.controller.canSubmitGuestClaim) ...[
      const SizedBox(height: 12),
      OutlinedButton(
        key: const ValueKey('guest-activation-create-account'),
        onPressed: () => Navigator.of(context).push<void>(
          MaterialPageRoute<void>(
            builder: (_) => GuestClaimPage(controller: widget.controller),
          ),
        ),
        child: Text(
          context.copy('action.createMyAccount'),
          textAlign: TextAlign.center,
        ),
      ),
    ],
  ];
}

/// Whether the selection of [offer] must be dropped: Play reported a changed
/// offer, or the loaded catalogue no longer contains it. A catalogue emptied
/// to be read again (the first purchase creates the guest account) withdraws
/// nothing yet.
bool _offerWithdrawn(BillingController billing, PlaySubscriptionPlan? offer) =>
    billing.messageKey == 'billing.offerChanged' ||
    (billing.catalogLoaded && billing.offeredPlan(offer) == null);

bool _managedHere(BillingSubscription? subscription) =>
    subscription?.managedByLocalStore == true;

/// The title already reports the access. Name its provider when known,
/// without translating the external store's name to the local one.
String? _subscriptionManager(
  BuildContext context,
  BillingSubscription? subscription,
) => switch (subscription?.provider) {
  'google_play' => AppLocalizations.of(context).billing_playManaged,
  'paypal' => 'PayPal',
  'app_store' when !PlatformFeatures.isIos => 'App Store',
  'app_store' || 'sumup' => context.copy(_subscriptionManagerKey(subscription)),
  _ => null,
};

String _subscriptionManagerKey(BillingSubscription? subscription) =>
    _managedHere(subscription)
    ? 'billing.playManaged'
    : subscription?.provider == 'sumup'
    ? 'billing.webManaged'
    : 'billing.active';

// A16-01: like the trial date, the financial date follows the real system
// region (en-GB, fr-CA...) and spells out the month to avoid ambiguity.
String _subscriptionDate(BuildContext context, DateTime date) =>
    AppFormats.longDate(context, date.toLocal());

class _CheckoutDetails extends StatelessWidget {
  const _CheckoutDetails({required this.plan});

  final PlaySubscriptionPlan? plan;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (PlatformFeatures.isIos) ...[
        const VpnDisclosureText(key: ValueKey('subscription-vpn-disclosure')),
        const SizedBox(height: 20),
      ],
      PremiumCheckoutSummary(plan: plan),
      const SizedBox(height: 16),
      const PremiumLegalLinks(),
    ],
  );
}

class _BillingMessage extends StatelessWidget {
  const _BillingMessage({super.key, required this.messageKey});
  final String messageKey;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: FuzePanel(
      tone: FuzePanelTone.wash,
      padding: const EdgeInsets.all(14),
      child: Text(
        context.copy(messageKey),
        style: Theme.of(context).textTheme.bodyMedium,
      ),
    ),
  );
}

class _BillingProgress extends StatelessWidget {
  const _BillingProgress({required this.label});
  final String label;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        const SizedBox(
          width: 20,
          height: 20,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
        const SizedBox(width: 12),
        Expanded(child: Text(label)),
      ],
    ),
  );
}
