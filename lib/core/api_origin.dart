import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'api_client.dart';
import 'platform_features.dart';

/// Check the installed Runner's origin before creating any Dart API client.
/// A staging build supplies an independent expected value via --dart-define.
Future<Uri?> debugApiOrigin({
  String expected = const String.fromEnvironment('FUZEVPN_API_BASE_URL'),
}) async {
  if (!kDebugMode) return null;
  if (!PlatformFeatures.isIos) {
    return expected.isEmpty ? null : Uri.tryParse(expected);
  }
  const channel = MethodChannel('com.fuzevpn/device');
  final origin = await channel.invokeMethod<String>('debugApiOrigin');
  final uri = origin == null ? null : Uri.tryParse(origin);
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host.isEmpty ||
      origin != 'https://${uri.host}/' ||
      (expected.isNotEmpty && expected != origin)) {
    throw StateError('Check the Debug API host in Signing.local.xcconfig.');
  }
  debugPrintSynchronously('FuzeVPN Debug API (Dart + Runner) $origin');
  return uri == ApiClient.productionBaseUri ? null : uri;
}
