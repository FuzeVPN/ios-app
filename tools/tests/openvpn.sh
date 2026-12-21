#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/../.."
mkdir -p build/ios-tests
xcrun --sdk macosx swiftc -swift-version 5 -target "$(uname -m)-apple-macosx13.0" \
  ios/Runner/Bridge/ChannelSupport.swift \
  ios/Runner/Storage/{SecureStore,StoreKeys}.swift \
  ios/Shared/TunnelIPC.swift \
  ios/Runner/Tunnel/Profiles/TunnelStage.swift \
  ios/Runner/Tunnel/OpenVPN/{CSRBuilder,OpenVpnCertificate,OpenVpnActivation,OpenVpnIdentity}.swift \
  tools/tests/OpenVpnTests.swift -o build/ios-tests/openvpn
build/ios-tests/openvpn
xcrun --sdk macosx clang++ -std=c++20 -Wall -Wextra -Werror -target "$(uname -m)-apple-macosx13.0" \
  -I ios/PacketTunnel/OpenVPN \
  tools/tests/OpenVpnTransportTests.cpp -o build/ios-tests/openvpn-transport
build/ios-tests/openvpn-transport
