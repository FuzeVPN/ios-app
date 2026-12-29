import 'package:flutter/widgets.dart';

import '../core/platform_features.dart';
import 'generated/app_localizations.dart';

part 'app_copy.g.dart';

extension AppCopyContext on BuildContext {
  String copy(
    String key, {
    Map<String, Object?> arguments = const <String, Object?>{},
  }) => AppCopy.resolve(AppLocalizations.of(this), key, arguments: arguments);

  String get billingDeleteAccountWarning =>
      copy('billing.deleteAccountWarning');
  String get billingDeleteAccountContinue =>
      copy('billing.deleteAccountContinue');
}

abstract final class AppCopy {
  static String resolve(
    AppLocalizations l10n,
    String key, {
    Map<String, Object?> arguments = const <String, Object?>{},
  }) {
    // Match the generated parameter types. A missing plural count is zero,
    // while an Object placeholder may carry a number or a preformatted label.
    String string(String name) => arguments[name] as String? ?? '';
    Object value(String name) => arguments[name] ?? '';
    int count() => arguments['count'] as int? ?? 0;

    final text = switch (key) {
      'google.conflict' || 'google.identityConflict' => l10n.google_conflict,
      // What native code sees of the phone's network after an account
      // action failed outside a notice (Google, subscription): the texts of
      // the guest and notice messages, which need no title.
      'network.offline' => l10n.guest_networkOffline,
      'guest.captivePortal' || 'network.captivePortal' =>
        l10n.notice_api_message('network_captive_portal'),
      'network.unvalidated' => l10n.notice_api_message('network_unvalidated'),
      'network.apiUnreachable' => l10n.guest_apiUnreachable,
      'guest.webCheckoutPending' => l10n.notice_api_message(
        'guest_checkout_pending',
      ),
      'guest.webClaimPending' => l10n.notice_api_message('guest_claim_pending'),
      'guest.deviceLimit' => l10n.guest_deviceLimit(value('limit')),
      'billing.trialDays' => l10n.billing_trialDays(string('days')),
      'billing.trialFirstCharge' => l10n.billing_trialFirstCharge(
        string('date'),
      ),
      'billing.trialTerms' =>
        PlatformFeatures.isIos
            ? l10n.billing_iosTrialTerms
            : l10n.billing_trialTerms,
      'billing.trialThenMonthly' => l10n.billing_trialThenMonthly(
        string('price'),
      ),
      'billing.trialThenYearly' => l10n.billing_trialThenYearly(
        string('price'),
      ),
      // App Store terms name the 24-hour cancellation deadline.
      'billing.renewalMonthly' =>
        PlatformFeatures.isIos
            ? l10n.billing_iosRenewalMonthly
            : l10n.billing_renewalMonthly,
      'billing.renewalYearly' =>
        PlatformFeatures.isIos
            ? l10n.billing_iosRenewalYearly
            : l10n.billing_renewalYearly,
      'billing.accessUntil' => l10n.billing_accessUntil(string('date')),
      'locations.viewCities' => l10n.locations_viewCities(string('name')),
      'locations.viewServers' => l10n.locations_viewServers(string('name')),
      'locations.countryCount' => l10n.locations_countryCount(count()),
      'locations.cityCount' => l10n.locations_cityCount(count()),
      'locations.serverCount' => l10n.locations_serverCount(count()),
      'locations.backToCities' => l10n.locations_backToCities(string('name')),
      'locations.chooseCountry' => l10n.locations_chooseCountry(string('name')),
      'locations.chooseCity' => l10n.locations_chooseCity(string('name')),
      'smartDns.nextChange' => l10n.smartDns_nextChange(string('date')),
      'locations.changeActive' => l10n.locations_changeActive(string('name')),
      'locations.changeIdle' => l10n.locations_changeIdle(string('name')),
      'devices.profileStatus' => l10n.devices_profileStatus(string('status')),
      'locations.results' => l10n.locations_results(count()),
      'locations.addFavorite' => l10n.locations_addFavorite(string('name')),
      'locations.removeFavorite' => l10n.locations_removeFavorite(
        string('name'),
      ),
      'diagnostics.receipt' => l10n.diagnostics_receipt(value('id')),
      'diagnostics.received' => l10n.diagnostics_received(value('date')),
      'diagnostics.expires' => l10n.diagnostics_expires(value('date')),
      'diagnostics.eventCount' => l10n.diagnostics_eventCount(count()),
      'diagnostics.checkName' => l10n.diagnostics_checkName(string('id')),
      'diagnostics.checkResult' => l10n.diagnostics_checkResult(
        string('result'),
      ),
      'auth.step.account' => l10n.auth_stepAccount,
      'auth.step.identity' => l10n.auth_stepIdentity,
      'auth.step.address' => l10n.auth_stepAddress,
      'auth.step.progress' => l10n.auth_stepProgress(
        value('current'),
        value('total'),
      ),
      'connection.locationUnavailable' => l10n.connection_locationUnavailable(
        string('name'),
      ),
      'connection.unavailable' => l10n.connection_unavailable(
        value('protocol'),
      ),
      'connection.handshakeAgo' => l10n.connection_handshakeAgo(
        value('duration'),
      ),
      'migration.retryDelay' => l10n.migration_retryDelay(value('seconds')),
      'devices.used' => l10n.devices_used(value('count'), value('limit')),
      'devices.added' => l10n.devices_added(value('date')),
      'settings.licensesLegalese' => l10n.settings_licensesLegalese(
        value('url').toString(),
      ),
      'dialog.removeOther' => l10n.dialog_removeOther(value('name')),
      'notice.diagnosticCode' => l10n.notice_diagnosticCode(value('code')),
      'notice.controller.title' => l10n.notice_controller_title(
        value('code').toString(),
      ),
      'notice.controller.message' => l10n.notice_controller_message(
        value('code').toString(),
        value('target').toString(),
      ),
      'notice.native.title' => _nativeTitle(
        l10n,
        value('code').toString(),
        (arguments['protocol'] ?? 'VPN').toString(),
      ),
      'notice.native.message' => _nativeMessage(
        l10n,
        value('code').toString(),
        (arguments['protocol'] ?? 'VPN').toString(),
      ),
      'notice.api.title' => l10n.notice_api_title(value('code').toString()),
      'notice.api.message' => l10n.notice_api_message(value('code').toString()),
      'notice.retryAfter' => _retryAfter(
        l10n,
        _wholeNumber(arguments['seconds']),
      ),
      _ => _plainCopy(l10n, key),
    };
    // These messages contain platform names. Keep interpolated values such
    // as a location, diagnostic reference, or price exactly as supplied.
    if (!PlatformFeatures.isIos || text == key) return text;
    if (key == 'status.otherVpnDetail') {
      return PlatformFeatures.brandText(
        l10n.status_vpnRevokedDetail,
        localeName: l10n.localeName,
      );
    }
    if ((key == 'notice.native.message' ||
            key == 'notice.controller.message') &&
        arguments['code'] == 'vpn_permission_other_vpn') {
      return PlatformFeatures.brandText(
        l10n.notice_permissionDenied_message,
        localeName: l10n.localeName,
      );
    }
    if (key == 'notice.native.message' &&
        const {
          'openvpn_key_generation_failed',
          'openvpn_service_start_failed',
          'openvpn_start_failed',
        }.contains(arguments['code'])) {
      return l10n.notice_openvpnStart_message;
    }
    if (arguments.isEmpty ||
        key == 'notice.native.title' ||
        key == 'notice.native.message' ||
        key == 'diagnostics.checkName' ||
        (key == 'notice.controller.message' &&
            const {
              'vpn_permission_denied',
              'flutter_disconnect_timeout',
              'stealth_update_required',
            }.contains(arguments['code']))) {
      return PlatformFeatures.brandText(text, localeName: l10n.localeName);
    }
    return text;
  }

