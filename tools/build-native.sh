#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Xcode sets PLATFORM_NAME and ARCHS per target. Each builder verifies its own
# input digest, compiler and selected architectures before reusing outputs.

source "$(dirname "$0")/lib/ios.sh"
fuze_check_xcode
cd "$FUZE_ROOT"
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
