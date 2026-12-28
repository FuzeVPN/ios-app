// SPDX-License-Identifier: MPL-2.0

package main

import (
	"context"
	"encoding/json/v2"
	"math"
	"runtime"
	"sync"
)

// Process-wide engine state behind the C API (api_darwin.go). Handles are
// never recycled: one counter for tunnels and relays, starting at 0. At
// most one tunnel and one relay exist at a time (one utun per provider,
// one process-wide Xray dialer).
var engine struct {
	sync.Mutex
	nextHandle int32
	// fuze_stop_all increments epoch: a start it overtook does not
	// register its object but stops it.
	epoch    uint64
	draining chan struct{}

	tunnel       *tunnel
	tunnelHandle int32
	tunnelChange engineChange

	stealth       *stealthInstance
	stealthHandle int32
	stealthChange engineChange
}

// A kind stays reserved from admission to publication or complete cleanup.
// The provider can join a concurrent start or stop without holding the
// registry lock while waiting for the device to release its resources.
type engineChange struct {
	done   chan struct{}
	cancel context.CancelFunc
}

func (c *engineChange) beginLocked(cancel context.CancelFunc) {
	c.done = make(chan struct{})
	c.cancel = cancel
}

func (c *engineChange) endLocked() {
	close(c.done)
	*c = engineChange{}
}

// Versions reported by fuze_engine_info. go.mod pins the same modules
// (engine_test.go checks it).
const (
	engineName        = "fuzeengine"
	amneziaWGVersion  = "3.1.20260814"
	amneziaWGProtocol = "3.1"
)

// A start reserves its kind (tunnelChange, stealthChange) and takes a
// handle only once its object runs: a failed start consumes no handle.
func exhaustedLocked() bool { return engine.nextHandle == math.MaxInt32 }

// registerLocked returns the next handle, or codeExhausted (the caller
// then stops the object it opened).
func registerLocked() int32 {
	if exhaustedLocked() {
		return codeExhausted
	}
	handle := engine.nextHandle
	engine.nextHandle++
	return handle
}

// tunnelStart validates the profile, then opens the utun and starts the
// device. It clears data before returning.
func tunnelStart(kind tunnelKind, fd int32, data []byte) int32 {
	defer clear(data)
	engine.Lock()
	epoch := engine.epoch
	draining := engine.draining != nil
	engine.Unlock()
	if draining {
		return codeBusy
	}
	invalidLog := logWGInvalidConfig
	if kind == kindAmneziaWG {
		invalidLog = logAWGInvalidConfig
	}
	var config *tunnelConfig
	err := errInvalidConfig
	if len(data) != 0 && len(data) <= maxProfileSize {
		if kind == kindAmneziaWG {
			config, err = decodeAmneziaWG(data)
		} else {
			config, err = decodeWireGuard(data)
		}
	}
	if err != nil {
		logCode(logWarn, invalidLog)
		return codeInvalidConfig
	}
	defer config.wipe()

	engine.Lock()
	if epoch != engine.epoch {
		engine.Unlock()
		return codeEngineStopped
	}
	if engine.tunnel != nil || engine.tunnelChange.done != nil {
		engine.Unlock()
		return codeBusy
	}
	// Only the live Stealth relay produces a loopback endpoint.
	var relay *stealthInstance
	if config.endpoint.Addr() == stealthRelayAddress {
		relay = engine.stealth
		if relay == nil || relay.port != config.endpoint.Port() || !relay.alive() {
			engine.Unlock()
			logCode(logWarn, invalidLog)
			return codeInvalidConfig
		}
	}
	if exhaustedLocked() {
		engine.Unlock()
		return codeExhausted
	}
	ctx, cancel := context.WithCancel(context.Background())
	engine.tunnelChange.beginLocked(cancel)
	engine.Unlock()

	t, code := openTunnel(ctx, config, fd, relay)
	cancel()

	engine.Lock()
	if epoch != engine.epoch || (relay != nil && (relay != engine.stealth || !relay.alive())) {
		code = codeEngineStopped
	} else if code == codeOK {
		code = registerLocked()
	}
	if code >= 0 {
		engine.tunnel, engine.tunnelHandle = t, code
	} else if t != nil {
		engine.Unlock()
		t.stop()
		engine.Lock()
	}
	engine.tunnelChange.endLocked()
	engine.Unlock()
	return code
}

func lookupTunnel(handle int32) *tunnel {
	engine.Lock()
	defer engine.Unlock()
	if engine.tunnel != nil && engine.tunnelHandle == handle {
		return engine.tunnel
	}
	return nil
}

