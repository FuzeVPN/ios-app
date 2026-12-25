// SPDX-License-Identifier: MPL-2.0

//go:build fuzevpn_xray_patched

package main

import (
	"testing"

	"github.com/xtls/xray-core/common/buf"
	"github.com/xtls/xray-core/transport/pipe"
)

// A saturated uplink fills the relay queue with acknowledgements. Each one
// keeps a whole buffer, so the queue must also be bounded in buffers: the
// size limit alone would hold about 2,700 of them, near the memory at which
// iOS ends the extension.
func TestRelayQueueBoundsBuffersOfSmallPackets(t *testing.T) {
	const limit = 256
	reader, writer := pipe.New(pipe.DiscardOverflow(), pipe.WithSizeLimit(256*1024), pipe.WithBufferLimit(limit))
	write := func() {
		packet := buf.New()
		packet.Extend(96)
		if err := writer.WriteMultiBuffer(buf.MultiBuffer{packet}); err != nil {
			t.Fatal(err)
		}
	}
	for range 3000 {
		write()
	}
	queued, err := reader.ReadMultiBuffer()
	if err != nil {
		t.Fatal(err)
	}
	if len(queued) != limit {
		t.Fatalf("queue held %d buffers, want %d", len(queued), limit)
	}
	buf.ReleaseMulti(queued)

	// The queue accepts packets again once the relay has read it.
	write()
	queued, err = reader.ReadMultiBuffer()
	if err != nil || len(queued) != 1 {
		t.Fatalf("queue after a read: %d buffers, %v", len(queued), err)
	}
	buf.ReleaseMulti(queued)
}
