#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/../.."
mkdir -p build/ios-tests
xcrun --sdk macosx swiftc -swift-version 5 -target "$(uname -m)-apple-macosx13.0" \
  ios/Runner/Bridge/ChannelSupport.swift \
  ios/Runner/Storage/{SecureStore,StoreKeys}.swift \
  ios/Runner/Session/{APIOrigin,SessionLifecycle,SessionRecords,SessionRenewalAPI,SessionRenewal,LogoutQueue}.swift \
  tools/tests/SessionTests.swift -o build/ios-tests/session
build/ios-tests/session
