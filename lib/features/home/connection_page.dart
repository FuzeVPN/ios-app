part of 'home_shell.dart';

class ConnectionPage extends StatelessWidget {
  const ConnectionPage({
    super.key,
    required this.controller,
    required this.onBrowseLocations,
    this.scrollController,
  });

  final VpnAppController controller;
  final VoidCallback onBrowseLocations;
  final ScrollController? scrollController;

  @override
  Widget build(BuildContext context) {
    final bool compact = _compactConnectionLayout(context);
    final protocolFailure =
        controller.notice?.messageKey == 'notice.preferenceSave.message' &&
        controller.notice?.arguments['preference'] == 'protocol';
    final notice = _ConnectionNotice(
      controller: controller,
      onBrowseLocations: onBrowseLocations,
    );
    return _PageBody(
      controller: scrollController,
      feedback: protocolFailure ? notice : null,
      children: <Widget>[
        FuzePageHeader(
          title: context.copy('connection.title'),
          description: compact ? null : context.copy('connection.subtitle'),
          compact: compact,
        ),
        // One item of this lazy list: a refusal is always laid out, and shown,
        // when the button above it is.
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            TunnelHero(
              controller: controller,
              onBrowseLocations: onBrowseLocations,
            ),
            const SizedBox(height: 20),
            _RevealOnChange(
              value: protocolFailure ? null : controller.notice,
              child: protocolFailure ? const SizedBox.shrink() : notice,
            ),
          ],
        ),
        if (controller.notice != null && !protocolFailure)
          const SizedBox(height: 12),
        if (controller.mayNeedEmailVerification) ...<Widget>[
          if (controller.profile?.hasSessionCapabilities == true &&
              controller.profile?.canUseVpn == true &&
              controller.profile?.canManageAccount == true &&
              controller.profile?.isGuest == false)
            FuzePanel(
              tone: FuzePanelTone.wash,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(context.copy('guest.verifyEmailReminder')),
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: controller.isResendingVerification
                        ? null
                        : controller.resendVerification,
                    child: Text(context.copy('verification.resend')),
                  ),
                ],
              ),
            )
          else
            VerificationBanner(controller: controller),
          const SizedBox(height: 12),
        ],
        if (controller.showsLocationChangeProgress) ...<Widget>[
          LocationMigrationBanner(controller: controller),
          const SizedBox(height: 12),
        ],
        if (controller.isConnected) ...<Widget>[
          TunnelMetricsCard(controller: controller),
          const SizedBox(height: 12),
        ],
        ProtocolOptions(
          controller: controller,
          showAlternatives:
              _manualSelectionUnavailable(controller) ||
              (controller.tunnelState.phase == VpnRuntimePhase.error &&
                  (controller.selectedProtocol == VpnProtocol.amneziaWg ||
                      controller.protocolPreference ==
                          ProtocolPreference.stealth)),
        ),
        const SizedBox(height: 12),
        const TunnelTrustNote(),
      ],
    );
  }
}

/// The shared notice with what can be done about it from here.
class _ConnectionNotice extends StatelessWidget {
  const _ConnectionNotice({
    required this.controller,
    required this.onBrowseLocations,
  });

