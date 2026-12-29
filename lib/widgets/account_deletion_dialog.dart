import 'package:flutter/material.dart';

import '../app_controller.dart';
import '../core/models.dart';
import '../core/platform_features.dart';
import '../core/public_links.dart';
import '../l10n/app_copy.dart';
import '../l10n/generated/app_localizations.dart';
import 'email_challenge.dart';
import 'external_link.dart';
import 'failure_dialog.dart';
import 'notice_card.dart';
import 'validation_error.dart';
import 'whole_words.dart';

typedef _Confirmation = ({String? password, bool withApple});

Future<void> showAccountDeletionRequest(
  BuildContext context,
  VpnAppController controller,
) async {
  if (!PlatformFeatures.isIos) {
    final _Confirmation? confirmation = await _confirmDeletion(
      context,
      controller,
    );
    if (confirmation == null || !context.mounted) return;
    await openExternalLink(
      context,
      PublicLinks.deleteAccount(Localizations.localeOf(context)),
    );
    return;
  }
  final Object? session = controller.sessionIdentity;
  final scope = controller.deletionDialogScope;
  if (session == null ||
      scope == null ||
      !controller.canRequestAccountDeletion) {
    return;
  }
  // The notice at the top of the page moves the row that was tapped, which
  // then leaves the tree: the navigator stays.
  final NavigatorState navigator = Navigator.of(context, rootNavigator: true);
  final String? account = controller.profile?.userId;
  // A guest's renewed access is another session of the same account.
  bool signedIn() =>
      identical(controller.deletionDialogScope, scope) &&
      controller.sessionIdentity != null &&
      controller.profile?.userId == account;
  _Confirmation? confirmation = await _confirmDeletion(context, controller);
  Object expected = session;
  while (confirmation != null && signedIn()) {
    final AppNotice? failure = await controller.requestAccountDeletion(
      expected,
      password: confirmation.password,
      withApple: confirmation.withApple,
    );
    if (confirmation.withApple && failure == null) return;
    // An accepted deletion ends the session. While the account is still
    // signed in, the request failed: said at once, wherever the page is
    // scrolled.
    if (!signedIn() || !navigator.mounted) return;
    if (failure?.messageKey == 'account.deletionWrongPassword') {
      confirmation = await _confirmDeletion(
        navigator.context,
        controller,
        wrongPassword: true,
      );
    } else {
      final bool unavailable =
          failure?.messageKey == 'account.deletionUnavailable';
      final bool checkApproval =
          failure?.messageKey == 'account.deletionPaymentPending' &&
          controller.billing.awaitingPaymentDecision &&
          controller.billing.approvalAsked;
      final int billingRevision = controller.billing.accountRevision;
      final bool proceed = await showFailureDialog(
        navigator.context,
        key: const ValueKey('delete-account-failure'),
        notice:
            failure ??
            const AppNotice(
              titleKey: 'settings.deleteAccount',
              messageKey: 'account.deletionFailed',
            ),
        actionKey: unavailable
            ? 'settings.contactSupport'
            : checkApproval
            ? 'billing.restore'
            : 'action.retry',
      );
      if (!proceed || !navigator.mounted) return;
      if (unavailable) {
        await openExternalLink(navigator.context, PublicLinks.support);
        return;
      }
      if (!signedIn()) return;
      if (checkApproval) {
        // A parent can decline without an event. Offer a fresh store check.
        // Never repeat deletion on its own after the subscription changes.
        if (controller.billing.accountRevision == billingRevision) {
          await controller.restoreAccountPurchases();
        }
        return;
      }
      // A password is typed again for each request: none is kept. The guest
      // may also have become a registered account meanwhile.
      if (controller.profile?.isGuest == false) {
        confirmation = await _confirmDeletion(navigator.context, controller);
      }
    }
    if (!signedIn()) return;
    expected = controller.sessionIdentity!;
  }
}

Future<_Confirmation?> _confirmDeletion(
  BuildContext context,
  VpnAppController controller, {
  bool wrongPassword = false,
}) => showDialog<_Confirmation>(
  context: context,
  builder: (_) => _AccountDeletionDialog(
    controller: controller,
    wrongPassword: wrongPassword,
  ),
);

class _AccountDeletionDialog extends StatefulWidget {
  const _AccountDeletionDialog({
    required this.controller,
    required this.wrongPassword,
  });

  final VpnAppController controller;

  /// The server refused the password typed in the dialog before this one.
  final bool wrongPassword;

  @override
  State<_AccountDeletionDialog> createState() => _AccountDeletionDialogState();
}

class _AccountDeletionDialogState extends State<_AccountDeletionDialog> {
  final bool _ios = PlatformFeatures.isIos;

