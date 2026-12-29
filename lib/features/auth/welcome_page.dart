import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../app_controller.dart';
import '../../app_theme.dart';
import '../../core/device_profile.dart';
import '../../core/platform_features.dart';
import '../../google_auth_controller.dart';
import '../../l10n/app_copy.dart';
import '../../widgets/account_deletion_dialog.dart';
import '../../widgets/fuze_brand.dart';
import '../../widgets/fuze_design.dart';
import '../../widgets/guest_recovery_choice.dart';
import '../../widgets/language_settings.dart';
import '../../widgets/notice_card.dart';
import '../../widgets/onboarding.dart';
import '../../widgets/whole_words.dart';
import '../billing/subscription_card.dart';
import 'auth_page.dart';
import 'google_auth_page.dart';

/// The three entry points share the same honest, account-optional welcome.
class WelcomePage extends StatelessWidget {
  const WelcomePage({super.key, required this.controller});

  final VpnAppController controller;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: Listenable.merge([controller, controller.googleAuth]),
    builder: (context, _) => Scaffold(
      key: const ValueKey('welcome-page'),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final largeText = MediaQuery.textScalerOf(context).scale(1) > 1.3;
            final wide = constraints.maxWidth >= 840 && !largeText;
            final short = constraints.maxHeight < 700 || largeText;
            final maximumWidth = wide
                ? 1120.0
                : largeText
                ? 560.0
                : 520.0;
            return Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: maximumWidth),
                child: CustomScrollView(
                  key: const ValueKey('welcome-scroll'),
                  slivers: [
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(24, 20, 24, 0),
                      sliver: SliverToBoxAdapter(
                        child: Wrap(
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 20,
                          runSpacing: 12,
                          children: [
                            const FuzeBrand(emblemSize: 32),
                            LanguageSettings(
                              key: const ValueKey('welcome-language-settings'),
                              locale: controller.locale,
                              onChanged: controller.setLocale,
                              compact: true,
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (controller.notice != null)
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(24, 20, 24, 0),
                        sliver: SliverToBoxAdapter(
                          child: NoticeCard.fromController(controller),
                        ),
                      ),
                    // A VPN host native code keeps without a tunnel of this
                    // app, also with no account signed in (Android's start of
                    // its permanent VPN after a reboot): its stop, as on the
                    // home and the restoration page, decided by native code.
                    if (controller.canStopHostWithoutTunnel)
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
                        sliver: SliverToBoxAdapter(
                          child: OutlinedButton.icon(
                            key: const ValueKey(
                              'welcome-host-without-tunnel-disconnect',
                            ),
                            onPressed: controller.requestUserDisconnect,
                            icon: const Icon(Icons.link_off),
                            label: Text(
                              context.copy('connection.disconnect'),
                              textAlign: TextAlign.center,
                            ),
                          ),
                        ),
                      ),
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(24, short ? 24 : 40, 24, 20),
                      sliver: SliverFillRemaining(
                        hasScrollBody: false,
                        child: wide
                            ? Row(
                                children: [
                                  const Expanded(
                                    child: FuzeWelcomeArtwork(size: 360),
                                  ),
                                  const SizedBox(width: 64),
                                  Expanded(
                                    child: _content(context, wide: true),
                                  ),
                                ],
                              )
                            : Column(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  _introduction(context, short: short),
                                  const SizedBox(height: 28),
                                  _actions(context),
                                ],
                              ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    ),
  );

  Widget _content(BuildContext context, {required bool wide}) => Column(
    mainAxisAlignment: MainAxisAlignment.center,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _heading(context, wide: wide),
      const SizedBox(height: 20),
      _description(context, wide: wide),
      const SizedBox(height: 40),
      _actions(context),
    ],
  );

  Widget _heading(BuildContext context, {bool wide = false}) => Semantics(
    header: true,
    child: WholeWords(
      child: Text(
        context.copy('welcome.title'),
        textAlign: wide ? TextAlign.start : TextAlign.center,
        style: Theme.of(context).textTheme.headlineLarge?.copyWith(
          fontSize: wide ? 40 : 32,
          height: 1.15,
        ),
      ),
    ),
  );

  Widget _description(BuildContext context, {bool wide = false}) => Text(
    context.copy(
      DeviceProfile.of(context).amazon ||
              (PlatformFeatures.isIos && !controller.billing.supportsPlay)
          ? 'billing.otherStore'
          : 'welcome.description',
    ),
    textAlign: wide ? TextAlign.start : TextAlign.center,
    style: Theme.of(context).textTheme.bodyLarge?.copyWith(
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    ),
  );

  Widget _introduction(BuildContext context, {required bool short}) => Column(
    children: [
      _heading(context),
      SizedBox(height: short ? 16 : 28),
      FuzeWelcomeArtwork(size: short ? 160 : 240),
      SizedBox(height: short ? 16 : 28),
      _description(context),
    ],
  );

  // Billing notifies on its own, apart from the controller.
  Widget _actions(BuildContext context) => AnimatedBuilder(
    animation: controller.billing,
    builder: (context, _) => _actionList(context),
  );

  Widget _actionList(BuildContext context) {
    final google = controller.appleAuth?.hasPendingIntent == true
        ? controller.appleAuth!
        : controller.googleAuth;
    final storeAvailable =
        !PlatformFeatures.isIos || controller.billing.supportsPlay;
    final billing = controller.billing;
    final guestBusy = controller.isGuestActionBusy;
    final busy = guestBusy || google.hasPendingIntent;
    final choosing = controller.needsGuestChoice;
    final freshRestore = controller.canRestoreWithFreshGuestCredential;
    final DeviceProfile device = DeviceProfile.of(context);
    final restoreFailed = const {
      'billing.restoreEmpty',
      'billing.restoreError',
      'guest.restoreError',
    }.contains(controller.guestMessageKey);
    // A guest who paid here, or asked for an approval, must not read an
    // invitation to subscribe instead.
    final manage = subscriptionManagementAction(controller);
    final receiptMessage = switch (billing.messageKey) {
      'billing.appleAccountMismatch' => billing.messageKey,
      'billing.managementError' when manage != null => billing.messageKey,
      'billing.verificationError' when billing.returnedVerificationError =>
        billing.messageKey,
      _ => billing.playCheckoutBlockedMessageKey,
    };
    final messageKey = controller.guestMessageKey ?? receiptMessage;
    final needsProfile =
        billing.subscription?.hasAccess == true &&
        controller.profile?.isGuest == true &&
        controller.profile?.canUseVpn == false;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (google.hasPendingIntent) ...[
          FuzePanel(
            key: const ValueKey('welcome-google-recovery'),
            tone: FuzePanelTone.wash,
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Semantics(
                  liveRegion: true,
                  child: Text(
                    context
                        .copy(
                          google.recoveryMessage ?? 'google.uncertain',
                          arguments: google.state.messageArguments,
                        )
                        .replaceAll(
                          'Google',
                          google.isApple ? 'Apple' : 'Google',
                        ),
                  ),
                ),
                if (google.canResume) ...[
                  const SizedBox(height: 16),
                  FilledButton(
                    key: const ValueKey('welcome-google-resume'),
                    onPressed: google.isBusy
                        ? null
                        : () => openGoogleAuthentication(
                            context,
                            controller,
                            GoogleAuthPurpose.authenticate,
                            apple: google.isApple,
                          ),
                    child: Text(
                      context.copy('google.resume'),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ],
                const SizedBox(height: 4),
                TextButton(
                  key: const ValueKey('welcome-google-cancel'),
                  onPressed: google.isBusy ? null : google.cancel,
                  child: Text(
                    context.copy('action.cancel'),
                    textAlign: TextAlign.center,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
        ],
        if (messageKey != null &&
            !(guestBusy && messageKey == 'billing.verifying')) ...[
          GuestActionMessage(messageKey: messageKey),
          const SizedBox(height: 16),
        ],
        if (showPendingPayment(billing, messageKey)) ...[
          const GuestActionMessage(messageKey: 'billing.pending'),
          const SizedBox(height: 16),
        ],
        if (needsProfile) ...[
          if (messageKey != 'billing.active' &&
              messageKey != 'billing.success') ...[
            const GuestActionMessage(messageKey: 'billing.active'),
            const SizedBox(height: 12),
          ],
          PaidAccessRefresh(
            controller: controller,
            buttonKey: const ValueKey('welcome-access-refresh'),
            onRefresh: busy ? null : controller.refreshPaidAccess,
          ),
          const SizedBox(height: 16),
        ],
        if (manage != null) ...[
          OutlinedButton(
            key: const ValueKey('welcome-manage-subscription'),
            onPressed: busy || billing.isBusy ? null : manage,
            child: Text(
              context.copy('billing.manage'),
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(height: 12),
        ],
        if (storeAvailable && !device.amazon && !choosing && !freshRestore) ...[
          FilledButton(
            key: const ValueKey('welcome-start'),
            autofocus: device.television,
            onPressed: busy
                ? null
                : () async {
                    await Navigator.of(context).push<void>(
                      MaterialPageRoute<void>(
                        builder: (_) =>
                            SubscriptionPaywallPage(controller: controller),
                      ),
                    );
                    if (context.mounted) billing.returnFromOffers();
                  },
            child: Text(
              context.copy('welcome.start'),
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(height: 12),
        ],
        OutlinedButton(
          key: const ValueKey('welcome-sign-in'),
          autofocus: device.television && device.amazon,
          onPressed: busy || !controller.canSwitchForRestore
              ? null
              : () => openFuzeSignIn(context, controller),
          child: Text(
            context.copy('action.login'),
            textAlign: TextAlign.center,
          ),
        ),
        if (choosing)
          GuestRecoveryChoice(controller: controller)
        else if (storeAvailable && !device.amazon) ...[
          const SizedBox(height: 4),
          TextButton(
            key: const ValueKey('welcome-restore'),
            // A restoration cannot start while billing works, for example on
            // the plans of a page just left.
            onPressed: busy || billing.isBusy || !controller.canSwitchForRestore
                ? null
                : freshRestore
                ? controller.restoreWithFreshGuestCredential
                : controller.restoreGuestPurchases,
            child: Text(
              context.copy(
                guestBusy && !needsProfile
                    ? 'billing.restoring'
                    : billing.isBusy && !billing.isManaging && !needsProfile
                    ? 'billing.verifying'
                    : restoreFailed
                    ? 'action.retry'
                    : freshRestore
                    ? 'billing.restore'
                    : 'welcome.alreadyPurchased',
              ),
              textAlign: TextAlign.center,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            context.copy('welcome.noAccountRequired'),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ],
        const SizedBox(height: 4),
        const OnboardingLegalLinks(showAcceptance: false, centered: true),
        if (controller.canRequestAccountDeletion)
          TextButton(
            key: const ValueKey('delete-account'),
            onPressed: busy || controller.deletingAccount
                ? null
                : () => showAccountDeletionRequest(context, controller),
            child: Text(context.copy('settings.deleteAccount')),
          ),
      ],
    );
  }
}

/// A decorative tunnel diagram built from the existing Fuze shield emblem.
class FuzeWelcomeArtwork extends StatelessWidget {
  const FuzeWelcomeArtwork({super.key, this.size = 240});
  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: SizedBox(
      width: size,
      height: size * .9,
      child: CustomPaint(
        painter: _WelcomeTunnelPainter(
          outline: Theme.of(context).colorScheme.outlineVariant,
          surface: Theme.of(context).colorScheme.surfaceContainer,
        ),
        child: Center(
          child: Container(
            width: size * .59,
            height: size * .59,
            alignment: Alignment.center,
            decoration: const BoxDecoration(
              color: FuzeVpnTheme.signal,
              shape: BoxShape.circle,
            ),
            child: FuzeEmblem(size: size * .36, color: FuzeVpnTheme.ink),
          ),
        ),
      ),
    ),
  );
}

class _WelcomeTunnelPainter extends CustomPainter {
  const _WelcomeTunnelPainter({required this.outline, required this.surface});
  final Color outline, surface;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    canvas.drawCircle(center, size.width * .43, Paint()..color = surface);
    final pathPaint = Paint()
      ..color = outline
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    for (final direction in [-1.0, 1.0]) {
      final path = Path()
        ..moveTo(
          center.dx + direction * size.width * .19,
          center.dy - size.height * .28,
        )
        ..cubicTo(
          center.dx + direction * size.width * .54,
          center.dy - size.height * .28,
          center.dx + direction * size.width * .54,
          center.dy + size.height * .28,
          center.dx + direction * size.width * .19,
          center.dy + size.height * .28,
        );
      canvas.drawPath(path, pathPaint);
    }
    for (final angle in [
      -math.pi * .78,
      -math.pi * .12,
      math.pi * .23,
      math.pi * .9,
    ]) {
      final node =
          center +
          Offset(math.cos(angle), math.sin(angle)) * (size.width * .39);
      canvas.drawCircle(
        node,
        size.width * .025,
        Paint()..color = FuzeVpnTheme.signal,
      );
      canvas.drawCircle(node, size.width * .025, pathPaint);
    }
  }

  @override
  bool shouldRepaint(_WelcomeTunnelPainter oldDelegate) =>
      oldDelegate.outline != outline || oldDelegate.surface != surface;
}
