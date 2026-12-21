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
# The license page links to <repository>/tree/v<version>: an archive may only
# be distributed once those MPL-2.0 sources are public and the tag names this
# exact commit. The override is for archives never uploaded to App Store Connect.
if [[ "$xcode_archive" == 1 ]]; then
  if [[ "${FUZE_SKIP_SOURCE_URL_CHECK:-}" == 1 ]]; then
    printf 'warning: FUZE_SKIP_SOURCE_URL_CHECK=1: do not upload this archive to App Store Connect\n' >&2
  else
    /usr/bin/python3 -I "$FUZE_ROOT/tools/check_source_url.py" --require-head
  fi
fi
args=(--output "$FUZE_ROOT/build/ios-native")
case "$*" in
  --from-xcode)
    case "${PLATFORM_NAME:-}" in
      iphoneos|iphonesimulator) ;;
      *) fuze_die "unexpected Xcode platform: ${PLATFORM_NAME:-unset}" ;;
    esac
    [[ -n "${ARCHS:-}" ]] || fuze_die "Xcode did not set ARCHS"
    args+=(--sdk "$PLATFORM_NAME" --archs "$ARCHS")
    ;;
  iphoneos|iphonesimulator) args+=(--sdk "$1") ;;
  "") ;;
  *) fuze_die "usage: bash tools/build-native.sh [iphoneos|iphonesimulator|--from-xcode]" ;;
esac
bash tools/build-engine.sh "${args[@]}"
bash tools/build-openvpn.sh "${args[@]}"