  /// The account this dialog was opened for.
  late final UserProfile? _account = widget.controller.profile;

  late final bool _registered = _ios && _account?.isGuest == false;

  late final bool _apple =
      _registered &&
      _account!.linkedTo('apple') &&
      widget.controller.appleAuth != null;
  late final bool _withoutPassword =
      _registered && _account?.hasPassword == false;
  final TextEditingController _password = TextEditingController();
  bool _obscurePassword = true;
  late String? _passwordErrorKey = widget.wrongPassword
      ? 'account.deletionWrongPassword'
      : null;
  bool _sendingReset = false;

  /// The outcome of the last reset request.
  bool? _resetSent;
  AppNotice? _resetNotice;
  final _resetMessage = GlobalKey();

  @override
  void dispose() {
    _password.clear();
    _password.dispose();
    super.dispose();
  }

  void _confirm() {
    if (_sendingReset) return;
    if (!_registered) {
      Navigator.of(context).pop((password: null, withApple: false));
      return;
    }
    final String password = _password.text;
    if (password.isEmpty) {
      setState(() => _passwordErrorKey = 'validation.required');
      return;
    }
    _password.clear();
    Navigator.of(context).pop((password: password, withApple: false));
  }

  void _revealResetNotice() {
    final shown = _resetNotice;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted ||
          !identical(shown, _resetNotice) ||
          ModalRoute.of(context)?.isActive != true) {
        return;
      }
      final message = _resetMessage.currentContext;
      // Start at the first line even if the message exceeds the viewport.
      if (message != null) await Scrollable.ensureVisible(message);
    });
  }

  Future<void> _resetPassword() async {
    if (_sendingReset) return;
    final session = widget.controller.sessionIdentity;
    FocusScope.of(context).unfocus();
    setState(() {
      _sendingReset = true;
      _resetSent = null;
      _resetNotice = null;
    });
    final AppNotice? before = widget.controller.notice;
    final bool sent = await widget.controller.requestPasswordReset(
      _account!.email,
      confirmChallenge: emailChallengePrompt(context, login: false),
      onFailureRefined: (original, refined) {
        if (mounted &&
            identical(_resetNotice, original) &&
            ModalRoute.of(context)?.isActive == true) {
          setState(() => _resetNotice = refined);
          _revealResetNotice();
        }
      },
    );
    // After a dismissal, the outcome stays on the page.
    if (!mounted ||
        ModalRoute.of(context)?.isActive != true ||
        !identical(session, widget.controller.sessionIdentity)) {
      return;
    }
    final AppNotice? after = widget.controller.notice;
    setState(() {
      _sendingReset = false;
      _resetSent = sent;
      // Refused by other work, the request leaves an older notice in place.
      _resetNotice = after == null || identical(after, before)
          ? const AppNotice(
              titleKey: 'passwordReset.title',
              messageKey: 'notice.retryLater',
            )
          : after;
    });
    if (identical(widget.controller.notice, _resetNotice)) {
      widget.controller.clearNotice();
    }
    _revealResetNotice();
  }

  @override
  Widget build(BuildContext context) => _ios
      ? ListenableBuilder(
          listenable: widget.controller.billing,
          builder: (context, _) => _dialog(
            context,
            widget.controller.profile?.userId == _account?.userId
                ? widget.controller.billing.subscription?.provider
                : null,
          ),
        )
      : _dialog(context, 'google_play');

  Widget _dialog(BuildContext context, String? provider) {
    final Uri? manager = PublicLinks.subscriptionManager(provider);
    final Widget forgotPassword = WholeWords(
      child: Text(
        context.copy('action.forgotPassword'),
        textAlign: TextAlign.center,
      ),
    );
    return AlertDialog(
      key: const ValueKey('delete-account-warning'),
      constraints: const BoxConstraints(maxWidth: 560),
      scrollable: true,
      title: WholeWords(child: Text(context.copy('settings.deleteAccount'))),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (_ios) ...[
            WholeWords(child: Text(context.copy('account.deletionConfirm'))),
            const SizedBox(height: 12),
          ],
          WholeWords(
            child: Text(switch (provider) {
              'app_store' => context.copy('billing.deleteAccountWarning'),
              'google_play' => AppLocalizations.of(
                context,
              ).billing_deleteAccountWarning,
              _ => context.copy('billing.externalDeletionWarning'),
            }),
          ),
          if (provider == 'sumup') ...[
            const SizedBox(height: 8),
            WholeWords(child: Text(context.copy('billing.webManaged'))),
          ],
          if (manager != null) ...[
            const SizedBox(height: 20),
            OutlinedButton(
              key: ValueKey(
                provider == 'google_play'
                    ? 'delete-account-manage-play'
                    : 'delete-account-manage-$provider',
              ),
              onPressed: () => openExternalLink(context, manager),
              child: WholeWords(
                child: Text(
                  context.copy('billing.manage'),
                  textAlign: TextAlign.center,
                ),
              ),
            ),
          ],
          if (_apple) ...[
            const SizedBox(height: 16),
            FilledButton.icon(
              key: const ValueKey('delete-account-apple'),
              onPressed: _sendingReset
                  ? null
                  : () => Navigator.of(
                      context,
                    ).pop((password: null, withApple: true)),
              icon: const Icon(Icons.apple),
              label: Text("${context.copy('settings.deleteAccount')} · Apple"),
            ),
          ],
          if (_registered && !(_apple && _withoutPassword)) ...[
            const SizedBox(height: 20),
            WholeWords(child: Text(context.copy('account.deletionPassword'))),
            const SizedBox(height: 12),
            if (_withoutPassword)
              FilledButton(
                key: const ValueKey('delete-account-forgot-password'),
                onPressed: _sendingReset ? null : _resetPassword,
                child: forgotPassword,
              )
            else ...[
              _passwordField(context),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: TextButton(
                  key: const ValueKey('delete-account-forgot-password'),
                  onPressed: _sendingReset ? null : _resetPassword,
                  child: forgotPassword,
                ),
              ),
            ],
            if (_resetNotice case final AppNotice notice) ...[
              const SizedBox(height: 8),
              Semantics(
                key: _resetMessage,
                container: true,
                liveRegion: true,
                child: WholeWords(
                  child: Text(
                    context.copy(
                      notice.messageKey,
                      arguments: notice.arguments,
                    ),
                    style: _resetSent == true
                        ? null
                        : TextStyle(color: Theme.of(context).colorScheme.error),
                  ),
                ),
              ),
              if (notice.supportReference case final String reference) ...[
                const SizedBox(height: 10),
                SupportReference(reference: reference),
              ],
              if (_resetSent == false)
                TextButton(
                  key: const ValueKey('delete-account-support'),
                  onPressed: () =>
                      openExternalLink(context, PublicLinks.support),
                  child: WholeWords(
                    child: Text(
                      context.copy('settings.contactSupport'),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
            ],
          ],
          if (!_withoutPassword) ...[
            const SizedBox(height: 12),
            FilledButton(
              key: const ValueKey('delete-account-continue'),
              onPressed: _sendingReset ? null : _confirm,
              child: WholeWords(
                child: Text(
                  context.copy(
                    _ios
                        ? 'settings.deleteAccount'
                        : 'billing.deleteAccountContinue',
                  ),
                  textAlign: TextAlign.center,
                ),
              ),
            ),
          ],
          const SizedBox(height: 8),
          TextButton(
            key: const ValueKey('delete-account-cancel'),
            onPressed: () => Navigator.of(context).pop(),
            child: WholeWords(
              child: Text(
                context.copy('action.cancel'),
                textAlign: TextAlign.center,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _passwordField(BuildContext context) => AutofillGroup(
    // Nothing typed here is new to a password manager.
    onDisposeAction: AutofillContextAction.cancel,
    child: TextField(
      key: const ValueKey('delete-account-password'),
      controller: _password,
      autofocus: widget.wrongPassword,
      enabled: !_sendingReset,
      obscureText: _obscurePassword,
      // Shown or not, the keyboard neither corrects nor learns it.
      autocorrect: false,
      enableSuggestions: false,
      enableIMEPersonalizedLearning: false,
      keyboardType: _obscurePassword ? null : TextInputType.visiblePassword,
      autofillHints: const <String>[AutofillHints.password],
      textInputAction: TextInputAction.done,
      onSubmitted: (_) => _confirm(),
      onChanged: (_) {
        if (_passwordErrorKey != null) setState(() => _passwordErrorKey = null);
      },
      decoration: InputDecoration(
        // Neither the Apple Account's nor Google's.
        labelText: context.copy('google.password'),
        error: switch (_passwordErrorKey) {
          final String key => Semantics(
            liveRegion: true,
            child: buildValidationError(context, context.copy(key)),
          ),
          null => null,
        },
        suffixIcon: IconButton(
          tooltip: _obscurePassword
              ? context.copy('form.showPassword')
              : context.copy('form.hidePassword'),
          onPressed: () => setState(() => _obscurePassword = !_obscurePassword),
          icon: Icon(
            _obscurePassword
                ? Icons.visibility_outlined
                : Icons.visibility_off_outlined,
          ),
        ),
      ),
    ),
  );
}
