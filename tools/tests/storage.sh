#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/../.."
mkdir -p build/ios-tests
xcrun --sdk macosx swiftc -swift-version 5 -target "$(uname -m)-apple-macosx13.0" \
  ios/Runner/Bridge/ChannelSupport.swift \
  ios/Runner/Storage/{SecureStore,StoreKeys,StoragePolicies}.swift \
  tools/tests/StorageTests.swift -o build/ios-tests/storage
build/ios-tests/storage
