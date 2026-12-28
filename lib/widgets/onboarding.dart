import 'package:flutter/material.dart';

import '../core/public_links.dart';
import '../l10n/app_copy.dart';
import 'external_link.dart';
import 'fuze_design.dart';
import 'whole_words.dart';

class GuestActionMessage extends StatelessWidget {
  const GuestActionMessage({super.key, required this.messageKey});
  final String messageKey;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: FuzePanel(
      tone: FuzePanelTone.wash,
      padding: const EdgeInsets.all(16),
      child: Text(context.copy(messageKey)),
    ),
  );
}

/// Both documents are independent links, reachable by touch and TalkBack.
class OnboardingLegalLinks extends StatelessWidget {
  const OnboardingLegalLinks({
    super.key,
    this.showAcceptance = true,
    this.centered = false,
  });

  final bool showAcceptance;
  final bool centered;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (showAcceptance)
        Text(
          context.copy('billing.acceptance'),
          style: Theme.of(context).textTheme.bodySmall,
        ),
      Wrap(
        alignment: centered ? WrapAlignment.center : WrapAlignment.start,
        spacing: 12,
        children: [
          TextButton(
            key: const ValueKey('onboarding-terms'),
            onPressed: () => openExternalLink(
              context,
              PublicLinks.terms(Localizations.localeOf(context)),
            ),
            child: WholeWords(child: Text(context.copy('auth.termsLink'))),
          ),
          TextButton(
            key: const ValueKey('onboarding-privacy'),
            onPressed: () => openExternalLink(
              context,
              PublicLinks.privacy(Localizations.localeOf(context)),
            ),
            child: WholeWords(child: Text(context.copy('auth.privacyLink'))),
          ),
        ],
      ),
    ],
  );
}
