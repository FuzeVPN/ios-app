import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app_controller.dart';
import '../../app_theme.dart';
import '../../core/device_profile.dart';
import '../../core/models.dart';
import '../../core/platform_features.dart';
import '../../google_auth_controller.dart';
import '../../l10n/app_copy.dart';
import '../../widgets/email_challenge.dart';
import '../../widgets/form_pop_scope.dart';
import '../../widgets/fuze_brand.dart';
import '../../widgets/fuze_design.dart';
import '../../widgets/google_sign_in_button.dart';
import '../../widgets/language_settings.dart';
import '../../widgets/notice_card.dart';
import '../../widgets/onboarding.dart';
import '../../widgets/validation_error.dart';
import '../../widgets/whole_words.dart';
import '../home/diagnostics_page.dart' show DiagnosticsPage;
import 'google_auth_page.dart';

Future<void> openFuzeSignIn(
  BuildContext context,
  VpnAppController controller,
) => Navigator.of(context).push<void>(
  MaterialPageRoute<void>(
    builder: (_) => AuthenticationPage(controller: controller),
  ),
);

/// Separate account login. Dismissing an idle dialog never ends the guest session.
class AuthenticationDialog extends StatefulWidget {
  const AuthenticationDialog({super.key, required this.controller});

  final VpnAppController controller;

  @override
  State<AuthenticationDialog> createState() => _AuthenticationDialogState();
}

