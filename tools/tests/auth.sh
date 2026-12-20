#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/../.."
mkdir -p build/ios-tests
xcrun --sdk macosx swiftc -swift-version 5 -target "$(uname -m)-apple-macosx13.0" \
  ios/Runner/Bridge/ChannelSupport.swift \
  ios/Runner/Platform/{GoogleAuthPolicy,GoogleOAuth,TurnstileDocument,TurnstilePolicy}.swift \
  tools/tests/AuthenticationTests.swift -o build/ios-tests/auth
build/ios-tests/auth
