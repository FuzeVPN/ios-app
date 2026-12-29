import 'dart:async';

import 'package:flutter/material.dart';
import '../../app_controller.dart';
import '../../core/location_grouping.dart';
import '../../core/public_links.dart';
import '../../google_auth_controller.dart';
import '../../l10n/app_copy.dart';
import '../../l10n/translated_countries.dart';
import '../../widgets/external_link.dart';
import '../../widgets/fuze_brand.dart';
import '../../widgets/fuze_design.dart';
import '../../widgets/google_sign_in_button.dart';
import '../../widgets/validation_error.dart';

Future<void> openGoogleAuthentication(
  BuildContext context,
  VpnAppController controller,
  GoogleAuthPurpose purpose, {
  bool apple = false,
}) => Navigator.of(context).push<void>(
  MaterialPageRoute<void>(
    builder: (_) => GoogleAuthenticationPage(
      controller: controller,
      purpose: purpose,
      apple: apple,
    ),
  ),
);

/// Entry is an explicit provider-button action. No account prompt is shown by
/// Welcome, startup, settings refresh, or a background billing restoration.
class GoogleAuthenticationPage extends StatefulWidget {
  const GoogleAuthenticationPage({
    super.key,
    required this.controller,
    required this.purpose,
    this.apple = false,
  });
  final VpnAppController controller;
  final GoogleAuthPurpose purpose;
  final bool apple;

  @override
  State<GoogleAuthenticationPage> createState() =>
      _GoogleAuthenticationPageState();
}

/// How the page leaves. [closing] disables its actions while a cancellation
/// asked from it is in flight or confirmed, [popAllowed] lets the scheduled
/// pop through, and [finishing] means that the session is admitted.
enum _GoogleExit {
  /// No exit is under way.
  open(closing: false, popAllowed: false, finishing: false),

  /// A cancellation asked from this page, to leave or to start again, is in
  /// flight.
  cancelling(closing: true, popAllowed: false, finishing: false),

  /// The cancellation to leave is confirmed: the pop of this page is
  /// scheduled.
  cancelled(closing: true, popAllowed: true, finishing: false),

  /// The session is admitted: the return to the first page is scheduled.
  authenticated(closing: false, popAllowed: true, finishing: true),

  /// As [authenticated], with a cancellation asked from this page.
  authenticatedCancelling(closing: true, popAllowed: true, finishing: true);

  const _GoogleExit({
    required this.closing,
    required this.popAllowed,
    required this.finishing,
  });

  final bool closing;
  final bool popAllowed;
  final bool finishing;
}

/// A refused exit and the controller state it was reported in.
typedef _ExitFailure = ({String messageKey, GoogleAuthState state});

