#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/../.."
mkdir -p build/ios-tests
xcrun --sdk macosx swiftc -swift-version 5 -target "$(uname -m)-apple-macosx13.0" \
  ios/Shared/{TunnelIPC,NetworkGateways}.swift \
  ios/PacketTunnel/Core/{IpPrefix,RoutePlanner,SplitTunnelPolicy,ServerAuthorization,BootstrapDNS,KeyMaterial,PathObserver,TunnelHost}.swift \
  ios/PacketTunnel/WireGuard/{StealthReplay,WireGuardConfiguration,WireGuardPeerHealth}.swift \
  ios/PacketTunnel/WireGuard/WireGuardRecovery.swift \
  tools/tests/PacketTunnelTests.swift -o build/ios-tests/packet-tunnel
build/ios-tests/packet-tunnel