class _AuthenticationDialogState extends State<AuthenticationDialog> {
  bool _dismissScheduled = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onControllerChanged);
    _dismissIfSignedIn();
  }

  bool get _hasPersonalAccount {
    final profile = widget.controller.profile;
    return !widget.controller.isAuthenticating &&
        widget.controller.isSignedIn &&
        profile?.isGuest == false &&
        profile?.profileRedacted == false &&
        profile?.canManageAccount == true;
  }

  void _closeDialog() {
    if (widget.controller.isAuthenticating ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    Navigator.of(context).maybePop();
  }

  void _onControllerChanged() {
    if (!mounted) return;
    setState(() {});
    _dismissIfSignedIn();
  }

  void _dismissIfSignedIn() {
    if (_dismissScheduled || !_hasPersonalAccount) return;
    _dismissScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _dismissScheduled = false;
      final route = ModalRoute.of(context);
      if (!_hasPersonalAccount ||
          route == null ||
          !route.isActive ||
          route.isFirst) {
        return;
      }
      if (route.isCurrent) {
        Navigator.of(context).pop();
      } else {
        // A password reset sheet can still be open over this stale login.
        Navigator.of(context).removeRoute(route);
      }
    });
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final busy = widget.controller.isAuthenticating;
    // A separate login is refused while guest, identity or connection work
    // runs: the form is disabled and says why (A01-auth-03).
    final bool guestBusy = widget.controller.isGuestActionBusy;
    final bool blocked =
        guestBusy ||
        widget.controller.isIdentityBusy ||
        widget.controller.isConnecting;
    final height = MediaQuery.sizeOf(context).height;
    final largeText = MediaQuery.textScalerOf(context).scale(1) > 1.3;
    final compact =
        largeText || height - MediaQuery.viewInsetsOf(context).bottom < 240;
    return FormPopScope(
      changes: widget.controller,
      canPop: () => !widget.controller.isAuthenticating,
      child: Dialog(
        key: const ValueKey('guest-login-dialog'),
        clipBehavior: Clip.antiAlias,
        insetPadding: compact
            ? EdgeInsets.zero
            : const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: SizedBox(
            height: compact ? height : (height * .85).clamp(240.0, 640.0),
            child: LayoutBuilder(
              builder: (context, constraints) {
                // A fixed multiline title can leave less room than a submit
                // button with large text once the keyboard reduces the dialog.
                final scrollTitle = constraints.maxHeight < 440 || largeText;
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: compact
                          ? const EdgeInsetsDirectional.only(end: 12)
                          : const EdgeInsetsDirectional.fromSTEB(24, 16, 12, 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: Visibility(
                              visible: !scrollTitle,
                              child: WholeWords(
                                child: Text(
                                  context.copy('action.login'),
                                  style: Theme.of(context).textTheme.titleLarge,
                                ),
                              ),
                            ),
                          ),
                          IconButton(
                            key: const ValueKey('guest-login-close'),
                            tooltip: context.copy('action.close'),
                            onPressed: busy ? null : _closeDialog,
                            icon: const Icon(Icons.close),
                          ),
                        ],
                      ),
                    ),
                    Flexible(
                      child: ListView(
                        keyboardDismissBehavior:
                            ScrollViewKeyboardDismissBehavior.onDrag,
                        padding: compact
                            ? const EdgeInsets.fromLTRB(16, 8, 16, 16)
                            : const EdgeInsets.fromLTRB(24, 8, 24, 24),
                        children: [
                          // Keep this item in place when IME/scale changes so the
                          // form retains its state and the close action stays fixed.
                          Visibility(
                            visible: scrollTitle,
                            child: Padding(
                              padding: const EdgeInsets.only(bottom: 16),
                              child: WholeWords(
                                child: Text(
                                  context.copy('action.login'),
                                  style: Theme.of(context).textTheme.titleLarge,
                                ),
                              ),
                            ),
                          ),
                          _AuthFields(
                            controller: widget.controller,
                            fields: <Widget>[
                              SizedBox(
                                height: widget.controller.notice != null
                                    ? 16
                                    : 0,
                              ),
                              if (blocked) ...<Widget>[
                                GuestActionMessage(
                                  key: const ValueKey(
                                    'guest-login-busy-message',
                                  ),
                                  messageKey: guestBusy
                                      ? widget.controller.guestMessageKey ??
                                            'notice.retryLater'
                                      : 'notice.retryLater',
                                ),
                                const SizedBox(height: 16),
                              ],
                              _LoginForm(
                                key: const ValueKey('guest-login-form'),
                                controller: widget.controller,
                                // That work would refuse the login.
                                busy: busy || blocked,
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class AuthenticationPage extends StatefulWidget {
  const AuthenticationPage({super.key, required this.controller});

  final VpnAppController controller;

  @override
  State<AuthenticationPage> createState() => _AuthenticationPageState();
}

class _AuthenticationPageState extends State<AuthenticationPage> {
  String? _switchingFrom;
  // The responsive panel changes parents at 840 dp. Keep its form, focus and
  // text controllers alive when a rotation or window resize moves the panel.
  final _authPanelKey = GlobalKey(debugLabel: 'auth-panel');

  @override
  void initState() {
    super.initState();
    final profile = widget.controller.profile;
    if (profile != null && !profile.isGuest && !profile.profileRedacted) {
      _switchingFrom = profile.userId;
    }
    widget.controller.addListener(_onControllerChanged);
  }

  void _onControllerChanged() {
    if (!mounted) return;
    setState(() {});
    if ((_switchingFrom != null &&
            _switchingFrom == widget.controller.profile?.userId) ||
        widget.controller.isAuthenticating ||
        !widget.controller.isSignedIn ||
        widget.controller.profile?.isGuest != false ||
        widget.controller.profile?.profileRedacted != false) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _closeSignedIn();
    });
  }

  /// The account is open: back to the first page. Covered by another one
  /// (diagnostics, the languages), this page leaves alone from underneath:
  /// Back would otherwise return to a form that no longer does anything.
  void _closeSignedIn() {
    final ModalRoute<Object?>? route = ModalRoute.of(context);
    if (route == null || !route.isActive || route.isFirst) return;
    final NavigatorState navigator = Navigator.of(context);
    if (route.isCurrent) {
      navigator.popUntil((Route<dynamic> page) => page.isFirst);
    } else {
      navigator.removeRoute(route);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onControllerChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bool busy = widget.controller.isAuthenticating;
    // Background guest work (a resume, a renewal or its Retry-After delay)
    // would refuse these actions: disable them and say why, without trapping
    // the user on this page.
    final bool guestBusy = widget.controller.isGuestActionBusy;
    // So would identity or connection work, but only for the separate login of
    // a guest or masked profile.
    final UserProfile? profile = widget.controller.profile;
    final bool blocked =
        guestBusy ||
        (!busy &&
            widget.controller.isSignedIn &&
            (profile?.isGuest == true || profile?.profileRedacted == true) &&
            (widget.controller.isIdentityBusy ||
                widget.controller.isConnecting));
    return FormPopScope(
      changes: widget.controller,
      canPop: () => !widget.controller.isAuthenticating,
      child: Scaffold(
        appBar: AppBar(
          title: Text(context.copy('action.login')),
          leading:
              busy && (ModalRoute.of(context)?.impliesAppBarDismissal ?? false)
              ? IconButton(
                  tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                  onPressed: null,
                  icon: const BackButtonIcon(),
                )
              : null,
        ),
        body: SafeArea(
          child: LayoutBuilder(
            builder: (BuildContext context, BoxConstraints constraints) {
              final bool wide = constraints.maxWidth >= 840;
              final Widget authPanel = _AuthPanel(
                key: _authPanelKey,
                controller: widget.controller,
                busy: busy || blocked,
                // Disabled actions are always explained, even before the
                // background guest work has a message of its own.
                guestMessageKey: guestBusy
                    ? widget.controller.guestMessageKey ?? 'notice.retryLater'
                    : blocked
                    ? 'notice.retryLater'
                    : null,
                showCompactBrand: !wide,
              );
              return Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1120),
                  child: wide
                      ? Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: <Widget>[
                            const Expanded(child: _BrandIntroduction()),
                            Expanded(child: authPanel),
                          ],
                        )
                      : authPanel,
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _BrandIntroduction extends StatelessWidget {
  const _BrandIntroduction();

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: FuzeVpnTheme.ink,
    child: FuzeNetworkGrid(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(48),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 500),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              const FuzeBrand(emblemSize: 44, color: FuzeVpnTheme.paper),
              const SizedBox(height: 80),
              FuzeEyebrow(
                PlatformFeatures.platformName,
                uppercase: !PlatformFeatures.isIos,
                color: FuzeVpnTheme.signal,
              ),
              const SizedBox(height: 20),
              Text(
                context.copy('auth.tagline'),
                style: Theme.of(context).textTheme.displayMedium?.copyWith(
                  fontSize: 48,
                  height: 1.15,
                  color: FuzeVpnTheme.paper,
                ),
              ),
              const SizedBox(height: 28),
              Container(width: 48, height: 3, color: FuzeVpnTheme.signal),
              const SizedBox(height: 28),
              Text(
                context.copy('auth.keysLocal'),
                style: Theme.of(
                  context,
                ).textTheme.bodyLarge?.copyWith(color: FuzeVpnTheme.mutedDark),
              ),
              const SizedBox(height: 48),
              Container(
                padding: const EdgeInsets.all(32),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: FuzeVpnTheme.signal,
                  border: Border.all(
                    color: FuzeVpnTheme.signal.withValues(alpha: .4),
                    width: 8,
                  ),
                ),
                child: const FuzeEmblem(size: 60, color: FuzeVpnTheme.ink),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _AuthPanel extends StatelessWidget {
  const _AuthPanel({
    super.key,
    required this.controller,
    required this.busy,
    required this.showCompactBrand,
    this.guestMessageKey,
  });

  final VpnAppController controller;
  final bool busy;
  final bool showCompactBrand;
  final String? guestMessageKey;

  @override
  Widget build(BuildContext context) => ListView(
    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
    padding: EdgeInsets.fromLTRB(
      showCompactBrand ? 20 : 48,
      showCompactBrand ? 20 : 48,
      showCompactBrand ? 20 : 48,
      40,
    ),
    children: <Widget>[
      if (showCompactBrand) ...<Widget>[
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 16,
          runSpacing: 12,
          children: <Widget>[
            const FuzeBrand(emblemSize: 32),
            LanguageSettings(
              key: const ValueKey('auth-language-settings'),
              locale: controller.locale,
              onChanged: controller.setLocale,
              compact: true,
            ),
          ],
        ),
        const SizedBox(height: 24),
        ClipRRect(
          borderRadius: BorderRadius.circular(12),
          child: ColoredBox(
            color: FuzeVpnTheme.ink,
            child: FuzeNetworkGrid(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    FuzeEyebrow(
                      PlatformFeatures.platformName,
                      uppercase: !PlatformFeatures.isIos,
                      color: FuzeVpnTheme.signal,
                    ),
                    const SizedBox(height: 14),
                    WholeWords(
                      child: Text(
                        context.copy('auth.welcome'),
                        style: Theme.of(context).textTheme.headlineMedium
                            ?.copyWith(color: FuzeVpnTheme.paper, fontSize: 30),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      context.copy('auth.tagline'),
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: FuzeVpnTheme.mutedDark,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 24),
      ] else ...<Widget>[
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: LanguageSettings(
            key: const ValueKey('auth-language-settings'),
            locale: controller.locale,
            onChanged: controller.setLocale,
            compact: true,
          ),
        ),
        const SizedBox(height: 28),
        FuzePageHeader(
          title: context.copy('auth.welcome'),
          description: context.copy('auth.tagline'),
          compact: true,
        ),
      ],
      _AuthFields(
        key: const ValueKey('auth-fields'),
        controller: controller,
        fields: <Widget>[
          SizedBox(height: controller.notice != null ? 20 : 0),
          if (guestMessageKey case final String messageKey) ...<Widget>[
            GuestActionMessage(
              key: const ValueKey('auth-guest-busy-message'),
              messageKey: messageKey,
            ),
            const SizedBox(height: 20),
          ],
          const SizedBox(height: 28),
          _LoginForm(
            key: const ValueKey('auth-login-form'),
            controller: controller,
            busy: busy,
          ),
        ],
      ),
      if (showCompactBrand) ...<Widget>[
        const SizedBox(height: 28),
        Divider(color: Theme.of(context).colorScheme.outline),
        const SizedBox(height: 20),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Icon(
              Icons.lock_outline,
              size: 16,
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                context.copy('auth.keysLocal'),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ],
        ),
      ],
      const SizedBox(height: 16),
      TextButton.icon(
        onPressed: () => Navigator.of(context).push<void>(
          MaterialPageRoute<void>(
            builder: (_) => DiagnosticsPage(controller: controller),
          ),
        ),
        icon: const Icon(Icons.health_and_safety_outlined),
        label: Text(context.copy('diagnostics.title')),
      ),
    ],
  );
}

// Center short feedback with its dismissal button. A long result starts
// at the heading so the message can be read by scrolling down.
Future<void> _revealAuthNotice(GlobalKey anchor) async {
  final text = anchor.currentContext;
  if (text == null) return;
  final viewport = Scrollable.of(text).position.viewportDimension;
  await Scrollable.ensureVisible(
    text,
    alignment: text.size!.height > viewport ? 0 : .5,
  );
}

/// Keep the notice in the same list item as the login form. Otherwise a
/// large text scale can leave the result of a reset outside the lazy list.
class _AuthFields extends StatefulWidget {
  _AuthFields({super.key, required this.controller, required this.fields})
    : notice = controller.notice;

  final VpnAppController controller;
  final AppNotice? notice;
  final List<Widget> fields;

  @override
  State<_AuthFields> createState() => _AuthFieldsState();
}

class _AuthFieldsState extends State<_AuthFields> {
  final _card = GlobalKey();

  @override
  void didUpdateWidget(_AuthFields oldWidget) {
    super.didUpdateWidget(oldWidget);
    final result = widget.notice;
    if (result == null || identical(result, oldWidget.notice)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || !identical(result, widget.notice)) return;
      await _revealAuthNotice(_card);
    });
  }

  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: <Widget>[
      NoticeCard.fromController(widget.controller, textAnchor: _card),
      ...widget.fields,
    ],
  );
}

class _LoginForm extends StatefulWidget {
  const _LoginForm({super.key, required this.controller, required this.busy});

  final VpnAppController controller;
  final bool busy;

  @override
  State<_LoginForm> createState() => _LoginFormState();
}

class _LoginFormState extends State<_LoginForm>
    with AutomaticKeepAliveClientMixin, LocalizedFormValidation {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  final TextEditingController _email = TextEditingController();
  final TextEditingController _password = TextEditingController();
  bool _obscurePassword = true;
  // The notice of the last refused sign-in: it leaves with this form.
  AppNotice? _refusal;

  // Reading the notice above this lazy list item can move the entire form
  // off screen. Keep the fields and the notice's owner until the route leaves.
  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    _email.clear();
    _password.clear();
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  bool get _canStart =>
      mounted &&
      !widget.busy &&
      !widget.controller.isAuthenticating &&
      FormPopScope.canSubmit(context);

  Future<void> _submit() async {
    if (!_canStart || !validateForm(_formKey)) return;
    FocusScope.of(context).unfocus();
    final AppNotice? before = widget.controller.notice;
    final bool signedIn = await widget.controller.signIn(
      email: _email.text.trim(),
      password: _password.text,
      onCredentialsAccepted: _offerToPasswordManager,
      confirmChallenge: emailChallengePrompt(context, login: true),
    );
    if (!mounted) return;
    // A sign-in that could not start leaves an older notice in place.
    final AppNotice? after = widget.controller.notice;
    // Accepted credentials whose account could not be read are no refusal: the
    // restoration page, which replaces this one, shows that notice.
    if (!signedIn &&
        !identical(after, before) &&
        !widget.controller.hasPendingAccountRestoration) {
      _refusal = after;
    }
  }

  /// Once the server accepted them, while this form is still shown: a
  /// guest's separate login removes it before signIn returns.
  void _offerToPasswordManager() {
    if (mounted) TextInput.finishAutofillContext();
  }

  void _resetPassword() {
    if (_canStart) _showPasswordResetSheet(context, widget.controller);
  }

  void _openGoogle({bool apple = false}) {
    if (!_canStart) return;
    openGoogleAuthentication(
      context,
      widget.controller,
      GoogleAuthPurpose.authenticate,
      apple: apple,
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return _login(context);
  }

  Widget _login(BuildContext context) => PopScope<Object?>(
    onPopInvokedWithResult: (bool didPop, _) {
      final AppNotice? refusal = _refusal;
      if (didPop && refusal != null) widget.controller.retireNotice(refusal);
    },
    child: AutofillGroup(
      // Leaving never offers what the form holds (a refused password, one
      // never sent): accepted credentials were offered on acceptance.
      onDisposeAction: AutofillContextAction.cancel,
      child: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            if (widget.controller.appleAuth != null) ...[
              AppleSignInButton(
                key: const ValueKey('auth-apple'),
                onPressed: widget.busy ? null : () => _openGoogle(apple: true),
              ),
              if (DeviceProfile.of(context).supportsGoogleSignIn)
                const SizedBox(height: 12)
              else
                const GoogleAuthMethodsDivider(),
            ],
            if (DeviceProfile.of(context).supportsGoogleSignIn) ...[
              GoogleSignInButton(
                key: const ValueKey('auth-google'),
                onPressed: widget.busy ? null : _openGoogle,
              ),
              const GoogleAuthMethodsDivider(),
            ],
            TextFormField(
              key: const ValueKey('auth-login-email'),
              controller: _email,
              enabled: !widget.busy,
              keyboardType: TextInputType.emailAddress,
              textDirection: TextDirection.ltr,
              autofillHints: const <String>[
                AutofillHints.username,
                AutofillHints.email,
              ],
              textInputAction: TextInputAction.next,
              decoration: InputDecoration(
                labelText: context.copy('form.email'),
              ),
              validator: (String? value) => _emailValidator(context, value),
              errorBuilder: buildValidationError,
            ),
            const SizedBox(height: 14),
            TextFormField(
              key: const ValueKey('auth-login-password'),
              controller: _password,
              enabled: !widget.busy,
              obscureText: _obscurePassword,
              // Shown or not, the keyboard neither corrects nor learns it.
              autocorrect: false,
              enableSuggestions: false,
              enableIMEPersonalizedLearning: false,
              keyboardType: _obscurePassword
                  ? null
                  : TextInputType.visiblePassword,
              autofillHints: const <String>[AutofillHints.password],
              textInputAction: TextInputAction.done,
              onFieldSubmitted: (_) => _submit(),
              decoration: InputDecoration(
                labelText: context.copy('form.password'),
                suffixIcon: IconButton(
                  tooltip: _obscurePassword
                      ? context.copy('form.showPassword')
                      : context.copy('form.hidePassword'),
                  onPressed: widget.busy
                      ? null
                      : () => setState(
                          () => _obscurePassword = !_obscurePassword,
                        ),
                  icon: Icon(
                    _obscurePassword
                        ? Icons.visibility_outlined
                        : Icons.visibility_off_outlined,
                  ),
                ),
              ),
              validator: (String? value) => value == null || value.isEmpty
                  ? context.copy('validation.required')
                  : null,
              errorBuilder: buildValidationError,
            ),
            const SizedBox(height: 18),
            FilledButton.icon(
              key: const ValueKey('auth-login-submit'),
              onPressed: widget.busy ? null : _submit,
              // Progress belongs to a sign-in; guest work only disables it.
              icon: widget.controller.isAuthenticating
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.arrow_forward),
              label: Text(context.copy('action.login')),
            ),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: TextButton(
                onPressed: widget.busy ? null : _resetPassword,
                child: Text(context.copy('action.forgotPassword')),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

Future<void> _showPasswordResetSheet(
  BuildContext context,
  VpnAppController controller,
) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  // The sheet stops above the keyboard, rather than going on behind it: the
  // field that opens it is then scrolled into view.
  builder: (BuildContext context) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
    child: _PasswordResetSheet(controller: controller),
  ),
);

class _PasswordResetSheet extends StatefulWidget {
  const _PasswordResetSheet({required this.controller});

  final VpnAppController controller;

  @override
  State<_PasswordResetSheet> createState() => _PasswordResetSheetState();
}

class _PasswordResetSheetState extends State<_PasswordResetSheet>
    with LocalizedFormValidation {
  final _card = GlobalKey();
  final TextEditingController _email = TextEditingController();
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  bool _sending = false;
  AppNotice? _notice;

  @override
  void dispose() {
    _email.clear();
    _email.dispose();
    super.dispose();
  }

  void _revealNotice() {
    final shown = _notice;
    if (shown == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || !identical(shown, _notice)) return;
      await _revealAuthNotice(_card);
    });
  }

  Future<void> _submit() async {
    if (!mounted ||
        _sending ||
        !FormPopScope.canSubmit(context) ||
        !validateForm(_formKey)) {
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _sending = true;
      _notice = null;
    });
    final AppNotice? before = widget.controller.notice;
    final bool sent = await widget.controller.requestPasswordReset(
      _email.text.trim(),
      confirmChallenge: emailChallengePrompt(context, login: false),
      onFailureRefined: (original, refined) {
        if (mounted &&
            identical(_notice, original) &&
            ModalRoute.of(context)?.isActive == true) {
          setState(() => _notice = refined);
          _revealNotice();
        }
      },
    );
    if (!mounted) return;
    final ModalRoute<Object?>? route = ModalRoute.of(context);
    if (route?.isCurrent != true) {
      // Another route covers the sheet, which is still open: it must accept
      // a new request. Its result stays on the authentication page, as it
      // does after a dismissal.
      if (route?.isActive == true) setState(() => _sending = false);
      return;
    }
    if (sent) {
      Navigator.of(context).pop();
    } else {
      final AppNotice? after = widget.controller.notice;
      setState(() {
        _sending = false;
        // A refused request leaves an older notice in place: never present it
        // as this result. Background guest work explains the refusal.
        _notice = !identical(after, before)
            ? after
            : widget.controller.isGuestActionBusy
            ? const AppNotice(
                titleKey: 'billing.title',
                messageKey: 'guest.serviceUnavailable',
              )
            : null;
      });
      _revealNotice();
      // The modal owns this failure while it is open. A response received
      // after dismissal stays on the authentication page instead.
      if (_notice != null && identical(widget.controller.notice, _notice)) {
        widget.controller.clearNotice();
      }
    }
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(24, 28, 24, 28),
      child: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: <Widget>[
            WholeWords(
              child: Text(
                context.copy('passwordReset.title'),
                style: Theme.of(context).textTheme.headlineSmall,
              ),
            ),
            const SizedBox(height: 8),
            Text(context.copy('passwordReset.description')),
            if (_notice case final shown?) ...<Widget>[
              const SizedBox(height: 16),
              NoticeCard(
                textAnchor: _card,
                notice: shown,
                onDismiss: () {
                  if (identical(_notice, shown)) setState(() => _notice = null);
                },
              ),
            ],
            const SizedBox(height: 20),
            TextFormField(
              controller: _email,
              enabled: !_sending,
              autofocus: true,
              keyboardType: TextInputType.emailAddress,
              textDirection: TextDirection.ltr,
              autofillHints: const <String>[AutofillHints.email],
              textInputAction: TextInputAction.send,
              onFieldSubmitted: (_) => _submit(),
              decoration: InputDecoration(
                labelText: context.copy('form.email'),
              ),
              validator: (String? value) => _emailValidator(context, value),
              errorBuilder: buildValidationError,
            ),
            const SizedBox(height: 18),
            FilledButton(
              onPressed: _sending ? null : _submit,
              child: Text(context.copy('passwordReset.send')),
            ),
          ],
        ),
      ),
    ),
  );
}

String? _emailValidator(BuildContext context, String? value) {
  final String candidate = value?.trim() ?? '';
  return RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(candidate)
      ? null
      : context.copy('validation.email');
}
