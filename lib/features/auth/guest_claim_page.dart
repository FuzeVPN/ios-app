import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app_controller.dart';
import '../../core/device_profile.dart';
import '../../core/password_policy.dart';
import '../../core/public_links.dart';
import '../../google_auth_controller.dart';
import '../../l10n/app_copy.dart';
import '../../widgets/external_link.dart';
import '../../widgets/fuze_brand.dart';
import '../../widgets/fuze_design.dart';
import '../../widgets/google_sign_in_button.dart';
import '../../widgets/notice_card.dart';
import '../../widgets/validation_error.dart';
import '../../widgets/whole_words.dart';
import 'auth_page.dart';
import 'google_auth_page.dart';

/// Linking an existing guest identity never requires the former web form.
class GuestClaimPage extends StatefulWidget {
  const GuestClaimPage({super.key, required this.controller});
  final VpnAppController controller;

  @override
  State<GuestClaimPage> createState() => _GuestClaimPageState();
}

class _GuestClaimPageState extends State<GuestClaimPage> {
  static const _paidOrder = 'guest.webClaimPending';
  static const _webConflicts = {_paidOrder, 'guest.webCheckoutPending'};
  final _form = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _scroll = ScrollController();
  bool _obscure = true;
  // While a claim runs its form stays, even once another refresh shows the
  // claimed account: the credentials are offered before the form goes away.
  bool _claiming = false;

