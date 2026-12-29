#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Xcode sets PLATFORM_NAME and ARCHS per target. Each builder verifies its own
# input digest, compiler and selected architectures before reusing outputs.

source "$(dirname "$0")/lib/ios.sh"
# Xcode runs a device Archive (Organizer, xcodebuild archive, flutter build
# ipa) with ACTION=install: that archive is what gets uploaded.
xcode_archive=0
if [[ "$*" == --from-xcode && "${ACTION:-}" == install && "${PLATFORM_NAME:-}" == iphoneos ]]; then
  xcode_archive=1
fi
# An Xcode Release build for devices, and any device Archive, is an App Store
# candidate: enforce the Xcode and SDK versions App Store Connect accepts.
if [[ "$xcode_archive" == 1 || ( "$*" == --from-xcode && "${CONFIGURATION:-}" == Release && "${PLATFORM_NAME:-}" == iphoneos ) ]]; then
  fuze_check_xcode release
else
  fuze_check_xcode
fi
cd "$FUZE_ROOT"
if [[ "$xcode_archive" == 1 ]]; then
  # Without ITSEncryptionExportComplianceCode, App Store Connect asks the export
  # compliance questions for every upload: a warning, or an error when the
  # delivery sets FUZE_REQUIRE_EXPORT_COMPLIANCE=1 (docs/IOS.md).
  compliance=(--export-compliance --flutter-archive)
  if [[ "${FUZE_REQUIRE_EXPORT_COMPLIANCE:-}" == 1 ]]; then
    compliance+=(--require-export-compliance)
  fi
  /usr/bin/python3 -I "$FUZE_ROOT/tools/xcode/validate_project.py" "${compliance[@]}"
  # The update button opens the App Store page of the app only when its id was
  # compiled in: Flutter passes each --dart-define to Xcode base64-encoded in
  # DART_DEFINES, and ignores the FUZE_APP_STORE_ID environment variable that
  # tools/build-ios.sh reads (docs/IOS.md).
  app_store_id="6851749040"
  IFS=, read -r -a dart_defines <<< "${DART_DEFINES:-}"
  for define in ${dart_defines[@]+"${dart_defines[@]}"}; do
    # Keep trailing newlines, which invalidate an otherwise numeric value.
    define="$(printf '%s' "$define" | base64 --decode 2>/dev/null || true; printf .)"
    define="${define%.}"
    # Dart uses the last occurrence, even if it is empty or non-numeric.
    if [[ "$define" == FUZE_APP_STORE_ID=* ]]; then
      app_store_id="${define#FUZE_APP_STORE_ID=}"
    fi
  done
  if ! [[ "$app_store_id" =~ ^[1-9][0-9]*$ ]]; then
    printf 'warning: no --dart-define=FUZE_APP_STORE_ID=<id>: the update link of this archive opens an App Store search\n' >&2
  fi
  # The license page links to <repository>/tree/ios-v<version>-<build>: an
  # archive may only be distributed once those MPL-2.0 sources are public and
  # the tag names this exact commit. The override is for archives never
  # uploaded to App Store Connect.
  if [[ "${FUZE_SKIP_SOURCE_URL_CHECK:-}" == 1 ]]; then
    printf 'warning: FUZE_SKIP_SOURCE_URL_CHECK=1: do not upload this archive to App Store Connect\n' >&2
  else
    # Info.plist takes CFBundleShortVersionString and CFBundleVersion from
    # these settings: the check names the tag of the values the app shows.
    build_name="${FLUTTER_BUILD_NAME:-${MARKETING_VERSION:-}}"
    build_number="${FLUTTER_BUILD_NUMBER:-${CURRENT_PROJECT_VERSION:-}}"
    [[ -n "$build_name" && -n "$build_number" ]] ||
      fuze_die "Xcode did not set FLUTTER_BUILD_NAME and FLUTTER_BUILD_NUMBER"
    source_check=(--require-head --build-name "$build_name" --build-number "$build_number")
    if [[ "${FUZE_ALLOW_BUILD_NAME_OVERRIDE:-}" == 1 ]]; then
      source_check+=(--allow-build-name-override)
    fi
    /usr/bin/python3 -I "$FUZE_ROOT/tools/check_source_url.py" "${source_check[@]}"
  fi
fi
args=(--output "$FUZE_ROOT/build/ios-native")
simulator=0
case "$*" in
  --from-xcode)
    case "${PLATFORM_NAME:-}" in
      iphoneos|iphonesimulator) ;;
      *) fuze_die "unexpected Xcode platform: ${PLATFORM_NAME:-unset}" ;;
    esac
    [[ -n "${ARCHS:-}" ]] || fuze_die "Xcode did not set ARCHS"
    if [[ "$PLATFORM_NAME" == iphonesimulator ]]; then
      # Parallel Xcode builds share the SDK output directory. Never replace
      # the libraries another simulator build needs with thin archives.
      arch_pattern='^[[:space:]]*(arm64([[:space:]]+x86_64)?|x86_64([[:space:]]+arm64)?)[[:space:]]*$'
      [[ "$ARCHS" =~ $arch_pattern ]] || fuze_die "unsupported simulator architectures: $ARCHS"
      simulator=1
      args+=(--sdk "$PLATFORM_NAME" --archs "arm64 x86_64")
    else
      args+=(--sdk "$PLATFORM_NAME" --archs "$ARCHS")
    fi
    ;;
  iphoneos) args+=(--sdk "$1") ;;
  iphonesimulator) simulator=1; args+=(--sdk "$1") ;;
  "") simulator=1 ;;
  *) fuze_die "usage: bash tools/build-native.sh [iphoneos|iphonesimulator|--from-xcode]" ;;
esac
bash tools/build-engine.sh "${args[@]}"
bash tools/build-openvpn.sh "${args[@]}"
if [[ "$simulator" == 1 ]]; then
  for library in fuzeengine ssl crypto fmt lz4 fuzexkey; do
    xcrun lipo "$FUZE_ROOT/build/ios-native/iphonesimulator/lib/lib$library.a" -verify_arch arm64 x86_64
  done
fi