  /// Plural messages need an integer; stored notices may carry another type.
  static int _wholeNumber(Object? value) => switch (value) {
    final int number => number,
    final num number when number.isFinite => number.round(),
    final String text => int.tryParse(text.trim()) ?? 0,
    _ => 0,
  };

  /// Server delays reach 24 hours: beyond 120 seconds they read in minutes,
  /// beyond 120 minutes in hours, rounded up so that the message never invites
  /// a retry before the server allows it.
  static String _retryAfter(AppLocalizations localizations, int seconds) {
    if (seconds <= 120) return localizations.notice_retryAfter(seconds);
    if (seconds <= 7200) {
      return localizations.notice_retryAfterMinutes((seconds + 59) ~/ 60);
    }
    return localizations.notice_retryAfterHours((seconds + 3599) ~/ 3600);
  }

  static String _nativeTitle(
    AppLocalizations localizations,
    String code,
    String protocol,
  ) => switch (code) {
    'permission_request_in_progress' =>
      localizations.notice_permissionRequestInProgress_title,
    'vpn_permission_request_interrupted' =>
      localizations.notice_permissionRequestInterrupted_title,
    'openvpn_connection_proof_missing' =>
      localizations.notice_openvpnProofMissing_title,
    'tun_network_mismatch' ||
    'invalid_tunnel_network' => localizations.network_rejectedTitle,
    'openvpn_network_metadata_invalid' => localizations.network_unreadableTitle,
    _ => localizations.notice_native_title(code, protocol),
  };

  static String _nativeMessage(
    AppLocalizations localizations,
    String code,
    String protocol,
  ) => switch (code) {
    'permission_request_in_progress' =>
      localizations.notice_permissionRequestInProgress_message,
    'vpn_permission_request_interrupted' =>
      localizations.notice_permissionRequestInterrupted_message,
    'openvpn_connection_proof_missing' =>
      localizations.notice_openvpnProofMissing_message,
    'tun_network_mismatch' ||
    'invalid_tunnel_network' => localizations.network_rejectedMessage,
    'openvpn_network_metadata_invalid' =>
      localizations.network_unreadableMessage,
    _ => localizations.notice_native_message(code, protocol),
  };
}
