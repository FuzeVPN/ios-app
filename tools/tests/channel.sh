#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/../.."
mkdir -p build/ios-tests
xcrun --sdk macosx swiftc -swift-version 5 -target "$(uname -m)-apple-macosx13.0" \
  ios/Runner/Bridge/ChannelSupport.swift \
  ios/Runner/Platform/DiagnosticPayload.swift \
  tools/tests/ChannelTests.swift -o build/ios-tests/channel
build/ios-tests/channel
