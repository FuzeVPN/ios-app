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
python3 tools/tests/openvpn_test_sources.py build/ios-tests
xcrun --sdk macosx clang++ -std=c++20 -Wall -Wextra -Werror -target "$(uname -m)-apple-macosx13.0" \
  -I ios/PacketTunnel/OpenVPN -I build/ios-tests \
  tools/tests/OpenVpnReconnectTests.cpp -o build/ios-tests/openvpn-reconnect
build/ios-tests/openvpn-reconnect
xcrun --sdk macosx swiftc -swift-version 5 -target "$(uname -m)-apple-macosx13.0" \
  build/ios-tests/OpenVpnPathController.swift tools/tests/OpenVpnPathTests.swift -o build/ios-tests/openvpn-path
build/ios-tests/openvpn-path
