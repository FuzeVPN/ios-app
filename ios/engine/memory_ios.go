//go:build ios

package main

import "runtime/debug"

// The extension shares its memory allowance with Swift, the native tunnel
// adapters and their packet queues. The limit covers Go-managed memory only.
// Configure it at archive initialization, before the first provider call.
func init() {
	debug.SetMemoryLimit(28 << 20)
	debug.SetGCPercent(25)
}
