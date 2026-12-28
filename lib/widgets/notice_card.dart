import 'package:flutter/material.dart';

import '../app_controller.dart';
import '../app_theme.dart';
import '../core/device_profile.dart';
import '../l10n/app_copy.dart';
import 'copy_outcome.dart';

class NoticeCard extends StatelessWidget {
  const NoticeCard({
    super.key,
    required this.notice,
    required this.onDismiss,
    this.textAnchor,
  });

  /// A second tap can reach the same button before its replacement is
  /// painted. Only retire the notice that supplied this button.
  factory NoticeCard.fromController(
    VpnAppController controller, {
    Key? key,
    Key? textAnchor,
  }) {
    final shown = controller.notice;
    return NoticeCard(
      key: key,
      textAnchor: textAnchor,
      notice: shown,
      onDismiss: () => controller.retireNotice(shown),
    );
  }

  final AppNotice? notice;
  final VoidCallback onDismiss;
  final Key? textAnchor;

  @override
  Widget build(BuildContext context) {
    final AppNotice? current = notice;
    if (current == null) return const SizedBox.shrink();
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final bool confirmation =
        const {
          'account.deletionAccepted',
          'guest.claimSuccess',
          'verification.requestReceived',
        }.contains(current.messageKey) ||
        current.titleKey == 'notice.controller.title' &&
            current.messageKey == 'notice.controller.message' &&
            const {
              'password_reset_sent',
              'verification_email_sent',
              'device_revoked',
            }.contains(current.arguments['code']);
    final bool information =
        current.titleKey == 'notice.controller.title' &&
        const {
          'location_migration_pending',
          'location_migration_slow',
        }.contains(current.arguments['code']);
    final Color foreground = confirmation
        ? scheme.onSecondaryContainer
        : information
        ? scheme.onSurface
        : scheme.onErrorContainer;
    if (current.messageKey == 'network.ipv4Fallback') {
      return Row(
        children: [
          const Icon(Icons.info_outline, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Semantics(
              container: true,
              liveRegion: true,
              child: Text(
                context.copy(current.messageKey),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ),
          IconButton(
            onPressed: onDismiss,
            icon: const Icon(Icons.close, size: 18),
            tooltip: context.copy('notice.close'),
          ),
        ],
      );
    }
    // The localized update body explicitly directs the user to the store.
    final bool hideStoreInstructions =
        current.messageKey == 'notice.controller.message' &&
        current.arguments['code'] == 'stealth_update_required' &&
        !DeviceProfile.of(context).updatesViaStore;
    final message = Column(
      key: textAnchor,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        // A live region announces its own node's text only: the buttons of
        // the card would leave it empty.
        Semantics(
          container: true,
          liveRegion: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                context.copy(current.titleKey, arguments: current.arguments),
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  color: foreground,
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (!hideStoreInstructions) ...<Widget>[
                const SizedBox(height: 4),
                Text(
                  context.copy(
                    current.messageKey,
                    arguments: current.arguments,
                  ),
                  style: Theme.of(
                    context,
                  ).textTheme.bodyMedium?.copyWith(color: foreground),
                ),
              ],
            ],
          ),
        ),
        if (current.supportReference case final String reference) ...<Widget>[
          const SizedBox(height: 10),
          SupportReference(reference: reference, color: foreground),
        ],
      ],
    );
    final icon = Icon(
      confirmation
          ? Icons.check_circle_outline
          : information
          ? Icons.info_outline
          : Icons.error_outline,
      color: foreground,
      size: 22,
    );
    final closeButton = SizedBox(
      width: 48,
      child: IconButton(
        tooltip: context.copy('notice.close'),
        onPressed: onDismiss,
        icon: Icon(Icons.close, color: foreground, size: 20),
      ),
    );
    return Card(
      color: confirmation
          ? scheme.secondaryContainer
          : information
          ? scheme.surfaceContainerHigh
          : scheme.errorContainer,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(color: foreground.withValues(alpha: 0.24)),
      ),
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 16, 8, 16),
        child: LayoutBuilder(
          builder: (context, constraints) {
            if (constraints.maxWidth < 360 &&
                MediaQuery.textScalerOf(context).scale(1) > 1.4) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(children: [icon, const Spacer(), closeButton]),
                  const SizedBox(height: 8),
                  message,
                ],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(padding: const EdgeInsets.only(top: 2), child: icon),
                const SizedBox(width: 12),
                Expanded(child: message),
                closeButton,
              ],
            );
          },
        ),
      ),
    );
  }
}

/// The same selectable, copyable reference in a card or a modal dialog.
class SupportReference extends StatelessWidget {
  const SupportReference({super.key, required this.reference, this.color});

  final String reference;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final foreground = color ?? Theme.of(context).colorScheme.onSurface;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: foreground.withValues(alpha: 0.08),
            borderRadius: BorderRadius.circular(6),
          ),
          child: SelectableText(
            context.copy(
              'notice.diagnosticCode',
              arguments: <String, Object?>{'code': reference},
            ),
            style: FuzeVpnTheme.mono(fontSize: 12, color: foreground),
          ),
        ),
        _CopyReference(
          key: ValueKey<String>(reference),
          reference: reference,
          color: foreground,
        ),
      ],
    );
  }
}

/// Copies the reference; the selectable one above it remains when it cannot.
class _CopyReference extends StatefulWidget {
  const _CopyReference({
    super.key,
    required this.reference,
    required this.color,
  });

  final String reference;
  final Color color;

  @override
  State<_CopyReference> createState() => _CopyReferenceState();
}

class _CopyReferenceState extends State<_CopyReference> {
  bool? _copied;
  int _copies = 0;

  Future<void> _copy() async {
    final bool copied = await copyToClipboard(widget.reference);
    if (!mounted) return;
    setState(() {
      _copied = copied;
      _copies++;
    });
  }

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: <Widget>[
      TextButton.icon(
        key: const ValueKey('notice-copy-reference'),
        onPressed: _copy,
        icon: Icon(
          _copied == true ? Icons.check : Icons.copy_outlined,
          size: 16,
          color: widget.color,
        ),
        label: Text(context.copy('action.copy')),
      ),
      CopyOutcome(
        key: ValueKey<int>(_copies),
        copied: _copied,
        color: widget.color,
      ),
    ],
  );
}