class _GoogleAuthenticationPageState extends State<GoogleAuthenticationPage>
    with LocalizedFormValidation {
  final _profileForm = GlobalKey<FormState>();
  final _proofForm = GlobalKey<FormState>();
  final _emailForm = GlobalKey<FormState>();
  final _formMessage = GlobalKey();
  final _password = TextEditingController();
  final _emailCode = TextEditingController();
  DateTime? _lastEmailDeadline;
  String? _country;
  bool _terms = false, _privacy = false, _showConsentErrors = false;
  bool _obscure = true;
  _GoogleExit _exit = _GoogleExit.open;
  // The state shown when the exit failed: any later state replaces the notice.
  _ExitFailure? _exitFailure;
  Timer? _retryTimer;
  String? _countryOrderLocale;
  List<String>? _countryOrder;

  GoogleAuthController get _auth => widget.apple
      ? widget.controller.appleAuth!
      : widget.controller.googleAuth;

  String _copy(String key, {Map<String, Object?> arguments = const {}}) {
    final label = context.copy(key, arguments: arguments);
    return widget.apple && key.startsWith('google.')
        ? label.replaceAll('Google', 'Apple')
        : label;
  }

  bool get _busy => _exit.closing || _auth.isBusy;
  bool get _canFinalize => !_busy && _auth.state.canFinalizeAt(_auth.now);
  bool get _canResend =>
      !_busy && _auth.state.canFinalizeAt(_auth.now, resend: true);

  // A cancellation asked from this page starts: its actions wait for it.
  void _cancelStarted() => _exit = _exit.finishing
      ? _GoogleExit.authenticatedCancelling
      : _GoogleExit.cancelling;

  // That cancellation ended and the page stays: an admitted session keeps
  // its scheduled return.
  void _cancelEnded() =>
      _exit = _exit.finishing ? _GoogleExit.authenticated : _GoogleExit.open;

  @override
  void initState() {
    super.initState();
    _auth.addListener(_changed);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(_auth.begin(widget.purpose));
      }
    });
  }

  void _changed() {
    if (!mounted) {
      return;
    }
    // Code replacement, including a delivery failure, can surface after
    // a failed cancellation. A cooldown refusal keeps the current entry.
    final state = _auth.state;
    final deadline = state.emailRetryAfter;
    if (deadline != _lastEmailDeadline) {
      _emailCode.clear();
    }
    _lastEmailDeadline = deadline;
    _scheduleRetryRefresh();
    final admitted =
        _auth.state.step == GoogleAuthStep.authenticated && !_exit.finishing;
    setState(() {
      if (admitted) {
        _exit = _exit.closing
            ? _GoogleExit.authenticatedCancelling
            : _GoogleExit.authenticated;
      }
    });
    if (admitted) {
      _password.clear();
      _emailCode.clear();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && ModalRoute.of(context)?.isCurrent == true) {
          Navigator.of(context).popUntil((route) => route.isFirst);
        }
      });
    } else if (!_auth.isBusy && state.formStep && state.messageKey != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !identical(state, _auth.state)) return;
        final message = _formMessage.currentContext;
        if (message != null) unawaited(Scrollable.ensureVisible(message));
      });
    }
  }

  void _scheduleRetryRefresh() {
    _retryTimer?.cancel();
    final now = _auth.now;
    final retryAfter = _auth.state.retryAfter;
    final countdownShown =
        _auth.state.securityChallengeRequired || _auth.state.formStep;
    // While finalization waits, refresh each time the countdown changes.
    DateTime? countdownTick;
    if (countdownShown && retryAfter != null && retryAfter.isAfter(now)) {
      final fraction =
          retryAfter.difference(now).inMicroseconds %
          Duration.microsecondsPerSecond;
      countdownTick = now.add(
        Duration(
          microseconds: fraction == 0
              ? Duration.microsecondsPerSecond
              : fraction,
        ),
      );
    }
    final deadlines =
        [
              retryAfter,
              _auth.state.emailRetryAfter,
              _auth.state.challengeExpiresAt,
              _auth.resumeUntil,
              countdownTick,
            ]
            .whereType<DateTime>()
            .where((deadline) => deadline.isAfter(now))
            .toList()
          ..sort();
    if (deadlines.isEmpty) return;
    _retryTimer = Timer(deadlines.first.difference(now), () {
      if (mounted) {
        _auth.expireSecurityChallenge();
        setState(() {});
        _scheduleRetryRefresh();
      }
    });
  }

  @override
  void dispose() {
    _retryTimer?.cancel();
    _auth.removeListener(_changed);
    _password.clear();
    _emailCode.clear();
    _password.dispose();
    _emailCode.dispose();
    super.dispose();
  }

  Future<void> _leave() async {
    if (_exit.closing) {
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _cancelStarted();
      _exitFailure = null;
    });
    final cancelled = await _auth.cancel();
    if (!mounted) {
      return;
    }
    if (_exit.finishing) {
      return;
    }
    if (!cancelled) {
      setState(() {
        _cancelEnded();
        _exitFailure = (messageKey: 'google.cancelFailed', state: _auth.state);
      });
      return;
    }
    setState(() => _exit = _GoogleExit.cancelled);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          !_exit.finishing &&
          ModalRoute.of(context)?.isCurrent == true) {
        Navigator.of(context).pop();
      }
    });
  }

  Future<void> _completeProfile() async {
    if (!_canFinalize) return;
    final valid = validateForm(_profileForm);
    if (!valid || !_terms || !_privacy) {
      setState(() => _showConsentErrors = true);
      return;
    }
    FocusScope.of(context).unfocus();
    await _auth.completeProfile(
      countryCode: _country!,
      termsAccepted: _terms,
      privacyAccepted: _privacy,
    );
  }

  Future<void> _provePassword() async {
    if (!_canFinalize) return;
    if (!validateForm(_proofForm)) return;
    FocusScope.of(context).unfocus();
    await _auth.linkWithPassword(_password.text);
  }

  Future<void> _confirmEmail() async {
    if (!_canFinalize) return;
    if (!validateForm(_emailForm)) return;
    FocusScope.of(context).unfocus();
    await _auth.confirmEmailLink(_emailCode.text.trim());
  }

  Future<void> _solveSecurityChallenge() async {
    FocusScope.of(context).unfocus();
    await _auth.solveSecurityChallenge(
      title: _copy('google.challengeTitle'),
      cancelLabel: _copy('action.cancel'),
    );
  }

  Future<void> _restart() async {
    if (_exit.closing) {
      return;
    }
    // Leaving meanwhile would ask the controller for a second cancellation,
    // which it refuses at once: Back and Cancel wait for this one.
    setState(_cancelStarted);
    final cancelled = await _auth.cancel();
    if (!mounted) {
      return;
    }
    if (!cancelled) {
      setState(() {
        _cancelEnded();
        _exitFailure = (messageKey: 'google.cancelFailed', state: _auth.state);
      });
      return;
    }
    _password.clear();
    _emailCode.clear();
    setState(() {
      _cancelEnded();
      _exitFailure = null;
      _country = null;
      _terms = false;
      _privacy = false;
      _showConsentErrors = false;
    });
    await _auth.begin(widget.purpose);
  }

  @override
  Widget build(BuildContext context) {
    final state = _auth.state;
    final busy = _busy;
    final profileStep = state.profileStep;
    final formStep = state.formStep;
    final retryAfter = state.retryAfter;
    final retryWait = state.retryWaitAt(_auth.now);
    final retryPending = retryWait != null;
    // A failed exit is reported until the controller publishes a newer state.
    final exitFailure = _exitFailure;
    final exitMessage =
        exitFailure != null && identical(state, exitFailure.state)
        ? exitFailure.messageKey
        : null;
    final challengeBlocked = state.block == GoogleAuthBlock.securityChallenge;
    // The controller publishes retryAfter only while it is in force, so a
    // passed deadline marks the limit message of this very state as stale.
    // A new refusal without delay publishes none and stays visible.
    final staleLimit =
        state.messageKey == 'google.rateLimited' &&
        (formStep || challengeBlocked) &&
        retryAfter != null &&
        !retryPending;
    final stateMessage = staleLimit
        ? (challengeBlocked ? 'google.challengeRequired' : null)
        : _auth.recoveryMessage;
    final message = exitMessage ?? stateMessage;
    final challengeAction =
        !busy &&
        state.securityChallengeRequired &&
        state.messageKey != 'google.expired' &&
        state.block != GoogleAuthBlock.intentMismatch;
    final retrySeconds =
        retryWait != null && !busy && (formStep || challengeAction)
        ? (retryWait.inMicroseconds / Duration.microsecondsPerSecond).ceil()
        : null;
    return PopScope<void>(
      canPop: _exit.popAllowed,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          unawaited(_leave());
        }
      },
      child: Scaffold(
        key: const ValueKey('google-auth-page'),
        appBar: AppBar(
          leading: BackButton(onPressed: _exit.closing ? null : _leave),
          title: const FuzeBrand(emblemSize: 28),
        ),
        body: SafeArea(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 560),
              child: _scrollableForm(
                children: [
                  FuzePageHeader(
                    compact:
                        MediaQuery.sizeOf(context).width < 360 ||
                        MediaQuery.textScalerOf(context).scale(1) > 1.5,
                    title: _copy(
                      profileStep
                          ? 'google.settingUp'
                          : state.step == GoogleAuthStep.linkRequired
                          ? 'google.linkTitle'
                          : 'google.title',
                    ),
                    description: profileStep
                        ? _copy(
                            widget.purpose == GoogleAuthPurpose.claim
                                ? 'google.claimDescription'
                                : 'google.profileDescription',
                          )
                        : state.step == GoogleAuthStep.linkRequired
                        ? _copy('google.linkDescription')
                        : null,
                  ),
                  if (state.context?.email case final String email
                      when email.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 20),
                      child: Text(
                        email,
                        key: const ValueKey('google-selected-email'),
                        textDirection: TextDirection.ltr,
                        style: Theme.of(context).textTheme.bodyLarge,
                      ),
                    ),
                  if (message != null || retrySeconds != null) ...[
                    FuzePanel(
                      key: _formMessage,
                      tone: FuzePanelTone.wash,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (message != null)
                            Semantics(
                              // Two immediate refusals can have the same text.
                              key: ObjectKey(state),
                              container: true,
                              liveRegion: true,
                              child: Text(
                                _copy(
                                  message,
                                  arguments: state.messageArguments,
                                ),
                              ),
                            ),
                          if (message != null && retrySeconds != null)
                            const SizedBox(height: 8),
                          // Not a live region: it changes every second.
                          if (retrySeconds != null)
                            Text(
                              _copy(
                                'notice.retryAfter',
                                arguments: {'seconds': retrySeconds},
                              ),
                              key: const ValueKey('google-retry-countdown'),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),
                  ],
                  if (challengeAction) ...[
                    OutlinedButton(
                      key: const ValueKey('google-solve-challenge'),
                      onPressed: retryPending ? null : _solveSecurityChallenge,
                      child: Text(
                        _copy('google.solveChallenge'),
                        textAlign: TextAlign.center,
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],
                  if (busy)
                    Semantics(
                      liveRegion: true,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              _copy(
                                state.step == GoogleAuthStep.selectingAccount
                                    ? 'google.selecting'
                                    : 'google.verifying',
                              ),
                            ),
                          ),
                        ],
                      ),
                    )
                  else if (state.block != null)
                    const SizedBox.shrink()
                  else if (profileStep)
                    _profile(context)
                  else if (state.step == GoogleAuthStep.linkRequired)
                    _proof(context)
                  else if (state.step == GoogleAuthStep.uncertain &&
                      _auth.canResume) ...[
                    FilledButton(
                      key: const ValueKey('google-resume'),
                      onPressed: _auth.resume,
                      child: Text(
                        _copy('google.resume'),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ] else if (state.step == GoogleAuthStep.failure ||
                      state.step == GoogleAuthStep.idle) ...[
                    if (widget.apple)
                      AppleSignInButton(
                        key: const ValueKey('apple-restart'),
                        onPressed: _restart,
                      )
                    else
                      GoogleSignInButton(
                        key: const ValueKey('google-restart'),
                        onPressed: _restart,
                      ),
                  ],
                  const SizedBox(height: 20),
                  TextButton(
                    key: const ValueKey('google-cancel'),
                    onPressed: _exit.closing ? null : _leave,
                    child: Text(
                      _copy(
                        widget.purpose == GoogleAuthPurpose.claim
                            ? 'guest.skip'
                            : 'action.cancel',
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  // Keep the entire short form mounted. At large text sizes a lazy list can
  // discard the message above the controls before it can be revealed.
  Widget _scrollableForm({required List<Widget> children}) =>
      SingleChildScrollView(
        key: const ValueKey('google-auth-scroll'),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      );

  Widget _profile(BuildContext context) {
    final locale = Localizations.localeOf(context).toLanguageTag();
    final translated = translatedCountryNames[locale];
    final names = translated ?? translatedCountryNames['en']!;
    // CLDR also contains reserved regions; XK is accepted by the API.
    const excluded = {
      'AC',
      'CP',
      'CQ',
      'DG',
      'EA',
      'EU',
      'EZ',
      'IC',
      'QO',
      'TA',
      'UN',
      'XA',
      'XB',
      'ZZ',
    };
    // Same alphabet as Locations: accents never move a country after Z.
    if (_countryOrderLocale != locale) {
      _countryOrderLocale = locale;
      _countryOrder = sortedByLocalizedLabel(
        names.keys.where(
          (code) =>
              RegExp(r'^[A-Z]{2}$').hasMatch(code) && !excluded.contains(code),
        ),
        (code) => names[code]!,
        languageCode: translated == null ? 'en' : locale,
        tieBreak: (a, b) => a.compareTo(b),
      );
    }
    final codes = _countryOrder!;
    return Form(
      key: _profileForm,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DropdownButtonFormField<String>(
            key: const ValueKey('google-country'),
            initialValue: _country,
            isExpanded: true,
            itemHeight: null,
            menuMaxHeight: MediaQuery.sizeOf(context).height * .55,
            decoration: InputDecoration(labelText: _copy('google.country')),
            items: codes
                .map(
                  (code) =>
                      DropdownMenuItem(value: code, child: Text(names[code]!)),
                )
                .toList(),
            onChanged: (value) => setState(() => _country = value),
            validator: (value) =>
                value == null ? _copy('validation.country') : null,
            errorBuilder: buildValidationError,
          ),
          const SizedBox(height: 20),
          _consent(context, terms: true),
          _consent(context, terms: false),
          const SizedBox(height: 20),
          FilledButton(
            key: const ValueKey('google-profile-submit'),
            onPressed: _canFinalize ? _completeProfile : null,
            child: Text(
              _copy('action.createMyAccount'),
              textAlign: TextAlign.center,
            ),
          ),
        ],
      ),
    );
  }

  Widget _consent(BuildContext context, {required bool terms}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Checkbox(
          key: ValueKey(
            terms ? 'google-terms-consent' : 'google-privacy-consent',
          ),
          value: terms ? _terms : _privacy,
          semanticLabel:
              '${_copy(terms ? 'auth.termsPrefix' : 'auth.privacyPrefix')}${_copy(terms ? 'auth.termsLink' : 'auth.privacyLink')}',
          onChanged: (value) => setState(() {
            if (terms) {
              _terms = value ?? false;
            } else {
              _privacy = value ?? false;
            }
          }),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_copy(terms ? 'auth.termsPrefix' : 'auth.privacyPrefix')),
              TextButton(
                key: ValueKey(
                  terms ? 'google-terms-link' : 'google-privacy-link',
                ),
                onPressed: () => openExternalLink(
                  context,
                  terms
                      ? PublicLinks.terms(Localizations.localeOf(context))
                      : PublicLinks.privacy(Localizations.localeOf(context)),
                ),
                child: Text(
                  _copy(terms ? 'auth.termsLink' : 'auth.privacyLink'),
                  textAlign: TextAlign.start,
                ),
              ),
              if (_showConsentErrors && !(terms ? _terms : _privacy))
                Semantics(
                  liveRegion: true,
                  child: Text(
                    _copy('auth.consentRequired'),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    ),
  );

  Widget _proof(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      if (!_auth.state.emailRequested) ...[
        Form(
          key: _proofForm,
          child: TextFormField(
            key: const ValueKey('google-fuze-password'),
            controller: _password,
            obscureText: _obscure,
            autocorrect: false,
            enableSuggestions: false,
            enableIMEPersonalizedLearning: false,
            keyboardType: _obscure ? null : TextInputType.visiblePassword,
            autofillHints: const [AutofillHints.password],
            decoration: InputDecoration(
              labelText: _copy('google.password'),
              suffixIcon: IconButton(
                tooltip: _copy(
                  _obscure ? 'form.showPassword' : 'form.hidePassword',
                ),
                onPressed: () => setState(() => _obscure = !_obscure),
                icon: Icon(
                  _obscure
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                ),
              ),
            ),
            validator: (value) => value == null || value.isEmpty
                ? _copy('validation.required')
                : null,
            errorBuilder: buildValidationError,
            textInputAction: TextInputAction.done,
            onFieldSubmitted: (_) => _provePassword(),
          ),
        ),
        const SizedBox(height: 20),
        FilledButton(
          key: const ValueKey('google-password-confirm'),
          onPressed: _canFinalize ? _provePassword : null,
          child: Text(_copy('google.linkAccount'), textAlign: TextAlign.center),
        ),
      ],
      if (_auth.state.emailRequested || _auth.resumedLink) ...[
        if (_auth.state.emailRequested) Text(_copy('google.emailInstructions')),
        const SizedBox(height: 16),
        Form(
          key: _emailForm,
          child: TextFormField(
            key: const ValueKey('google-email-code'),
            controller: _emailCode,
            decoration: InputDecoration(labelText: _copy('google.emailCode')),
            textDirection: TextDirection.ltr,
            autocorrect: false,
            enableSuggestions: false,
            keyboardType: TextInputType.visiblePassword,
            textCapitalization: TextCapitalization.characters,
            validator: (value) => value == null || value.trim().isEmpty
                ? _copy('validation.required')
                : null,
            errorBuilder: buildValidationError,
            textInputAction: TextInputAction.done,
            onFieldSubmitted: (_) => _confirmEmail(),
          ),
        ),
        const SizedBox(height: 20),
        FilledButton(
          key: const ValueKey('google-email-confirm'),
          onPressed: _canFinalize ? _confirmEmail : null,
          child: Text(
            _copy('google.confirmEmail'),
            textAlign: TextAlign.center,
          ),
        ),
      ],
      const SizedBox(height: 12),
      OutlinedButton(
        key: const ValueKey('google-email-request'),
        onPressed: _canResend ? _auth.requestEmailLink : null,
        child: Text(_copy('google.requestEmail'), textAlign: TextAlign.center),
      ),
    ],
  );
}
