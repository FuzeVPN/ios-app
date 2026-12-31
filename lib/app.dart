import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_controller.dart';
import 'app_theme.dart';
import 'core/api_client.dart';
import 'core/apple_credentials.dart';
import 'core/device_profile.dart';
import 'core/diagnostics.dart';
import 'core/google_credentials.dart';
import 'core/ios_services.dart';
import 'core/platform_features.dart';
import 'core/play_billing.dart';
import 'features/auth/welcome_page.dart';
import 'features/home/home_shell.dart';
import 'l10n/app_copy.dart';
import 'l10n/app_formats.dart';
import 'l10n/app_languages.dart';
import 'l10n/app_localization_delegates.dart';
import 'l10n/generated/app_localizations.dart';
import 'native_vpn_bridge.dart';
import 'play_billing_bridge.dart';
import 'widgets/fuze_brand.dart';
import 'widgets/fuze_design.dart';
import 'widgets/language_settings.dart';
import 'widgets/notice_card.dart';
import 'widgets/remote_focus.dart';
import 'widgets/television_remote.dart';
import 'widgets/third_party_notices.dart';
import 'widgets/vpn_disclosure_dialog.dart';

class FuzeVpnApp extends StatefulWidget {
  const FuzeVpnApp({
    super.key,
    this.controller,
    this.autoInitialize = true,
    this.device = DeviceProfile.handheld,
    this.debugApi,
  });

  final VpnAppController? controller;
  final bool autoInitialize;
  final DeviceProfile device;
  final Uri? debugApi;

  @override
  State<FuzeVpnApp> createState() => _FuzeVpnAppState();
}

class _FuzeVpnAppState extends State<FuzeVpnApp> with WidgetsBindingObserver {
  late final VpnAppController _controller;
  late final bool _ownsController;
  ApiHttpTransport? _transport;
  var _navigatorKey = GlobalKey<NavigatorState>();
  _RootScope? _navigatorScope;
  bool _pendingSettled = false;

  /// What owns the whole screen: a mandatory cleanup replaces the application
  /// and its routes.
  _RootScope get _rootScope => _controller.sessionTermination != null
      ? _RootScope.sessionCleanup
      : _controller.openVpnRevocation != null
      ? _RootScope.openVpnCleanup
      : _RootScope.app;

  /// A pending account restoration is owned by the restoration page, whatever
  /// produced it: a sign-in accepted by the server, or an automatic guest
  /// admission on resume. Once it appears and settles, drop the routes that
  /// would hide it.
  bool get _pendingRestorationSettled =>
      _controller.hasPendingAccountRestoration &&
      !_controller.isRestoringAccount &&
      !_controller.isAuthenticating;

