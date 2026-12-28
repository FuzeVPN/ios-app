#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/../.."
mkdir -p build/ios-tests
xcrun --sdk macosx swiftc -swift-version 5 -target "$(uname -m)-apple-macosx13.0" \
  ios/Runner/Bridge/ChannelSupport.swift \
  ios/Shared/TunnelIPC.swift \
  ios/Runner/Tunnel/Profiles/TunnelStage.swift \
  ios/Runner/Tunnel/{ProviderClient,TunnelManager,TunnelState}.swift \
  tools/tests/TunnelTests.swift -o build/ios-tests/tunnel
build/ios-tests/tunnel

xcrun --sdk macosx swiftc -swift-version 5 -target "$(uname -m)-apple-macosx13.0" \
  ios/Runner/Bridge/ChannelSupport.swift \
  ios/Shared/TunnelIPC.swift \
  ios/Runner/Tunnel/Profiles/TunnelStage.swift \
  ios/Runner/Tunnel/{TunnelState,TunnelMonitoring}.swift \
  tools/tests/TunnelMonitoringTests.swift -o build/ios-tests/tunnel-monitoring
build/ios-tests/tunnel-monitoring
