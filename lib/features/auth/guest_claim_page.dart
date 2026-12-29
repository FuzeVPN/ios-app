import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app_controller.dart';
import '../../core/device_profile.dart';
import '../../core/guest_accounts.dart';
import '../../core/password_policy.dart';
import '../../core/public_links.dart';
import '../../google_auth_controller.dart';
import '../../l10n/app_copy.dart';
import '../../widgets/external_link.dart';
import '../../widgets/form_pop_scope.dart';
import '../../widgets/fuze_brand.dart';
import '../../widgets/fuze_design.dart';
import '../../widgets/google_sign_in_button.dart';
import '../../widgets/notice_card.dart';
import '../../widgets/onboarding.dart';
import '../../widgets/validation_error.dart';
import 'auth_page.dart';
import 'google_auth_page.dart';

/// Linking an existing guest identity never requires the former web form.
class GuestClaimPage extends StatefulWidget {
  const GuestClaimPage({super.key, required this.controller});
  final VpnAppController controller;

  @override
  State<GuestClaimPage> createState() => _GuestClaimPageState();
}

class _GuestClaimPageState extends State<GuestClaimPage>
    with LocalizedFormValidation {
  static const _paidOrder = 'guest.webClaimPending';
  final _form = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  final _scroll = ScrollController();
  bool _obscure = true;
  bool _emailTooLong = false;
  // While a claim runs its form stays, even once another refresh shows the
  // claimed account: the credentials are offered before the form goes away.
  final _claimPending = ValueNotifier(false);
  bool get _claiming => _claimPending.value;

  @override
  void dispose() {
    _claimPending.dispose();
    _scroll.dispose();
    _email.clear();
    _password.clear();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  bool get _canStart =>
      mounted &&
      !_claiming &&
      !widget.controller.isGuestActionBusy &&
      FormPopScope.canSubmit(context);

  Future<void> _submit() async {
    if (!_canStart || !validateForm(_form)) return;
    FocusScope.of(context).unfocus();
    setState(() => _claimPending.value = true);
    final session = widget.controller.sessionIdentity;
    final bool claimed;
    try {
      claimed = await widget.controller.claimGuestAccount(
        email: _email.text.trim(),
        password: _password.text,
        onCredentialsAccepted: _offerToPasswordManager,
      );
    } finally {
      if (mounted) setState(() => _claimPending.value = false);
    }
    if (!mounted) return;
    // A prior submission may already have converted this very session. Close
    // its obsolete form without offering the newly refused credentials.
    final profile = widget.controller.profile;
    final recovered =
        session != null &&
        identical(session, widget.controller.sessionIdentity) &&
        profile != null &&
        !profile.isGuest &&
        profile.canManageAccount &&
        !profile.profileRedacted;
    if (!claimed && !recovered) {
      if (widget.controller.guestMessageKey != null) {
        // Bring the first item back into the lazy list. Layout can then
        // correct the offset when the new notice exceeds the viewport.
        if (_scroll.hasClients) _scroll.jumpTo(0);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted &&
              _scroll.hasClients &&
              widget.controller.guestMessageKey != null) {
            _scroll.jumpTo(_scroll.position.minScrollExtent);
          }
        });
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

  void _skip() {
    if (!_canStart) return;
    Navigator.of(context).popUntil((route) => route.isFirst);
  }

  void _openGoogle({bool apple = false}) {
    if (!_canStart) return;
    openGoogleAuthentication(
      context,
      widget.controller,
      GoogleAuthPurpose.claim,
      apple: apple,
    );
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.controller,
    builder: (context, _) {
      final busy = widget.controller.isGuestActionBusy;
      final canClaim = _claiming || widget.controller.canSubmitGuestClaim;
      final message = widget.controller.guestMessageKey;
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
                  if (message != null) ...[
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
                    NoticeCard.fromController(widget.controller),
                    const SizedBox(height: 16),
                  ],
                  if (canClaim) ...[
                    if (widget.controller.appleAuth != null) ...[
                      AppleSignInButton(
                        key: const ValueKey('guest-claim-apple'),
                        onPressed: busy ? null : () => _openGoogle(apple: true),
                      ),
                      if (DeviceProfile.of(context).supportsGoogleSignIn)
                        const SizedBox(height: 12)
                      else
                        const GoogleAuthMethodsDivider(),
                    ],
                    if (DeviceProfile.of(context).supportsGoogleSignIn) ...[
                      GoogleSignInButton(
                        key: const ValueKey('guest-claim-google'),
                        onPressed: busy ? null : _openGoogle,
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
                              textDirection: TextDirection.ltr,
                              textInputAction: TextInputAction.next,
                              autofillHints: const [
                                AutofillHints.email,
                                AutofillHints.newUsername,
                              ],
                              decoration: InputDecoration(
                                labelText: context.copy('form.email'),
                              ),
                              // Flag overflow immediately without marking a
                              // partially typed address invalid on first use.
                              onChanged: (value) {
                                final long = guestClaimEmailTooLong(value);
                                if (long != _emailTooLong) {
                                  setState(() => _emailTooLong = long);
                                }
                              },
                              autovalidateMode: _emailTooLong
                                  ? AutovalidateMode.onUserInteraction
                                  : AutovalidateMode.onUserInteractionIfError,
                              validator: (value) => validGuestClaimEmail(value)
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
                          : () => openFuzeSignIn(context, widget.controller),
                      child: Text(
                        context.copy('action.login'),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ],
                  const SizedBox(height: 8),
                  TextButton(
                    key: const ValueKey('guest-claim-skip'),
                    onPressed: busy ? null : _skip,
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
      return FormPopScope(
        changes: _claimPending,
        canPop: () => !_claiming,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) widget.controller.leaveGuestClaim();
        },
        child: page,
      );
    },
  );
}