  void _revealPendingRestoration() {
    // Cleanup can start and finish between two frames. Invalidate the old
    // routes as soon as it starts, even if its page is never rendered.
    if (_navigatorScope == _RootScope.app && _rootScope != _RootScope.app) {
      _navigatorScope = null;
    }
    final bool settled = _pendingRestorationSettled;
    final bool appeared = settled && !_pendingSettled;
    _pendingSettled = settled;
    if (!appeared) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_controller.hasPendingAccountRestoration) return;
      _navigatorKey.currentState?.popUntil((route) => route.isFirst);
    });
  }

  GlobalKey<NavigatorState> _currentNavigatorKey() {
    final scope = _rootScope;
    if (_navigatorScope != scope) {
      _navigatorScope = scope;
      _navigatorKey = GlobalKey<NavigatorState>();
    }
    return _navigatorKey;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _registerBundledLicenses();
    _ownsController = widget.controller == null;
    if (_ownsController) {
      final NativeVpnBridge bridge = NativeVpnBridge(
        confirmVpnUse: () async {
          final context = _navigatorKey.currentContext;
          if (!mounted || context == null) return false;
          final accepted = await showVpnDisclosureDialog(context);
          return mounted && context.mounted && accepted;
        },
      );
      final NativeSecureStore store = NativeSecureStore(bridge);
      // One transport for both: diagnostics reuse the API's connections, and
      // those of a stopped tunnel are dropped for both.
      final transport = _transport = IoApiHttpTransport();
      final ApiClient api = ApiClient(
        baseUri: kDebugMode ? widget.debugApi : null,
        transport: transport,
      );
      final google = !PlatformFeatures.isIos || IosServices.googleSignIn
          ? NativeGoogleCredentialGateway()
          : null;
      final apple = PlatformFeatures.isIos && IosServices.appleSignIn
          ? NativeAppleCredentialGateway()
          : null;
      _controller = VpnAppController(
        api: api,
        sessionStore: store,
        preferences: bridge,
        tunnel: bridge,
        // Fire TV has no Google Play: an account subscribed elsewhere signs in.
        billingGateway:
            widget.device.amazon ||
                (PlatformFeatures.isIos && !IosServices.appStore)
            ? const UnavailablePlayBillingGateway.otherStore()
            : NativePlayBillingGateway(),
        googleGateway: google,
        googlePendingStore: google,
        appleGateway: apple,
        applePendingStore: apple,
        diagnostics: DiagnosticService(
          transport: transport,
          baseUri: api.baseUri,
        ),
      );
    } else {
      _controller = widget.controller!;
    }
    _pendingSettled = _pendingRestorationSettled;
    _controller.addListener(_revealPendingRestoration);
    if (widget.autoInitialize) unawaited(_controller.initialize());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller.removeListener(_revealPendingRestoration);
    if (_ownsController) _controller.dispose();
    _transport?.close();
    super.dispose();
  }

  @override
  void didChangeLocales(List<Locale>? locales) => setState(() {});

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _controller.billing.onAppLifecycleResumed();
      unawaited(_controller.onAppResumed());
    } else {
      final hidden = state != AppLifecycleState.inactive;
      // Billing restores on return only after the app really left the screen.
      _controller.billing.onAppLifecycleLeft(hidden: hidden);
      _controller.onAppPaused(hidden: hidden);
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _controller,
    builder: (BuildContext context, Widget? child) => MaterialApp(
      navigatorKey: _currentNavigatorKey(),
      // Dismiss account dialogs too when the mandatory cleanup screen takes over.
      key: ValueKey<String>(_rootScope.key),
      onGenerateTitle: (BuildContext context) =>
          AppLocalizations.of(context).appTitle,
      debugShowCheckedModeBanner: false,
      locale: _controller.locale,
      supportedLocales: AppLanguages.supportedLocales,
      localeListResolutionCallback: AppLanguages.resolve,
      localizationsDelegates: AppLocalizationDelegates.all,
      theme: FuzeVpnTheme.light(),
      darkTheme: FuzeVpnTheme.dark(),
      themeMode: _controller.themeMode,
      builder: (context, child) => FormattingLocale(
        locale: AppLanguages.formattingLocale(
          Localizations.localeOf(context),
          WidgetsBinding.instance.platformDispatcher.locales,
        ),
        child: AnnotatedRegion<SystemUiOverlayStyle>(
          value: FuzeVpnTheme.systemUiOverlayStyle(
            Theme.of(context).brightness,
          ),
          child: DeviceProfileScope(
            profile: widget.device,
            child: RemoteFocusHighlight(
              child: widget.device.television
                  ? _TelevisionSafeArea(child: TelevisionRemote(child: child!))
                  : child!,
            ),
          ),
        ),
      ),
      home: switch (_rootScope) {
        _RootScope.sessionCleanup => _SessionTerminationPage(
          controller: _controller,
        ),
        _RootScope.openVpnCleanup => _OpenVpnRevocationPage(
          controller: _controller,
        ),
        _RootScope.app =>
          _controller.isInitializing
              ? _StartupPage(controller: _controller)
              : _controller.hasPendingAccountRestoration
              ? _AccountRestorationPage(controller: _controller)
              : _controller.canShowHome
              ? HomeShell(controller: _controller)
              : WelcomePage(controller: _controller),
      },
    ),
  );
}

/// Keeps the app inside the area every TV shows: 5% of the width and height
/// stay empty, as Android TV recommends, in the app's background colour.
class _TelevisionSafeArea extends StatelessWidget {
  const _TelevisionSafeArea({required this.child});

  final Widget child;

  static const EdgeInsets margins = EdgeInsets.symmetric(
    horizontal: 48,
    vertical: 27,
  );

  @override
  Widget build(BuildContext context) {
    final MediaQueryData media = MediaQuery.of(context);
    final Size size = media.size;
    return ColoredBox(
      color: Theme.of(context).scaffoldBackgroundColor,
      child: Padding(
        padding: margins,
        child: MediaQuery(
          data: media.copyWith(
            size: Size(
              (size.width - margins.horizontal).clamp(0, size.width),
              (size.height - margins.vertical).clamp(0, size.height),
            ),
            padding: EdgeInsets.zero,
            viewPadding: EdgeInsets.zero,
          ),
          child: child,
        ),
      ),
    );
  }
}

