import 'package:flutter/material.dart';

import '../app_controller.dart';
import '../core/platform_features.dart';
import '../core/public_links.dart';
import '../l10n/app_copy.dart';
import '../l10n/generated/app_localizations.dart';
import 'external_link.dart';
import 'failure_dialog.dart';
import 'whole_words.dart';

Future<void> showAccountDeletionRequest(
  BuildContext context,
  VpnAppController controller,
) async {
  final ios = PlatformFeatures.isIos;
  final session = controller.sessionIdentity;
  if (ios && (session == null || !controller.canRequestAccountDeletion)) return;
  final provider = ios
      ? controller.billing.subscription?.provider
      : 'google_play';
  final manager = PublicLinks.subscriptionManager(provider);

  final bool? proceed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      key: const ValueKey('delete-account-warning'),
      constraints: const BoxConstraints(maxWidth: 560),
      scrollable: true,
      title: WholeWords(
        child: Text(dialogContext.copy('settings.deleteAccount')),
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (ios) ...[
            WholeWords(
              child: Text(dialogContext.copy('account.deletionConfirm')),
            ),
            const SizedBox(height: 12),
          ],
          WholeWords(
            child: Text(switch (provider) {
              'app_store' => dialogContext.copy('billing.deleteAccountWarning'),
              'google_play' => AppLocalizations.of(
                dialogContext,
              ).billing_deleteAccountWarning,
              _ => dialogContext.copy('billing.externalDeletionWarning'),
            }),
          ),
          if (provider == 'sumup') ...[
            const SizedBox(height: 8),
            WholeWords(child: Text(dialogContext.copy('billing.webManaged'))),
          ],
          if (manager != null) ...[
            const SizedBox(height: 20),
            OutlinedButton(
              key: ValueKey(
                provider == 'google_play'
                    ? 'delete-account-manage-play'
                    : 'delete-account-manage-$provider',
              ),
              onPressed: () => openExternalLink(dialogContext, manager),
              child: WholeWords(
                child: Text(
                  dialogContext.copy('billing.manage'),
                  textAlign: TextAlign.center,
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),
          FilledButton(
            key: const ValueKey('delete-account-continue'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: WholeWords(
              child: Text(
                dialogContext.copy(
                  ios
                      ? 'settings.deleteAccount'
                      : 'billing.deleteAccountContinue',
                ),
                textAlign: TextAlign.center,
              ),
            ),
          ),
          const SizedBox(height: 8),
          TextButton(
            key: const ValueKey('delete-account-cancel'),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: WholeWords(
              child: Text(
                dialogContext.copy('action.cancel'),
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ],
      ),
    ),
  );
  if (proceed != true || !context.mounted) return;
  if (ios) {
    await _requestDeletion(
      Navigator.of(context, rootNavigator: true),
      controller,
      session!,
    );
    return;
  }
  await openExternalLink(
    context,
    PublicLinks.deleteAccount(Localizations.localeOf(context)),
  );
}

/// An accepted deletion ends the session. While the account is still signed
/// in, the request failed: said at once, wherever the page is scrolled.
/// [navigator] outlives the row that was tapped, which the notice moves.
Future<void> _requestDeletion(
  NavigatorState navigator,
  VpnAppController controller,
  Object session,
) async {
  final String? account = controller.profile?.userId;
  // A guest's renewed access is another session of the same account.
  bool signedIn() =>
      controller.sessionIdentity != null &&
      controller.profile?.userId == account;
  Object expected = session;
  while (true) {
    await controller.requestAccountDeletion(expected);
    if (!signedIn() || !navigator.mounted) return;
    final bool retry = await showFailureDialog(
      navigator.context,
      key: const ValueKey('delete-account-failure'),
      notice: const AppNotice(
        titleKey: 'settings.deleteAccount',
        messageKey: 'account.deletionFailed',
      ),
    );
    if (!retry || !signedIn()) return;
    expected = controller.sessionIdentity!;
  }
}
