// SPDX-License-Identifier: MPL-2.0

//go:build fuzevpn_xray_patched

package main

import (
	"context"

	"github.com/xtls/xray-core/app/proxyman/inbound"
	"github.com/xtls/xray-core/transport/internet/splithttp"
)

// Built against the Xray-core copy patched with xray-ios.patch
// (tools/build-engine.sh sets the tag together with the version stamp).
const xrayPatchApplied = true

// Each relay owns its XHTTP client pool (the DialerCache of the patch), so
// that a long-lived extension does not keep one pool per attempt in Xray's
// process-wide map.
func newDialerScope() dialerScope { return splithttp.NewDialerCache() }

func newUDPFlowContext(ctx context.Context) (context.Context, udpFlowScope) {
	flows := new(inbound.UDPFlowScope)
	return flows.WithContext(ctx), flows
}