func tunnelStatusGet(handle int32) (tunnelStatus, int32) {
	t := lookupTunnel(handle)
	if t == nil {
		return tunnelStatus{}, codeUnknownHandle
	}
	return t.status()
}

func tunnelSolicit(handle int32) int32 {
	t := lookupTunnel(handle)
	if t == nil {
		return codeUnknownHandle
	}
	t.solicit()
	return codeOK
}

func tunnelPathChanged(handle int32) int32 {
	t := lookupTunnel(handle)
	if t == nil {
		return codeUnknownHandle
	}
	t.pathChanged()
	return codeOK
}

func tunnelStop(handle int32) {
	engine.Lock()
	t := engine.tunnel
	if t == nil || engine.tunnelHandle != handle {
		engine.Unlock()
		return
	}
	engine.tunnel = nil
	engine.tunnelChange.beginLocked(nil)
	engine.Unlock()
	t.stop()
	engine.Lock()
	engine.tunnelChange.endLocked()
	engine.Unlock()
}

// stealthStart returns the relay handle and its loopback UDP port. It
// clears data before returning.
func stealthStart(data []byte, boundIf uint32) (int32, uint16) {
	defer clear(data)
	engine.Lock()
	if engine.draining != nil || engine.stealth != nil || engine.stealthChange.done != nil {
		engine.Unlock()
		return codeBusy, 0
	}
	if exhaustedLocked() {
		engine.Unlock()
		return codeExhausted, 0
	}
	engine.stealthChange.beginLocked(nil)
	epoch := engine.epoch
	engine.Unlock()

	instance, code := openStealth(data, boundIf)

	engine.Lock()
	if epoch != engine.epoch {
		code = codeEngineStopped
	} else if code == codeOK {
		code = registerLocked()
	}
	var port uint16
	if code >= 0 {
		engine.stealth, engine.stealthHandle = instance, code
		port = instance.port
	} else if instance != nil {
		engine.Unlock()
		instance.stop()
		engine.Lock()
	}
	engine.stealthChange.endLocked()
	engine.Unlock()
	return code, port
}

// stealthAlive: 1 while the relay runs, 0 once Xray stopped by itself.
func stealthAlive(handle int32) int32 {
	engine.Lock()
	defer engine.Unlock()
	if engine.stealth == nil || engine.stealthHandle != handle {
		return codeUnknownHandle
	}
	if engine.stealth.alive() {
		return 1
	}
	return 0
}

func stealthStop(handle int32) {
	engine.Lock()
	instance := engine.stealth
	if instance == nil || engine.stealthHandle != handle {
		engine.Unlock()
		return
	}
	engine.stealth = nil
	engine.stealthChange.beginLocked(nil)
	engine.Unlock()
	instance.stop()
	engine.Lock()
	engine.stealthChange.endLocked()
	engine.Unlock()
}

// stopAll cancels admission and waits for every earlier operation to drop
// its resources. Another stop joins the same barrier.
func stopAll() {
	engine.Lock()
	if done := engine.draining; done != nil {
		engine.Unlock()
		<-done
		return
	}
	engine.draining = make(chan struct{})
	engine.epoch++
	if cancel := engine.tunnelChange.cancel; cancel != nil {
		cancel()
	}
	tunnelDone, stealthDone := engine.tunnelChange.done, engine.stealthChange.done
	t, instance := engine.tunnel, engine.stealth
	engine.tunnel, engine.stealth = nil, nil
	engine.Unlock()
	if tunnelDone != nil {
		<-tunnelDone
	}
	if t != nil {
		t.stop()
	}
	if stealthDone != nil {
		<-stealthDone
	}
	if instance != nil {
		instance.stop()
	}
	engine.Lock()
	close(engine.draining)
	engine.draining = nil
	engine.Unlock()
}

// engineInfo is the JSON of fuze_engine_info. "xray" is null unless this
// build carries the verified, stamped Xray.
func engineInfo() string {
	info := struct {
		Engine       string   `json:"engine"`
		Go           string   `json:"go"`
		AmneziaWG    string   `json:"amneziawg"`
		AWGProtocols []string `json:"awgProtocols"`
		Xray         *string  `json:"xray"`
	}{Engine: engineName, Go: runtime.Version(), AmneziaWG: amneziaWGVersion,
		AWGProtocols: []string{amneziaWGProtocol}}
	if stealthStamped() {
		version := stealthBuild
		info.Xray = &version
	}
	data, err := json.Marshal(info)
	if err != nil {
		return `{"engine":"fuzeengine"}`
	}
	return string(data)
}
