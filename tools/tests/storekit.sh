#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/../.."
mkdir -p build/ios-tests
xcrun --sdk macosx swiftc -swift-version 5 -target "$(uname -m)-apple-macosx13.0" \
  ios/Runner/Billing/PremiumOffer.swift ios/Runner/Billing/StoreReceipt.swift \
  tools/tests/PremiumOfferTests.swift -o build/ios-tests/premium-offer
build/ios-tests/premium-offer
