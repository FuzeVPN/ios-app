#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
# Set up a private, version-checked Flutter SDK and the native Go module cache.
# Run "source .toolchain/env.sh" after successful completion.

source "$(dirname "$0")/lib/ios.sh"
fuze_check_xcode
cd "$FUZE_ROOT"
case "$*" in
  "") ;;
  --offline) export FUZE_OFFLINE=1 ;;
  *) fuze_die "usage: bash tools/bootstrap-ios.sh [--offline]" ;;
esac
export FLUTTER_SUPPRESS_ANALYTICS=true DART_SUPPRESS_ANALYTICS=true
export PUB_CACHE="$FUZE_TOOLCHAIN/pub-cache"
unset FLUTTER_STORAGE_BASE_URL FLUTTER_PREBUILT_ENGINE_VERSION FLUTTER_REALM
mkdir -p "$FUZE_TOOLCHAIN"
sdk="$FUZE_TOOLCHAIN/flutter"
version="$(tr -d '[:space:]' < .flutter-version)"
commit="$(/usr/bin/python3 -I -c 'import json; print(json.load(open("tools/flutter-pins.json"))["frameworkRevision"])')"
if [[ ! -d "$sdk/.git" ]]; then
  [[ "${FUZE_OFFLINE:-0}" != 1 ]] || fuze_die "missing Flutter checkout for offline build"
  [[ ! -e "$sdk" ]] || fuze_die "$sdk already exists without Git metadata"
  git -c credential.helper= -c advice.detachedHead=false clone --depth 1 --branch "$version" \
    https://github.com/flutter/flutter.git "$sdk"
fi
[[ "$(git -C "$sdk" rev-parse HEAD)" == "$commit" ]] || fuze_die "Flutter SDK revision mismatch in $sdk"
[[ -z "$(git -C "$sdk" status --porcelain --untracked-files=no)" ]] || fuze_die "modified Flutter SDK in $sdk"

export PATH="$sdk/bin:$PATH"
pub=(pub get --enforce-lockfile)
if [[ "${FUZE_OFFLINE:-0}" == 1 ]]; then
  [[ -f "$sdk/bin/cache/flutter_tools.snapshot" ]] || fuze_die "Flutter cache not initialized"
  pub+=(--offline)
else
  # Include the host engine for flutter test.
  flutter precache --ios --macos
fi
fuze_verify_flutter "$sdk/bin/flutter"
flutter "${pub[@]}"
bash tools/build-engine.sh --initialize
bash tools/build-openvpn.sh --initialize

{
  printf 'export PATH=%q:%q:"$PATH"\n' "$sdk/bin" "$FUZE_TOOLCHAIN/go$(fuze_pin go.version)/bin"
  printf 'export PUB_CACHE=%q\n' "$PUB_CACHE"
  printf 'export GOTOOLCHAIN=local FLUTTER_SUPPRESS_ANALYTICS=true DART_SUPPRESS_ANALYTICS=true\n'
  printf 'unset FLUTTER_STORAGE_BASE_URL FLUTTER_PREBUILT_ENGINE_VERSION FLUTTER_REALM\n'
} > "$FUZE_TOOLCHAIN/env.sh"
fuze_log "Ready. Run: source .toolchain/env.sh && bash tools/build-ios.sh"