/// The three owners of the whole screen, each with its own navigator: [key]
/// keys the application, so a change of owner drops the previous routes.
enum _RootScope {
  sessionCleanup('session-cleanup'),
  openVpnCleanup('openvpn-cleanup'),
  app('app');

  const _RootScope(this.key);
  final String key;
}

/// Something of this app to stop: a tunnel (or one that may still run), or a
/// VPN host native code keeps without one. An error that left neither has
/// nothing to stop.
bool _hasTunnelToStop(VpnAppController controller) {
  final VpnRuntimePhase phase = controller.presentedTunnelPhase;
  return phase != VpnRuntimePhase.idle &&
      !(phase == VpnRuntimePhase.error &&
          controller.tunnelState.noTunnelLeft &&
          !controller.canStopHostWithoutTunnel);
}

/// The tunnel's state on a page shown before any account is open.
class _TunnelStatus extends StatelessWidget {
  const _TunnelStatus({required this.phase, required this.textKey});

  final VpnRuntimePhase phase;
  final Key textKey;

  @override
  Widget build(BuildContext context) => FuzePanel(
    tone: FuzePanelTone.wash,
    padding: const EdgeInsets.all(14),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(
          Icons.shield_outlined,
          size: 20,
          color: Theme.of(context).colorScheme.secondary,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            context.copy(switch (phase) {
              VpnRuntimePhase.connected => 'status.connected',
              VpnRuntimePhase.idle => 'status.idle',
              VpnRuntimePhase.disconnecting => 'status.disconnecting',
              VpnRuntimePhase.error => 'status.error',
              _ => 'status.connecting',
            }),
            key: textKey,
          ),
        ),
      ],
    ),
  );
}

/// Stops the tunnel [_hasTunnelToStop] found, without an open account.
class _TunnelStopButton extends StatelessWidget {
  const _TunnelStopButton({required this.controller, required this.buttonKey});

  final VpnAppController controller;
  final Key buttonKey;

  @override
  Widget build(BuildContext context) {
    final bool compact =
        MediaQuery.sizeOf(context).width < 360 &&
        MediaQuery.textScalerOf(context).scale(16) > 24;
    return OutlinedButton.icon(
      key: buttonKey,
      style: compact
          ? OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 14),
            )
          : null,
      onPressed:
          controller.presentedTunnelPhase == VpnRuntimePhase.disconnecting
          ? null
          : controller.requestUserDisconnect,
      icon: compact ? null : const Icon(Icons.link_off),
      label: Text(
        context.copy('connection.disconnect'),
        textAlign: TextAlign.center,
      ),
    );
  }
}

class _AccountRestorationPage extends StatelessWidget {
  const _AccountRestorationPage({required this.controller});

  final VpnAppController controller;

  String _offlineProtocol(BuildContext context) =>
      switch (controller.protocolPreference) {
        ProtocolPreference.automatic => context.copy(
          'connection.protocolAutomatic',
        ),
        ProtocolPreference.wireGuard => 'WireGuard',
        ProtocolPreference.amneziaWg => 'AmneziaWG',
        ProtocolPreference.stealth => context.copy(
          'connection.protocolStealth',
        ),
        ProtocolPreference.openVpn => 'OpenVPN',
      };

