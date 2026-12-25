#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/../.."
mkdir -p build/ios-tests
xcrun --sdk macosx swiftc -swift-version 5 -target "$(uname -m)-apple-macosx13.0" \
  ios/Runner/Bridge/ChannelSupport.swift \
  ios/Runner/Storage/{SecureStore,StoreKeys}.swift \
  ios/Runner/Session/SessionLifecycle.swift \
  ios/Shared/{TunnelIPC,NetworkGateways}.swift \
  ios/Runner/Tunnel/AutomaticRoutes.swift \
  ios/Runner/Tunnel/Profiles/*.swift \
  tools/tests/WireProfilesTests.swift -o build/ios-tests/wireprofiles
build/ios-tests/wireprofiles
