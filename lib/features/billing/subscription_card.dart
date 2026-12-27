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
import '../../widgets/notice_card.dart';
import '../../widgets/vpn_disclosure_text.dart';
import '../auth/auth_page.dart';
import '../auth/guest_claim_page.dart';
import '../home/home_shell.dart' show VerificationBanner;
import 'premium_offer_widgets.dart';

/// Billing listens to its own state, independently of tunnel traffic updates.
class SubscriptionCard extends StatelessWidget {
  const SubscriptionCard({
    super.key,
    required this.controller,
    this.appController,
  });

  final BillingController controller;
  final VpnAppController? appController;

  /// The VPN right comes from the account profile, not from the subscription:
  /// while it is missing, a refresh of the access reads the profile too.
  Future<void> _refreshAccess() async {
    await controller.refreshSubscription();
    final app = appController;
    if (app?.profile?.canUseVpn == false) await app!.refreshGuestAccount();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: controller,
    builder: (context, _) {
      final subscription = controller.subscription;
      final hasAccess = subscription?.hasAccess ?? false;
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
              ] else if (!hasAccess &&
                  controller.hasUnsettledPurchase) ...<Widget>[
                const SizedBox(height: 16),
                const _BillingMessage(
                  key: ValueKey('subscription-unsettled'),
                  messageKey: 'billing.pending',
                ),
              ] else if (controller.otherPaymentDue) ...<Widget>[
                const SizedBox(height: 16),
                const _BillingMessage(
                  key: ValueKey('subscription-payment-due'),
                  messageKey: 'billing.otherPaymentDue',
                ),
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
                      : () => appController == null
                            ? _showSubscriptionSelection(context, controller)
                            : Navigator.of(context).push<void>(
                                MaterialPageRoute<void>(
                                  builder: (_) => SubscriptionPaywallPage(
                                    controller: appController!,
                                  ),
                                ),
                              ),
                  icon: const Icon(Icons.workspace_premium_outlined),
                  label: Text(
                    context.copy('billing.subscribe'),
                    textAlign: TextAlign.center,
                  ),
                )
              else if (controller.canManagePlaySubscription)
                FilledButton.icon(
                  key: const ValueKey('subscription-manage'),
                  onPressed: controller.isBusy
                      ? null
                      : controller.openManagement,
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
                  if (controller.supportsPlay)
                    TextButton(
                      key: const ValueKey('subscription-restore'),
                      onPressed: controller.isBusy
                          ? null
                          : () => controller.restorePurchases(
                              userInitiated: true,
                            ),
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
                    onPressed: controller.canRefreshSubscription
                        ? _refreshAccess
                        : null,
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
  const SubscriptionPaywallPage({super.key, required this.controller});
  final VpnAppController controller;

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
    if (!mounted || _catalogRequested) return;
    final billing = widget.controller.billing;
    if (billing.isBusy) return;
    _catalogAccount = billing.accountRevision;
    setState(() => _catalogRequested = true);
    unawaited(billing.loadPlans());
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
    final billing = widget.controller.billing;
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

  Future<void> _purchase(PlaySubscriptionPlan plan) async {
    setState(() {
      _purchaseRequested = true;
      _purchaseSucceeded = false;
    });
    await _act(() async {
      if (!widget.controller.isSignedIn ||
          widget.controller.profile?.isGuest == true) {
        await widget.controller.beginGuestPurchase(plan);
      } else {
        await widget.controller.billing.purchase(plan);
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
      if (owed && account == billing.accountRevision) {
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
    if (controller.canShowHome) {
      controller.dismissGuestOutcome();
      await _act(
        () => controller.billing.restorePurchases(userInitiated: true),
      );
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
    final billing = controller.billing;
    _purchaseSucceeded |= billing.messageKey == 'billing.success';
    // A new failure says so again.
    if (BillingController.endedByAnswer(billing.messageKey)) {
      billing.messageKey = null;
    }
    if (BillingController.endedByAnswer(controller.guestMessageKey)) {
      controller.dismissGuestOutcome();
    }
    await controller.refreshGuestAccount();
    if (controller.profile?.canUseVpn == false) {
      await billing.refreshSubscription();
    }
  }

  Future<void> _resendVerification() async {
    final controller = widget.controller;
    await controller.resendVerification();
    if (!mounted) return;
    setState(() => _verificationResent = true);
    await _showResult();
  }

  void _signIn() => Navigator.of(context).push<void>(
    MaterialPageRoute<void>(
      builder: (_) =>
          AuthenticationPage(controller: widget.controller, loginOnly: true),
    ),
  );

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
      final loadingCatalog = !_catalogRequested || billing.isLoadingCatalog;
      final busy =
          loadingCatalog || controller.isGuestActionBusy || billing.isBusy;
      // An external transaction can already grant access before the open
      // sheet returns. The server check and the VPN remain usable meanwhile.
      final accessBusy =
          loadingCatalog ||
          controller.isGuestActionBusy ||
          !billing.canRefreshSubscription;
      final selected = _offeredPlan(billing, _selectedOffer);
      final canPurchase =
          !busy &&
          !hasAccess &&
          selected != null &&
          (!controller.isSignedIn || billing.purchaseAllowed);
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
                                    : (plan) =>
                                          setState(() => _selectedOffer = plan),
                              ),
                            if (hasAccess && profile?.canUseVpn != true) ...[
                              _BillingMessage(
                                messageKey: 'billing.checkingAccess',
                              ),
                              const SizedBox(height: 12),
                              OutlinedButton.icon(
                                key: const ValueKey(
                                  'subscription-access-refresh',
                                ),
                                onPressed: accessBusy ? null : _refreshAccess,
                                icon: const Icon(Icons.refresh),
                                label: Text(context.copy('billing.refresh')),
                              ),
                            ],
                            // Above the messages: the result of a purchase or
                            // of a restore appears next to their buttons.
                            if (!hasAccess && billing.plans.isNotEmpty) ...[
                              const SizedBox(height: 16),
                              _CheckoutDetails(plan: selected),
                            ],
                            SizedBox(key: _resultStart),
                            if (controller.guestMessageKey != null) ...[
                              const SizedBox(height: 12),
                              _BillingMessage(
                                messageKey: controller.guestMessageKey!,
                              ),
                            ],
                            if (billing.messageKey != null) ...[
                              // The guest flow may relay the same message.
                              if (billing.messageKey !=
                                      controller.guestMessageKey &&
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
                            // Why Continue stays disabled, unless the guest
                            // flow already relays it.
                            else if (!hasAccess &&
                                billing.hasUnsettledPurchase &&
                                controller.guestMessageKey !=
                                    'billing.pending') ...[
                              const SizedBox(height: 12),
                              const _BillingMessage(
                                key: ValueKey('subscription-unsettled'),
                                messageKey: 'billing.pending',
                              ),
                            ] else if (blockedKey != null &&
                                !confirmAddress &&
                                blockedKey != controller.guestMessageKey) ...[
                              const SizedBox(height: 12),
                              _BillingMessage(
                                key: const ValueKey('subscription-blocked'),
                                messageKey: blockedKey,
                              ),
                            ],
                            if (confirmAddress) ...[
                              if (_verificationResent &&
                                  controller.notice != null) ...[
                                const SizedBox(height: 12),
                                NoticeCard(
                                  key: const ValueKey(
                                    'subscription-verification-notice',
                                  ),
                                  notice: controller.notice,
                                  onDismiss: controller.clearNotice,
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
                            if (accessBusy && !loadingCatalog) ...[
                              const SizedBox(height: 16),
                              _BillingProgress(
                                label: context.copy(
                                  billing.isRestoring
                                      ? 'billing.restoring'
                                      : 'billing.verifying',
                                ),
                              ),
                            ],
                            if (!hasAccess && billing.plans.isNotEmpty) ...[
                              const SizedBox(height: 20),
                              FilledButton(
                                key: const ValueKey('subscription-continue'),
                                onPressed: canPurchase
                                    ? () => _purchase(selected)
                                    : null,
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
                                onPressed: accessBusy
                                    ? null
                                    : () => Navigator.of(
                                        context,
                                      ).popUntil((route) => route.isFirst),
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
                                onPressed: busy ? null : _restorePurchases,
                                child: Text(
                                  context.copy('billing.restore'),
                                  textAlign: TextAlign.center,
                                ),
                              ),
                            if (controller.guestMessageKey ==
                                    'guest.loginRequired' ||
                                (!billing.supportsPlay &&
                                    !controller.isSignedIn))
                              OutlinedButton(
                                key: const ValueKey('subscription-sign-in'),
                                onPressed: busy ? null : _signIn,
                                child: Text(
                                  context.copy('action.login'),
                                  textAlign: TextAlign.center,
                                ),
                              ),
                            if (billing.supportsPlay &&
                                ((hasAccess &&
                                        _managedHere(billing.subscription)) ||
                                    billing.playCheckoutBlocked ||
                                    controller.canManageUnlinkedGuestReceipt))
                              OutlinedButton(
                                key: const ValueKey(
                                  'subscription-paywall-manage',
                                ),
                                onPressed: busy
                                    ? null
                                    : controller.canManageUnlinkedGuestReceipt
                                    ? controller
                                          .openUnlinkedGuestReceiptManagement
                                    : billing.openManagement,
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
      onPressed: () => Navigator.of(context).popUntil((route) => route.isFirst),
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

// The paywall page and the selection sheet keep the selected offer the same
// way: these two rules are shared, the rest of each screen is its own.

/// The catalogue's current plan for the selected [offer], or null when it is
/// not sold any more.
PlaySubscriptionPlan? _offeredPlan(
  BillingController billing,
  PlaySubscriptionPlan? offer,
) => billing.plans.where((plan) => offer?.sameOffer(plan) == true).firstOrNull;

/// Whether the selection of [offer] must be dropped: Play reported a changed
/// offer, or the loaded catalogue no longer contains it. A catalogue emptied
/// to be read again (the first purchase creates the guest account) withdraws
/// nothing yet.
bool _offerWithdrawn(BillingController billing, PlaySubscriptionPlan? offer) =>
    billing.messageKey == 'billing.offerChanged' ||
    (billing.catalogLoaded &&
        !billing.plans.any((plan) => offer?.sameOffer(plan) == true));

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

Future<void> _showSubscriptionSelection(
  BuildContext context,
  BillingController controller,
) async {
  controller.syncAccount();
  final revision = controller.accountRevision;
  unawaited(controller.loadPlans());
  final content = _SubscriptionSelection(
    controller: controller,
    accountRevision: revision,
  );
  if (MediaQuery.sizeOf(context).width >= 600) {
    await showDialog<void>(
      context: context,
      builder: (context) => Dialog(
        clipBehavior: Clip.antiAlias,
        insetPadding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 560,
            maxHeight: MediaQuery.sizeOf(context).height * .88,
          ),
          child: content,
        ),
      ),
    );
  } else {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) => ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * .9,
        ),
        child: content,
      ),
    );
  }
}

class _SubscriptionSelection extends StatefulWidget {
  const _SubscriptionSelection({
    required this.controller,
    required this.accountRevision,
  });

  final BillingController controller;
  final int accountRevision;

  @override
  State<_SubscriptionSelection> createState() => _SubscriptionSelectionState();
}

class _SubscriptionSelectionState extends State<_SubscriptionSelection> {
  PlaySubscriptionPlan? _selectedOffer;
  bool _closing = false;

  bool get _currentAccount =>
      widget.accountRevision == widget.controller.accountRevision;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onBillingChanged);
  }

  void _onBillingChanged() {
    if (_offerWithdrawn(widget.controller, _selectedOffer)) {
      _selectedOffer = null;
    }
    if (_currentAccount || _closing || !mounted) return;
    _closing = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final route = ModalRoute.of(context);
      if (route != null && route.isActive) {
        Navigator.of(context).removeRoute(route);
      }
    });
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onBillingChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.controller,
    builder: (context, _) {
      final controller = widget.controller;
      final hasAccess = controller.subscription?.hasAccess ?? false;
      final plans = controller.plans;
      final selected = _offeredPlan(controller, _selectedOffer);
      final canPurchase =
          _currentAccount &&
          controller.purchaseAllowed &&
          !controller.isBusy &&
          !hasAccess &&
          selected != null;
      return SafeArea(
        top: false,
        child: SingleChildScrollView(
          key: const ValueKey('subscription-selection'),
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Expanded(
                    child: Text(
                      context.copy('billing.title'),
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                  ),
                  IconButton(
                    tooltip: context.copy('action.cancel'),
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              PremiumIntroduction(
                hasTrial: selected != null
                    ? selected.freeTrialDays != null
                    : plans.any((plan) => plan.freeTrialDays != null),
                active: hasAccess,
                compact: true,
              ),
              const SizedBox(height: 20),
              if (controller.isLoadingCatalog)
                _BillingProgress(label: context.copy('billing.loadingPlans'))
              else if (hasAccess)
                _BillingMessage(
                  messageKey: _subscriptionManagerKey(controller.subscription),
                )
              else if (plans.isEmpty && controller.messageKey == null)
                _BillingMessage(
                  messageKey:
                      controller.playCheckoutBlockedMessageKey ??
                      (controller.purchaseAllowed
                          ? 'billing.unavailable'
                          : 'billing.comingSoon'),
                )
              else
                PremiumPlanChoices(
                  plans: plans,
                  selected: selected,
                  onSelected: controller.isBusy || !_currentAccount
                      ? null
                      : (plan) => setState(() => _selectedOffer = plan),
                ),
              if (!hasAccess && plans.isNotEmpty) ...<Widget>[
                const SizedBox(height: 12),
                _CheckoutDetails(plan: selected),
              ],
              if (!hasAccess &&
                  !controller.isLoadingCatalog &&
                  plans.isNotEmpty &&
                  !controller.purchaseAllowed &&
                  controller.messageKey == null) ...<Widget>[
                const SizedBox(height: 8),
                _BillingMessage(
                  messageKey:
                      controller.playCheckoutBlockedMessageKey ??
                      (controller.hasUnsettledPurchase
                          ? 'billing.pending'
                          : 'billing.comingSoon'),
                ),
              ],
              if (controller.messageKey != null) ...<Widget>[
                const SizedBox(height: 8),
                _BillingMessage(messageKey: controller.messageKey!),
              ],
              if (!controller.isLoadingCatalog &&
                  !hasAccess &&
                  plans.isEmpty &&
                  (controller.catalogLoaded || controller.messageKey != null))
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: OutlinedButton.icon(
                    key: const ValueKey('subscription-retry-plans'),
                    onPressed: controller.isBusy || !_currentAccount
                        ? null
                        : controller.loadPlans,
                    icon: const Icon(Icons.refresh),
                    label: Text(context.copy('action.retry')),
                  ),
                ),
              if (controller.isBusy &&
                  !controller.isLoadingCatalog) ...<Widget>[
                const SizedBox(height: 16),
                _BillingProgress(
                  label: context.copy(
                    controller.isRestoring
                        ? 'billing.restoring'
                        : controller.isCheckingAccess
                        ? 'billing.checkingAccess'
                        : 'billing.verifying',
                  ),
                ),
              ],
              if (!hasAccess && plans.isNotEmpty) ...<Widget>[
                const SizedBox(height: 20),
                FilledButton(
                  key: const ValueKey('subscription-continue'),
                  onPressed: canPurchase
                      ? () {
                          if (_currentAccount) controller.purchase(selected);
                        }
                      : null,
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
              const SizedBox(height: 8),
              TextButton(
                key: const ValueKey('subscription-selection-restore'),
                onPressed: controller.isBusy || !_currentAccount
                    ? null
                    : () => controller.restorePurchases(userInitiated: true),
                child: Text(
                  context.copy('billing.restore'),
                  textAlign: TextAlign.center,
                ),
              ),
              if ((hasAccess && _managedHere(controller.subscription)) ||
                  controller.playCheckoutBlocked)
                OutlinedButton(
                  key: const ValueKey('subscription-selection-manage'),
                  onPressed: controller.isBusy || !_currentAccount
                      ? null
                      : controller.openManagement,
                  child: Text(
                    context.copy('billing.manage'),
                    textAlign: TextAlign.center,
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );
}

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