  @override
  Widget build(BuildContext context) {
    return _ApplicationStateFrame(
      key: const ValueKey('account-restoration-page'),
      title: context.copy('accountRestoration.title'),
      message: context.copy('accountRestoration.message'),
      icon: Icons.manage_accounts_outlined,
      headerAction: LanguageSettings(
        key: const ValueKey('restoration-language-settings'),
        locale: controller.locale,
        onChanged: controller.setLocale,
        compact: true,
      ),
      children: [
        _TunnelStatus(
          phase: controller.presentedTunnelPhase,
          textKey: const ValueKey('restoration-vpn-status'),
        ),
        const SizedBox(height: 20),
        if (controller.offlinePreparedTarget case final target?) ...[
          Text(
            '${target.locationName} · ${_offlineProtocol(context)}',
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            key: const ValueKey('restoration-connect-vpn'),
            onPressed: controller.connectOfflinePrepared,
            icon: const Icon(Icons.shield_outlined),
            label: Text(context.copy('connection.connect')),
          ),
          const SizedBox(height: 12),
        ],
        FilledButton.icon(
          key: const ValueKey('retry-account-restoration'),
          // A running guest recovery or its Retry-After delay owns the retry.
          onPressed:
              controller.isRestoringAccount ||
                  controller.isConnecting ||
                  controller.isGuestActionBusy
              ? null
              : controller.retryAccountRestoration,
          icon: controller.isRestoringAccount
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.refresh),
          label: Text(context.copy('action.retry')),
        ),
        if (controller.isGuestActionBusy &&
            controller.guestRetryAfter != null) ...[
          const SizedBox(height: 8),
          _RetryCountdown(deadline: controller.guestRetryAfter!),
        ],
        if (_hasTunnelToStop(controller)) ...[
          const SizedBox(height: 12),
          _TunnelStopButton(
            controller: controller,
            buttonKey: const ValueKey('restoration-disconnect-vpn'),
          ),
        ],
        // A TV has no VPN settings to open.
        if (controller.supportsSystemProtectionSettings &&
            !DeviceProfile.of(context).television) ...[
          const SizedBox(height: 8),
          TextButton(
            onPressed: controller.openSystemVpnSettings,
            child: Text(context.copy('protection.openSettings')),
          ),
        ],
        const SizedBox(height: 8),
        TextButton(
          key: const ValueKey('restoration-sign-out'),
          onPressed: controller.signOut,
          child: Text(context.copy('settings.signOut')),
        ),
        if (controller.notice != null) ...[
          const SizedBox(height: 16),
          NoticeCard.fromController(controller),
        ],
      ],
    );
  }
}

/// Remaining guest Retry-After delay, refreshed every second.
class _RetryCountdown extends StatefulWidget {
  const _RetryCountdown({required this.deadline});

  final DateTime deadline;

  @override
  State<_RetryCountdown> createState() => _RetryCountdownState();
}

class _RetryCountdownState extends State<_RetryCountdown> {
  late final Timer _tick;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _tick.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final int milliseconds = widget.deadline
        .difference(DateTime.now())
        .inMilliseconds;
    // Not a live region: it changes every second.
    return Text(
      context.copy(
        'notice.retryAfter',
        arguments: <String, Object?>{
          'seconds': ((milliseconds + 999) ~/ 1000).clamp(
            1,
            ApiRetryAfter.maximumSeconds,
          ),
        },
      ),
      key: const ValueKey('restoration-retry-countdown'),
      textAlign: TextAlign.center,
    );
  }
}

class _OpenVpnRevocationPage extends StatelessWidget {
  const _OpenVpnRevocationPage({required this.controller});
  final VpnAppController controller;
  @override
  Widget build(BuildContext context) {
    final result = controller.openVpnRevocation!;
    return _ApplicationStateFrame(
      title: context.copy('openvpnCleanup.title'),
      message: context.copy(
        result.inProgress
            ? 'openvpnCleanup.working'
            : result.tunnelStopped
            ? 'openvpnCleanup.cleanupFailed'
            : 'openvpnCleanup.stopFailed',
      ),
      icon: Icons.security_outlined,
      children: [
        if (result.inProgress)
          const _StatePageProgress()
        else
          FilledButton.icon(
            onPressed: controller.retryOpenVpnRevocation,
            icon: const Icon(Icons.refresh),
            label: Text(
              context.copy(
                result.tunnelStopped
                    ? 'session.retryCleanup'
                    : 'session.retryStop',
              ),
            ),
          ),
        if (result.stopError != null || result.storageError != null) ...[
          const SizedBox(height: 16),
          _StatePageErrorDetails(
            text: [
              result.stopError,
              result.storageError,
            ].whereType<String>().join(' · '),
          ),
        ],
      ],
    );
  }
}

class _SessionTerminationPage extends StatelessWidget {
  const _SessionTerminationPage({required this.controller});
  final VpnAppController controller;

