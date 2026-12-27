#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Build the app and embedded extension. Default: unsigned device Release.

source "$(dirname "$0")/lib/ios.sh"
args=(build ios --no-pub)
sdk=iphoneos
case "$*" in
  "") args+=(--release --no-codesign) ;;
  --signed) args+=(--release --codesign) ;;
  --simulator) sdk=iphonesimulator; args+=(--simulator --debug --no-codesign) ;;
  *) fuze_die "usage: bash tools/build-ios.sh [--signed|--simulator]" ;;
esac
# Release and signed builds must use the Xcode and SDK App Store Connect accepts.
if [[ "$sdk" == iphoneos ]]; then
  fuze_check_xcode release
else
  fuze_check_xcode
fi
cd "$FUZE_ROOT"
if [[ -f "$FUZE_TOOLCHAIN/env.sh" ]]; then
  source "$FUZE_TOOLCHAIN/env.sh"
fi
fuze_require flutter
fuze_verify_flutter "$(command -v flutter)"
python3 tools/xcode/validate_project.py
if [[ -n "${FUZE_APP_STORE_ID:-}" ]]; then
  [[ "$FUZE_APP_STORE_ID" =~ ^[1-9][0-9]*$ ]] || fuze_die "expected numeric FUZE_APP_STORE_ID"
  args+=("--dart-define=FUZE_APP_STORE_ID=$FUZE_APP_STORE_ID")
fi
# Make generated headers available before Xcode scans C++ dependencies.
# Subsequent builds in Xcode run the same builders for their actual ARCHS.
bash tools/build-native.sh "$sdk"
flutter "${args[@]}"
verify=(--bundle "build/ios/$sdk/Runner.app")
if [[ "$*" == --signed ]]; then
  verify+=(--require-signed)
fi
python3 tools/xcode/validate_project.py "${verify[@]}"
