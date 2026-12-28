#!/bin/bash
# SPDX-License-Identifier: MPL-2.0
set -euo pipefail

cd "$(dirname "$0")/../.."
mkdir -p build/ios-tests
for configuration in Debug Release; do
  flags=()
  if [[ "$configuration" == Debug ]]; then flags+=(-D DEBUG); fi
  executable="build/ios-tests/api-origin-$configuration"
  xcrun --sdk macosx swiftc -swift-version 5 -target "$(uname -m)-apple-macosx13.0" \
    ${flags[@]+"${flags[@]}"} ios/Runner/Session/APIOrigin.swift tools/tests/APIOriginTests.swift -o "$executable"
  "$executable"
done