  final VpnAppController controller;
  final VoidCallback onBrowseLocations;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: <Widget>[
      NoticeCard(
        key: const ValueKey('connection-error-notice'),
        notice: controller.notice,
        onDismiss: controller.clearNotice,
      ),
      if (controller.notice?.titleKey == 'notice.api.title' &&
          const {
            'server_full',
            'capacity_unavailable',
            'target_unavailable',
            'invalid_location',
            'amneziawg_version_unsupported',
            'ipv6_unavailable',
          }.contains(controller.notice?.arguments['code'])) ...<Widget>[
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              key: const ValueKey('connection-error-refresh-locations'),
              onPressed: controller.isLoadingLocations
                  ? null
                  : () => controller.refreshLocations(),
              icon: const Icon(Icons.refresh),
              label: Text(context.copy('action.refresh')),
            ),
            TextButton.icon(
              key: const ValueKey('connection-error-choose-location'),
              onPressed: onBrowseLocations,
              icon: const Icon(Icons.location_on_outlined),
              label: Text(context.copy('connection.changeLocation')),
            ),
          ],
        ),
      ],
      // Its reminder may be further down, out of sight.
      if (controller.notice?.titleKey == 'notice.api.title' &&
          controller.notice?.arguments['code'] ==
              'email_verification_required') ...<Widget>[
        const SizedBox(height: 8),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            key: const ValueKey('connection-error-resend-verification'),
            onPressed: controller.isResendingVerification
                ? null
                : controller.resendVerification,
            icon: const Icon(Icons.send_outlined),
            label: Text(context.copy('verification.resend')),
          ),
        ),
      ],
      // The offer, where this account can buy it.
      if (controller.notice?.messageKey == 'guest.premiumRequired' &&
          controller.billing.subscription?.hasAccess != true &&
          controller.billing.supportsPlay &&
          !controller.billing.playCheckoutBlocked) ...<Widget>[
        const SizedBox(height: 8),
        FilledButton.icon(
          key: const ValueKey('connection-error-subscribe'),
          onPressed: () => _openOffer(context, controller),
          icon: const Icon(Icons.workspace_premium_outlined),
          label: WholeWords(
            child: Text(
              context.copy('billing.subscribe'),
              textAlign: TextAlign.center,
            ),
          ),
        ),
      ],
      // What the API refuses a guest's device, an account gets past.
      if (const {
            'guest.deviceLimit',
            'guest.deviceRemoved',
          }.contains(controller.notice?.messageKey) &&
          controller.canSubmitGuestClaim) ...<Widget>[
        const SizedBox(height: 8),
        FilledButton.icon(
          key: const ValueKey('connection-error-create-account'),
          onPressed: controller.isGuestActionBusy
              ? null
              : () => _openGuestClaim(Navigator.of(context), controller),
          icon: const Icon(Icons.person_add_alt_1_outlined),
          label: WholeWords(
            child: Text(
              context.copy('action.createMyAccount'),
              textAlign: TextAlign.center,
            ),
          ),
        ),
      ],
      // Another app's VPN kept Android from granting the permission: its
      // permanent VPN setting is in Android's VPN settings.
      if (controller.notice?.titleKey == 'notice.controller.title' &&
          controller.notice?.arguments['code'] == 'vpn_permission_other_vpn' &&
          controller.supportsSystemProtectionSettings &&
          !DeviceProfile.of(context).television) ...<Widget>[
        const SizedBox(height: 8),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            key: const ValueKey('connection-error-open-vpn-settings'),
            onPressed: controller.openSystemVpnSettings,
            icon: const Icon(Icons.open_in_new),
            label: Text(context.copy('protection.openSettings')),
          ),
        ),
      ],
      // Stealth needs a newer app: its Google Play page.
      if (controller.notice?.titleKey == 'notice.controller.title' &&
          controller.notice?.arguments['code'] ==
              'stealth_update_required') ...<Widget>[
        const SizedBox(height: 8),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            key: const ValueKey('connection-error-update-app'),
            onPressed: () => _openAppUpdate(context),
            icon: const Icon(Icons.open_in_new),
            label: Text(context.copy('action.update')),
          ),
        ),
      ],
    ],
  );
}

Future<void> _openOffer(
  BuildContext context,
  VpnAppController controller,
) async {
  final AppNotice? refusal = controller.notice;
  await Navigator.of(context).push<void>(
    MaterialPageRoute<void>(
      builder: (_) => SubscriptionPaywallPage(controller: controller),
    ),
  );
  if (controller.profile?.canUseVpn == true) controller.retireNotice(refusal);
}

// Keep the connection and stop controls in the first viewport of short phones.
// Large accessibility text retains its full scale and a scrollable composition.
bool _compactConnectionLayout(BuildContext context) =>
    MediaQuery.sizeOf(context).height <= 700 &&
    MediaQuery.textScalerOf(context).scale(14) <= 18.2;
