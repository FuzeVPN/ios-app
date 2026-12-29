import 'package:flutter/material.dart';

import '../app_controller.dart';
import '../l10n/app_copy.dart';

/// Shown alongside sign-in and the links to the two policies. A restore
/// gesture does not consent to a new guest or to binding a transaction.
class GuestRecoveryChoice extends StatefulWidget {
  const GuestRecoveryChoice({super.key, required this.controller});

  final VpnAppController controller;

  @override
  State<GuestRecoveryChoice> createState() => _GuestRecoveryChoiceState();
}

class _GuestRecoveryChoiceState extends State<GuestRecoveryChoice> {
  bool _terms = false;
  bool _privacy = false;

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final busy =
        controller.isGuestActionBusy ||
        controller.isAuthenticating ||
        controller.billing.isBusy;
    Widget consent(String key, String title, bool value, VoidCallback toggle) =>
        MergeSemantics(
          child: InkWell(
            key: ValueKey('guest-recovery-$key'),
            onTap: busy ? null : toggle,
            child: Row(
              children: [
                Checkbox(
                  value: value,
                  onChanged: busy ? null : (_) => toggle(),
                ),
                Expanded(child: Text(title)),
              ],
            ),
          ),
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        consent(
          'terms',
          '${context.copy('auth.termsPrefix')}${context.copy('auth.termsLink')}',
          _terms,
          () => setState(() => _terms = !_terms),
        ),
        consent(
          'privacy',
          '${context.copy('auth.privacyPrefix')}${context.copy('auth.privacyLink')}',
          _privacy,
          () => setState(() => _privacy = !_privacy),
        ),
        FilledButton(
          key: const ValueKey('guest-recovery-continue'),
          onPressed: busy || !_terms || !_privacy
              ? null
              : () => controller.continueAsGuest(
                  termsAccepted: _terms,
                  privacyAccepted: _privacy,
                ),
          child: Text(context.copy('guest.continueAsGuest')),
        ),
      ],
    );
  }
}
