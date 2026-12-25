// SPDX-License-Identifier: MPL-2.0

import 'package:flutter/material.dart';

import '../core/platform_features.dart';
import '../l10n/generated/app_localizations.dart';
import 'whole_words.dart';

/// Shared by the iOS offer and the separate VPN permission dialog.
/// Displaying this text never records consent or requests permission.
class VpnDisclosureText extends StatelessWidget {
  const VpnDisclosureText({super.key, this.titleStyle});

  final TextStyle? titleStyle;

  @override
  Widget build(BuildContext context) {
    final copy = AppLocalizations.of(context);
    final text = Theme.of(context).textTheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Semantics(
          header: true,
          child: WholeWords(
            child: Text(
              copy.vpnDisclosure_title,
              key: const ValueKey('vpn-disclosure-title'),
              style: titleStyle ?? text.titleMedium,
            ),
          ),
        ),
        const SizedBox(height: 16),
        Text(
          PlatformFeatures.brandText(
            copy.vpnDisclosure_body,
            localeName: copy.localeName,
          ),
          key: const ValueKey('vpn-disclosure-body'),
          style: text.bodyMedium,
        ),
        const SizedBox(height: 12),
        Text(
          copy.vpnDisclosure_dataBody,
          key: const ValueKey('vpn-disclosure-data'),
          style: text.bodyMedium,
        ),
        const SizedBox(height: 12),
        Text(
          copy.vpnDisclosure_statusBody,
          key: const ValueKey('vpn-disclosure-status'),
          style: text.bodyMedium,
        ),
      ],
    );
  }
}
