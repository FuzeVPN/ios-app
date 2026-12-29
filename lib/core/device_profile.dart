import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'ios_services.dart';
import 'platform_features.dart';

/// What kind of device runs the app, read once at startup.
@immutable
class DeviceProfile {
  const DeviceProfile({
    this.television = false,
    this.amazon = false,
    this.playInstall = false,
    this.googleAuthConfigured = false,
  });

  /// An unknown installer does not change billing support on phones.
  static const DeviceProfile handheld = DeviceProfile();

  static const MethodChannel _channel = MethodChannel('com.fuzevpn/device');

  /// Android TV, Google TV or Fire TV: a remote drives the app, seen from afar.
  final bool television;

  /// A Fire TV, or an install from the Amazon Appstore: no Google Play to sell
  /// a subscription through.
  final bool amazon;

  /// Android reported Google Play as the installer.
  final bool playInstall;

  /// On iOS the native host checks both the OAuth client and callback scheme.
  final bool googleAuthConfigured;

  bool get supportsGoogleSignIn =>
      !PlatformFeatures.isIos || googleAuthConfigured;
  bool get showSystemProtection =>
      PlatformFeatures.supportsSystemProtection && !television;
  bool get updatesViaPlay => playInstall && !amazon;
  bool get updatesViaStore => PlatformFeatures.isIos || updatesViaPlay;

  static Future<DeviceProfile> load() async {
    try {
      final Object? raw = await _channel.invokeMethod<Object?>('getProfile');
      if (raw is Map && raw['television'] is bool && raw['amazon'] is bool) {
        PlatformFeatures.isIpad = switch (raw['ipad']) {
          final bool ipad => ipad,
          _ => null,
        };
        return DeviceProfile(
          television: raw['television'] as bool,
          amazon: raw['amazon'] as bool,
          playInstall: raw['play_install'] == true && raw['amazon'] == false,
          googleAuthConfigured:
              IosServices.googleSignIn && raw['google_auth'] == true,
        );
      }
    } on PlatformException {
      // The handheld profile keeps every phone behaviour.
    } on MissingPluginException {
      // Tests and hosts without the native channel.
    }
    return handheld;
  }

  /// The profile above [context]; [handheld] without a [DeviceProfileScope].
  static DeviceProfile of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<DeviceProfileScope>()
          ?.profile ??
      handheld;

  @override
  bool operator ==(Object other) =>
      other is DeviceProfile &&
      other.television == television &&
      other.amazon == amazon &&
      other.playInstall == playInstall &&
      other.googleAuthConfigured == googleAuthConfigured;

  @override
  int get hashCode =>
      Object.hash(television, amazon, playInstall, googleAuthConfigured);
}

class DeviceProfileScope extends InheritedWidget {
  const DeviceProfileScope({
    super.key,
    required this.profile,
    required super.child,
  });

  final DeviceProfile profile;

  @override
  bool updateShouldNotify(DeviceProfileScope oldWidget) =>
      profile != oldWidget.profile;
}