  @override
  void dispose() {
    _scroll.dispose();
    _email.clear();
    _password.clear();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (widget.controller.isGuestActionBusy ||
        _form.currentState?.validate() != true) {
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() => _claiming = true);
    final bool claimed;
    try {
      claimed = await widget.controller.claimGuestAccount(
        email: _email.text.trim(),
        password: _password.text,
        onCredentialsAccepted: _offerToPasswordManager,
      );
    } finally {
      if (mounted) setState(() => _claiming = false);
    }
    if (!mounted) return;
    if (!claimed) {
      if (_webConflicts.contains(widget.controller.guestMessageKey) &&
          _scroll.hasClients) {
        _scroll.jumpTo(0);
      }
      return;
    }
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  /// Once the account holds them, while this form, kept as long as the claim
  /// runs, is still shown: the claimed profile then removes it.
  void _offerToPasswordManager() {
    if (mounted) TextInput.finishAutofillContext();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.controller,
    builder: (context, _) {
      final busy = widget.controller.isGuestActionBusy;
      final canClaim = _claiming || widget.controller.canSubmitGuestClaim;
      final message = widget.controller.guestMessageKey;
      final webConflict = _webConflicts.contains(message);
      final Widget page = Scaffold(
        key: const ValueKey('guest-claim-page'),
        appBar: AppBar(
          title: const FuzeBrand(emblemSize: 28),
          // As for the login, the arrow stays but does nothing meanwhile.
          leading:
              _claiming &&
                  (ModalRoute.of(context)?.impliesAppBarDismissal ?? false)
              ? IconButton(
                  tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                  onPressed: null,
                  icon: const BackButtonIcon(),
                )
              : null,
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: ListView(
                controller: _scroll,
                padding: const EdgeInsets.all(24),
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                children: [
                  if (webConflict && message != null) ...[
                    Semantics(
                      liveRegion: true,
                      child: FuzePanel(child: Text(context.copy(message))),
                    ),
                    if (message == _paidOrder)
                      OutlinedButton(
                        key: const ValueKey('guest-claim-contact-support'),
                        onPressed: busy
                            ? null
                            : () => openExternalLink(
                                context,
                                PublicLinks.support,
                              ),
                        child: Text(
                          context.copy('settings.contactSupport'),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    const SizedBox(height: 16),
                  ],
                  FuzePageHeader(
                    title: context.copy('guest.claimTitle'),
                    description: context.copy('guest.claimDescription'),
                  ),
                  if (widget.controller.notice != null) ...[
                    NoticeCard(
                      notice: widget.controller.notice,
                      onDismiss: widget.controller.clearNotice,
                    ),
                    const SizedBox(height: 16),
                  ],
                  if (!webConflict && message != null) ...[
                    Semantics(
                      liveRegion: true,
                      child: FuzePanel(child: Text(context.copy(message))),
                    ),
                    const SizedBox(height: 16),
                  ],
                  if (canClaim) ...[
                    if (DeviceProfile.of(context).supportsGoogleSignIn) ...[
                      GoogleSignInButton(
                        key: const ValueKey('guest-claim-google'),
                        onPressed: busy
                            ? null
                            : () => openGoogleAuthentication(
                                context,
                                widget.controller,
                                GoogleAuthPurpose.claim,
                              ),
                      ),
                      const GoogleAuthMethodsDivider(),
                    ],
                    AutofillGroup(
                      // Kept when a message appears or goes above it:
                      // rebuilt, the group would end a context still in use.
                      key: const ValueKey('guest-claim-autofill'),
                      // Leaving, or a refusal that removes the form
                      // (guest.loginRequired), never offers what it holds:
                      // a claimed account's credentials were offered first.
                      onDisposeAction: AutofillContextAction.cancel,
                      child: Form(
                        key: _form,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            TextFormField(
                              key: const ValueKey('guest-claim-email'),
                              controller: _email,
                              enabled: !busy,
                              keyboardType: TextInputType.emailAddress,
                              textInputAction: TextInputAction.next,
                              autofillHints: const [
                                AutofillHints.email,
                                AutofillHints.newUsername,
                              ],
                              decoration: InputDecoration(
                                labelText: context.copy('form.email'),
                              ),
                              validator: (value) =>
                                  RegExp(
                                    r'^[^\s@]+@[^\s@]+\.[^\s@]+$',
                                  ).hasMatch(value?.trim() ?? '')
                                  ? null
                                  : context.copy('validation.email'),
                              errorBuilder: buildValidationError,
                            ),
                            const SizedBox(height: 16),
                            TextFormField(
                              key: const ValueKey('guest-claim-password'),
                              controller: _password,
                              enabled: !busy,
                              obscureText: _obscure,
                              autocorrect: false,
                              enableSuggestions: false,
                              enableIMEPersonalizedLearning: false,
                              keyboardType: _obscure
                                  ? null
                                  : TextInputType.visiblePassword,
                              textInputAction: TextInputAction.done,
                              onFieldSubmitted: (_) => _submit(),
                              autofillHints: const [AutofillHints.newPassword],
                              decoration: InputDecoration(
                                labelText: context.copy('form.password'),
                                helperText: context.copy('form.passwordMin'),
                                helperMaxLines: 5,
                                suffixIcon: IconButton(
                                  tooltip: context.copy(
                                    _obscure
                                        ? 'form.showPassword'
                                        : 'form.hidePassword',
                                  ),
                                  onPressed: busy
                                      ? null
                                      : () => setState(
                                          () => _obscure = !_obscure,
                                        ),
                                  icon: Icon(
                                    _obscure
                                        ? Icons.visibility_outlined
                                        : Icons.visibility_off_outlined,
                                  ),
                                ),
                              ),
                              validator: (value) =>
                                  switch (validatePasswordLength(value)) {
                                    PasswordLengthIssue.tooShort =>
                                      context.copy('validation.password'),
                                    PasswordLengthIssue.tooLong => context.copy(
                                      'validation.passwordTooLong',
                                    ),
                                    null => null,
                                  },
                              errorBuilder: buildValidationError,
                            ),
                            const SizedBox(height: 20),
                            const OnboardingLegalLinks(),
                            const SizedBox(height: 20),
                            FilledButton(
                              key: const ValueKey('guest-claim-submit'),
                              onPressed: busy ? null : _submit,
                              child: Wrap(
                                alignment: WrapAlignment.center,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                spacing: 12,
                                children: [
                                  if (busy)
                                    const SizedBox(
                                      width: 20,
                                      height: 20,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                      ),
                                    ),
                                  Text(
                                    context.copy('action.createMyAccount'),
                                    textAlign: TextAlign.center,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                  if (const {
                    'guest.emailExists',
                    'guest.loginRequired',
                  }.contains(widget.controller.guestMessageKey)) ...[
                    const SizedBox(height: 12),
                    OutlinedButton(
                      key: const ValueKey('guest-claim-sign-in'),
                      onPressed: busy
                          ? null
                          : () => Navigator.of(context).push<void>(
                              MaterialPageRoute<void>(
                                builder: (_) => AuthenticationPage(
                                  controller: widget.controller,
                                  loginOnly: true,
                                ),
                              ),
                            ),
                      child: Text(
                        context.copy('action.login'),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  TextButton(
                    key: const ValueKey('guest-claim-skip'),
                    onPressed: busy
                        ? null
                        : () => Navigator.of(
                            context,
                          ).popUntil((route) => route.isFirst),
                    child: Text(
                      context.copy('guest.skip'),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      // Leaving while the claim runs would drop the credentials the account
      // is about to hold: Back waits for the answer, as for the login.
      return PopScope(
        canPop: !_claiming,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) widget.controller.leaveGuestClaim();
        },
        child: page,
      );
    },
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