  Future<void> _confirmReset(BuildContext context) async {
    final failed = controller.sessionTermination;
    if (failed == null || !controller.canResetCorruptStorage) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        scrollable: true,
        title: Text(dialog.copy('session.resetStorage')),
        content: Text(dialog.copy('session.resetStorageWarning')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog, false),
            child: Text(dialog.copy('action.cancel')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(dialog).colorScheme.error,
              foregroundColor: Theme.of(dialog).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(dialog.copy('session.resetStorage')),
          ),
        ],
      ),
    );
    if (context.mounted && confirmed == true) {
      await controller.resetCorruptStorage(failed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final result = controller.sessionTermination!;
    final bool stopPending = !result.tunnelStopped;
    return _ApplicationStateFrame(
      title: context.copy('session.endingTitle'),
      message: context.copy(
        result.inProgress
            ? 'session.ending'
            : stopPending
            ? 'session.stopFailed'
            : 'session.cleanupFailed',
      ),
      icon: Icons.logout,
      children: <Widget>[
        if (controller.deletionCleanupNotice case final deletion?) ...[
          Semantics(
            container: true,
            liveRegion: true,
            child: Text(context.copy(deletion.messageKey)),
          ),
          const SizedBox(height: 16),
        ],
        if (PlatformFeatures.supportsSystemProtection) ...[
          FuzePanel(
            tone: FuzePanelTone.wash,
            padding: const EdgeInsets.all(14),
            child: Text(
              context.copy('session.systemProtectionNote'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
          const SizedBox(height: 20),
        ],
        if (result.inProgress)
          const _StatePageProgress()
        else
          FilledButton.icon(
            onPressed: () =>
                controller.retrySessionTermination(expected: result),
            icon: const Icon(Icons.refresh),
            label: Text(
              context.copy(
                stopPending ? 'session.retryStop' : 'session.retryCleanup',
              ),
            ),
          ),
        if (controller.canResetCorruptStorage) ...[
          const SizedBox(height: 8),
          TextButton(
            onPressed: () => _confirmReset(context),
            child: Text(context.copy('session.resetStorage')),
          ),
        ],
        // A TV has no VPN settings to open.
        if (DeviceProfile.of(context).showSystemProtection) ...[
          const SizedBox(height: 8),
          TextButton(
            onPressed: controller.openSystemVpnSettings,
            child: Text(context.copy('protection.openSettings')),
          ),
        ],
        if (result.stopError != null || result.storageError != null) ...[
          const SizedBox(height: 16),
          _StatePageErrorDetails(
            text: [
              result.stopError,
              result.storageError,
            ].whereType<String>().join(' · '),
          ),
        ],
      ],
    );
  }
}

class _StartupPage extends StatelessWidget {
  const _StartupPage({required this.controller});

  final VpnAppController controller;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: <Widget>[
                FuzePanel(
                  tone: FuzePanelTone.dark,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 28,
                    vertical: 40,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      const Center(
                        child: FuzeBrand(
                          emblemSize: 44,
                          color: FuzeVpnTheme.paper,
                        ),
                      ),
                      const SizedBox(height: 36),
                      const Center(
                        child: SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: FuzeVpnTheme.signal,
                          ),
                        ),
                      ),
                      const SizedBox(height: 20),
                      Text(
                        context.copy('startup'),
                        textAlign: TextAlign.center,
                        style: FuzeVpnTheme.mono(
                          fontSize: 12,
                          color: FuzeVpnTheme.paper,
                        ),
                      ),
                    ],
                  ),
                ),
                // A silent network holds this page: the tunnel is not
                // hidden behind it meanwhile.
                if (_hasTunnelToStop(controller)) ...[
                  const SizedBox(height: 16),
                  _TunnelStatus(
                    phase: controller.presentedTunnelPhase,
                    textKey: const ValueKey('startup-vpn-status'),
                  ),
                  const SizedBox(height: 12),
                  _TunnelStopButton(
                    controller: controller,
                    buttonKey: const ValueKey('startup-disconnect-vpn'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

class _ApplicationStateFrame extends StatelessWidget {
  const _ApplicationStateFrame({
    super.key,
    required this.title,
    required this.message,
    required this.icon,
    required this.children,
    this.headerAction,
  });

  final String title;
  final String message;
  final IconData icon;
  final List<Widget> children;
  final Widget? headerAction;

  @override
  Widget build(BuildContext context) => Scaffold(
    body: SafeArea(
      child: LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: constraints.maxHeight > 48
                  ? constraints.maxHeight - 48
                  : 0,
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 16,
                      runSpacing: 12,
                      children: [
                        const FuzeBrand(emblemSize: 32),
                        if (headerAction != null) headerAction!,
                      ],
                    ),
                    const SizedBox(height: 24),
                    FuzePanel(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: ExcludeSemantics(
                              child: Container(
                                width: 48,
                                height: 48,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: FuzeVpnTheme.signal,
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Icon(icon, color: FuzeVpnTheme.ink),
                              ),
                            ),
                          ),
                          const SizedBox(height: 16),
                          FuzePageHeader(
                            title: title,
                            description: message,
                            compact: true,
                          ),
                          ...children,
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

class _StatePageProgress extends StatelessWidget {
  const _StatePageProgress();

  @override
  Widget build(BuildContext context) => const Center(
    child: Padding(
      padding: EdgeInsets.all(12),
      child: SizedBox(
        width: 28,
        height: 28,
        child: CircularProgressIndicator(strokeWidth: 2),
      ),
    ),
  );
}

class _StatePageErrorDetails extends StatelessWidget {
  const _StatePageErrorDetails({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) => FuzePanel(
    tone: FuzePanelTone.wash,
    padding: const EdgeInsets.all(14),
    child: Text(
      text,
      style: FuzeVpnTheme.mono(
        fontSize: 11,
        fontWeight: FontWeight.w400,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
  );
}

bool _bundledLicensesRegistered = false;

void _registerBundledLicenses() {
  if (_bundledLicensesRegistered) return;
  _bundledLicensesRegistered = true;
  LicenseRegistry.addLicense(() async* {
    final String archivo = await rootBundle.loadString(
      'assets/fonts/Archivo-OFL.txt',
    );
    final String plex = await rootBundle.loadString(
      'assets/fonts/IBMPlexMono-OFL.txt',
    );
    yield LicenseEntryWithLineBreaks(
      const <String>['Google Sans'],
      '${await rootBundle.loadString('assets/fonts/GoogleSans-OFL.txt')}\n\n'
      '${await rootBundle.loadString('assets/fonts/GoogleSans-TRADEMARKS.md')}',
    );
    yield LicenseEntryWithLineBreaks(<String>['Archivo'], archivo);
    yield LicenseEntryWithLineBreaks(<String>['IBM Plex Mono'], plex);
    yield LicenseEntryWithLineBreaks(<String>[
      'Noto Sans Arabic',
    ], await rootBundle.loadString('assets/fonts/NotoSansArabic-OFL.txt'));
    yield LicenseEntryWithLineBreaks(
      <String>['Twemoji — Twitter, Inc. and contributors'],
      'Country flag artwork from Twemoji v14.0.2, unmodified. '
      'https://github.com/twitter/twemoji\n\n'
      '${await rootBundle.loadString('assets/licenses/TWEMOJI.txt')}',
    );
    yield LicenseEntryWithLineBreaks(
      <String>['Unicode CLDR', 'Unicode Character Database'],
      'Country names from Unicode CLDR 47.0.0. '
      'https://github.com/unicode-org/cldr-json\n\n'
      'Canonical decomposition and combining classes from Unicode 16.0.0.\n\n'
      '${await rootBundle.loadString('assets/licenses/UNICODE.txt')}',
    );
    if (PlatformFeatures.isIos) {
      yield LicenseEntryWithLineBreaks(const [
        'Flutter iOS templates',
      ], await rootBundle.loadString('licenses/Flutter-BSD-3-Clause.txt'));
      yield LicenseEntryWithLineBreaks(const [
        'FuzeVPN Go engine',
      ], await rootBundle.loadString('licenses/fuzeengine-NOTICES.txt'));
      yield LicenseEntryWithLineBreaks(const [
        'OpenVPN 3 Core',
        'OpenSSL',
        'Asio',
        'fmt',
        'LZ4',
      ], await rootBundle.loadString('licenses/OpenVPN3-NOTICES.txt'));
    } else {
      yield LicenseEntryWithLineBreaks(
        <String>['github.com/amnezia-vpn/amneziawg-android'],
        'AmneziaWG Android v3.1.20260814 (commit 5c16489e2cd9). '
        'FuzeVPN adapted the Java backend, JNI and Go bridge for the '
        'shared Android VPN service.\n\n'
        'GoBackend.java\n'
        'Copyright © 2017-2023 WireGuard LLC. All Rights Reserved.\n'
        'jni.c\n'
        'Copyright © 2017-2021 Jason A. Donenfeld <Jason@zx2c4.com>. '
        'All Rights Reserved.\n'
        'api-android.go\n'
        'Copyright © 2017-2022 Jason A. Donenfeld <Jason@zx2c4.com>. '
        'All Rights Reserved.\n\n'
        '${await rootBundle.loadString('assets/licenses/WIREGUARD.txt')}',
      );
    }
    final amneziaChanges = PlatformFeatures.isIos
        ? ' FuzeVPN modified conn/bind_std.go (IPv6 destination reuse) and '
              'device/timers.go (timer synchronization). '
              'See ios/engine/amneziawg-ios.patch at $sourceCodeRepository.'
        : '';
    yield LicenseEntryWithLineBreaks(
      <String>['github.com/amnezia-vpn/amneziawg-go/v3'],
      'AmneziaWG v3.1.20260814 (commit 1b86b2ae0e49).$amneziaChanges\n\n'
      '${await rootBundle.loadString('assets/licenses/AMNEZIAWG-GO.txt')}',
    );
    final xrayChanges = PlatformFeatures.isIos
        ? 'FuzeVPN modified app/proxyman/inbound/worker.go '
              '(UDP queues and socket lifetimes), '
              'transport/pipe/pipe.go and transport/pipe/impl.go '
              '(cap the number of queued buffers), '
              'transport/internet/reality/reality.go (failed handshakes), '
              'common/platform/platform.go (environment overrides) and '
              'transport/internet/splithttp/dialer.go (XHTTP cache). '
              'See ios/engine/xray-ios.patch at $sourceCodeRepository.'
        : 'FuzeVPN modified 2 files, app/proxyman/inbound/worker.go '
              '(larger local UDP queues) and transport/internet/splithttp/dialer.go '
              '(an XHTTP cache per outbound). The modified files and their patch '
              'are available at $sourceCodeRepository (android/source-distribution).';
    yield LicenseEntryWithLineBreaks(
      <String>['github.com/xtls/xray-core'],
      'Xray-core 26.11.9 (commit 676eaf66f8f0), used by Stealth mode. '
      '$xrayChanges\n\n'
      '${await rootBundle.loadString('assets/licenses/XRAY-CORE.txt')}',
    );
    for (final component in <String, String>{
      if (!PlatformFeatures.isIos) ...{
        'OpenVPN 3 Core': 'OPENVPN3',
        'OpenSSL': 'OPENSSL',
        'WireGuard Android tunnel library': 'WIREGUARD',
        'wireguard-go': 'WIREGUARD-GO',
        'Asio': 'ASIO',
        'fmt': 'FMT',
        'LZ4': 'LZ4',
      },
      'Go runtime': 'GO',
      'golang.org/x/crypto': 'GO-CRYPTO',
      'golang.org/x/net': 'GO-NET',
      'golang.org/x/sys': 'GO-SYS',
      'golang.org/x/text': 'GO-TEXT',
      'golang.org/x/sync': 'GO-SYNC',
      'golang.org/x/exp': 'GO-EXP',
      'golang.org/x/crypto/x509roots/fallback': 'GO-X509ROOTS-FALLBACK',
      'github.com/xtls/reality': 'XTLS-REALITY',
      'github.com/refraction-networking/utls': 'UTLS',
      'github.com/apernet/quic-go': 'QUIC-GO',
      'github.com/quic-go/qpack': 'QPACK',
      'github.com/google/uuid': 'GOOGLE-UUID',
      'github.com/gorilla/websocket': 'GORILLA-WEBSOCKET',
      'github.com/juju/ratelimit': 'JUJU-RATELIMIT',
      'github.com/klauspost/compress': 'KLAUSPOST-COMPRESS',
      'github.com/klauspost/cpuid/v2': 'KLAUSPOST-CPUID',
      'github.com/miekg/dns': 'MIEKG-DNS',
      'github.com/molecule-man/go-brrr': 'GO-BRRR',
      'github.com/pires/go-proxyproto': 'GO-PROXYPROTO',
      'github.com/yuin/gopher-lua': 'GOPHER-LUA',
      'layeh.com/gopher-luar': 'GOPHER-LUAR',
      'go4.org/netipx': 'NETIPX',
      'google.golang.org/grpc': 'GRPC',
      'google.golang.org/protobuf': 'PROTOBUF',
      'lukechampine.com/blake3': 'BLAKE3',
    }.entries) {
      yield LicenseEntryWithLineBreaks(<String>[
        component.key,
      ], await rootBundle.loadString('assets/licenses/${component.value}.txt'));
    }
  });
}
