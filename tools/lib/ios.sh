# SPDX-License-Identifier: MPL-2.0
# Shared setup for iOS shell entry points.
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

# App Store Connect accepts uploads built with Xcode 26 and the iOS 26 SDK
# or later (Apple requirement since April 28, 2026).
FUZE_MIN_XCODE=26
FUZE_MIN_IPHONEOS_SDK=26.0

# fuze_version_at_least <version> <minimum>: compares dotted numeric versions.
# Missing components count as 0; anything else is rejected.
fuze_version_at_least() {
  local version="$1" minimum="$2" index left right
  local -a have want
  [[ "$version" =~ ^[0-9]+(\.[0-9]+)*$ && "$minimum" =~ ^[0-9]+(\.[0-9]+)*$ ]] || return 1
  IFS=. read -r -a have <<< "$version"
  IFS=. read -r -a want <<< "$minimum"
  for ((index = 0; index < ${#have[@]} || index < ${#want[@]}; index++)); do
    left=$((10#${have[index]:-0}))
    right=$((10#${want[index]:-0}))
    ((left > right)) && return 0
    ((left < right)) && return 1
  done
  return 0
}

# Reuse the version printed by fuze_check_xcode or query it when called directly.
fuze_check_app_store_xcode() {
  local output xcode sdk
  output="${1-$(xcodebuild -version)}" || fuze_die "xcodebuild -version failed"
  if [[ "$output" =~ ^Xcode\ ([0-9]+(\.[0-9]+)*) ]]; then
    xcode="${BASH_REMATCH[1]}"
  else
    fuze_die "could not read the Xcode version from: ${output%%$'\n'*}"
  fi
  fuze_version_at_least "$xcode" "$FUZE_MIN_XCODE" ||
    fuze_die "Xcode $xcode is too old: Release and App Store builds need Xcode $FUZE_MIN_XCODE or later (select it with xcode-select or DEVELOPER_DIR)"
  sdk="$(xcrun --sdk iphoneos --show-sdk-version)" || fuze_die "no iPhoneOS SDK"
  fuze_version_at_least "$sdk" "$FUZE_MIN_IPHONEOS_SDK" ||
    fuze_die "iPhoneOS SDK $sdk is too old: Release and App Store builds need the iOS $FUZE_MIN_IPHONEOS_SDK SDK or later"
  fuze_log "Xcode $xcode with iPhoneOS SDK $sdk"
}

# fuze_check_xcode [release]: checks the host tools. With "release", also
# enforces the Xcode and SDK versions App Store Connect requires.
fuze_check_xcode() {
  [[ "$(uname -s)" == Darwin ]] || fuze_die "building FuzeVPN for iOS requires macOS and Xcode"
  fuze_require xcodebuild xcrun /usr/bin/python3 git curl make perl shasum
  local version
  version="$(xcodebuild -version)" || fuze_die "xcodebuild -version failed"
  printf '%s\n' "$version"
  xcrun --sdk iphoneos --show-sdk-path >/dev/null || fuze_die "no iPhoneOS SDK"
  xcrun --sdk iphonesimulator --show-sdk-path >/dev/null || fuze_die "no iPhoneSimulator SDK"
  case "${1:-}" in
    "") ;;
    release) fuze_check_app_store_xcode "$version" ;;
    *) fuze_die "fuze_check_xcode: unknown mode $1" ;;
  esac
}

fuze_verify_flutter() {
  local data
  data="$("$1" --version --machine)"
  /usr/bin/python3 -I - "$FUZE_ROOT" "$data" <<'PY'
import json
from pathlib import Path
import sys

root = Path(sys.argv[1])
output = sys.argv[2]
info = json.loads(output[output.index("{"):output.rindex("}") + 1])
pins = json.loads((root / "tools/flutter-pins.json").read_text())
pins["frameworkVersion"] = (root / ".flutter-version").read_text().strip()
for key, value in pins.items():
    if info.get(key) != value:
        raise SystemExit(f"error: Flutter {key} mismatch, expected {value}, got {info.get(key)}")
PY
}
