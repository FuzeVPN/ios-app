# SPDX-License-Identifier: MPL-2.0
# Shared setup for iOS shell entry points.
source "$(dirname "${BASH_SOURCE[0]}")/common.sh"

fuze_check_xcode() {
  [[ "$(uname -s)" == Darwin ]] || fuze_die "building FuzeVPN for iOS requires macOS and Xcode"
  fuze_require xcodebuild xcrun /usr/bin/python3 git curl make perl shasum
  xcodebuild -version
  xcrun --sdk iphoneos --show-sdk-path >/dev/null || fuze_die "no iPhoneOS SDK"
  xcrun --sdk iphonesimulator --show-sdk-path >/dev/null || fuze_die "no iPhoneSimulator SDK"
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
