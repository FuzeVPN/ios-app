import 'package:flutter/foundation.dart';

import '../core/platform_features.dart';
import 'google_sdk_notices.dart';

/// Public repository of the application sources, including the MPL-2.0
/// components (application, OpenVPN 3 Core) shipped in the current package.
String get sourceCodeRepository => PlatformFeatures.isIos
    ? 'https://github.com/FuzeVPN/ios-app'
    : 'https://github.com/FuzeVPN/android-app';

/// Tag of the sources of one distributed build: every build has its own tag,
/// named after the version and build number it shows
/// (CFBundleShortVersionString and CFBundleVersion), and a published tag never
/// moves (LICENSING.md). tools/check_source_url.py checks the same name before
/// an archive.
String sourceCodeTag(String version, int build) => 'ios-v$version-$build';

// The versions DiagnosticMetadata accepts, without suffix, and the
// `<version> (<build>)` label of VpnAppController.installedVersionLabel.
final RegExp _taggedVersion = RegExp(
  r'^(0|[1-9][0-9]{0,4})(\.(0|[1-9][0-9]{0,4})){2}$',
);
final RegExp _versionLabel = RegExp(r'^(\S+) \(([0-9]{1,10})\)$');

/// Where the MPL-2.0 sources of the installed build are available, from its
/// `<version> (<build>)` label: the tree of its tag, or the repository itself
/// when the version or the build number is unknown, since no tag names a
/// version without its build.
String installedSourceCodeUrl(String? versionLabel) {
  final match = versionLabel == null
      ? null
      : _versionLabel.firstMatch(versionLabel);
  if (match == null) return sourceCodeRepository;
  final version = match.group(1)!;
  final build = int.parse(match.group(2)!);
  if (!_taggedVersion.hasMatch(version) || build > 2147483647) {
    return sourceCodeRepository;
  }
  return '$sourceCodeRepository/tree/${sourceCodeTag(version, build)}';
}

bool _thirdPartyNoticesRegistered = false;

/// Adds the notices that Google's Android SDKs declare in their AARs to the
/// license page. Android packaging drops these `third_party_licenses` files,
/// so the application must reproduce them itself. Safe to call repeatedly.
void registerThirdPartyNotices() {
  if (PlatformFeatures.isIos || _thirdPartyNoticesRegistered) return;
  _thirdPartyNoticesRegistered = true;
  LicenseRegistry.addLicense(_googleSdkLicenses);
}

Stream<LicenseEntry> _googleSdkLicenses() async* {
  for (final GoogleSdkNotice notice in googleSdkNotices) {
    yield LicenseEntryWithLineBreaks(notice.packages, notice.text);
  }
}
