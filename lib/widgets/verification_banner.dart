import 'package:flutter/material.dart';

import '../app_controller.dart';
import '../l10n/app_copy.dart';

class VerificationBanner extends StatelessWidget {
  const VerificationBanner({
    super.key,
    required this.controller,
    this.onResend,
  });

  final VpnAppController controller;

  /// For a page that shows itself what the resend answers.
  final VoidCallback? onResend;

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    return Card(
      color: scheme.secondaryContainer,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Row(
              children: <Widget>[
                Container(
                  width: 36,
                  height: 36,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: scheme.surface.withValues(alpha: 0.55),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Icon(
                    Icons.mark_email_unread_outlined,
                    color: scheme.onSecondaryContainer,
                    size: 20,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    context.copy('verification.title'),
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      color: scheme.onSecondaryContainer,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              context.copy('verification.message'),
              style: TextStyle(color: scheme.onSecondaryContainer),
            ),
            const SizedBox(height: 12),
            TextButton.icon(
              onPressed: controller.isResendingVerification
                  ? null
                  : onResend ?? controller.resendVerification,
              icon: const Icon(Icons.send_outlined),
              label: Text(context.copy('verification.resend')),
            ),
          ],
        ),
      ),
    );
  }
}
