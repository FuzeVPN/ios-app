// SPDX-License-Identifier: MPL-2.0
//
// Peer health of a running tunnel (port of wireguard_runtime_state.h). A
// historical handshake is valid on an idle link; only ongoing, unanswered
// outbound traffic with no new handshake is evidence of an unresponsive
// peer.

import Foundation

struct WireGuardPeerStats: Equatable {
    var tx: UInt64 = 0
    var rx: UInt64 = 0
    var handshake: UInt64 = 0

    init(tx: UInt64 = 0, rx: UInt64 = 0, handshake: UInt64 = 0) {
        self.tx = tx
        self.rx = rx
        self.handshake = handshake
    }
}

struct WireGuardPeerHealth {
    static let pendingGapMs: UInt64 = 60_000
    static let stallMs: UInt64 = 240_000

    private var previous = WireGuardPeerStats()
    private var pendingSince: UInt64 = 0
    private var lastSend: UInt64 = 0
    private var initialized = false
    private var pending = false
    private var stalled = false

    /// One observation; false when the peer is considered unresponsive.
    mutating func observe(_ current: WireGuardPeerStats, nowMs: UInt64) -> Bool {
        if current.handshake == 0 { return false }
        if !initialized || current.handshake != previous.handshake ||
            current.rx != previous.rx || current.tx < previous.tx {
            pending = false
            stalled = false
        } else if !stalled {
            // Two 25 s keepalive intervals plus sampling jitter. A longer
            // pause ends this run of traffic, even if the next sample has new TX.
            if pending && nowMs &- lastSend > WireGuardPeerHealth.pendingGapMs { pending = false }
            if current.tx > previous.tx {
                if !pending { pendingSince = nowMs }
                pending = true
                lastSend = nowMs
                // Only a new transmission can establish a stall. It is reported
                // until there is evidence of recovery, even if traffic then stops.
                stalled = nowMs &- pendingSince >= WireGuardPeerHealth.stallMs
            }
        }
        previous = current
        initialized = true
        return !stalled
    }

    mutating func reset() {
        self = WireGuardPeerHealth()
    }
}

/// Observation identity of the active peer (WireGuardActivePeer).
struct WireGuardActivePeer {
    private(set) var publicKey = ""
    private var health = WireGuardPeerHealth()

    var isActive: Bool { !publicKey.isEmpty }

    mutating func activate(publicKey: String, stats: WireGuardPeerStats, nowMs: UInt64) {
        self.publicKey = publicKey
        health.reset()
        _ = health.observe(stats, nowMs: nowMs)
    }

    mutating func stopped() {
        publicKey = ""
        health.reset()
    }

    mutating func observe(_ stats: WireGuardPeerStats, nowMs: UInt64) -> Bool {
        if publicKey.isEmpty { return false }
        return health.observe(stats, nowMs: nowMs)
    }
}

/// Answer to the solicitation sent after a wake that kept the engine's
/// sockets (same attachment). A Stealth connection, or a NAT mapping, lost
/// during sleep leaves the counters still: without a reception or a new
/// handshake within `windowMs` of the solicitation, the controller rebinds
/// as after a change of network. Not thread-safe (WireGuardController.lock).
struct WireGuardWakeCheck {
    /// Counted from the send. A lost handshake initiation is retransmitted
    /// after REKEY_TIMEOUT (5 s, plus up to 333 ms of jitter): its answer
    /// still arrives within the window on a working UDP path.
    static let windowMs: UInt64 = 6_000

    enum Outcome: Equatable {
        /// No check, or one that ended without evidence (nothing was sent).
        case idle
        /// The window is still open.
        case waiting
        /// A reception or a new handshake: the path works.
        case answered
        /// Traffic left during the whole window and nothing came back.
        case unanswered
    }

    private(set) var epoch: UInt64 = 0
    private var baseline: WireGuardPeerStats?
    private var deadline: UInt64 = 0

    init() {}

    var isArmed: Bool { baseline != nil }

    /// One path event of a running engine. A rebind (`moved`) or an offline
    /// wake ends the check; a wake on the same usable attachment starts
    /// another one and returns the token its baseline must carry. A path
    /// update on the same attachment keeps the check.
    mutating func pathEvent(wake: Bool, moved: Bool, satisfied: Bool) -> UInt64? {
        if moved || (wake && !satisfied) {
            cancel()
            return nil
        }
        guard wake else { return nil }
        cancel()
        return epoch
    }

    /// Opens the window once the solicitation was sent (`nowMs`), with the
    /// counters read before it. Refused once the wake was superseded
    /// (sleep, rebind, stop, newer wake) or already armed.
    @discardableResult
    mutating func arm(_ token: UInt64, stats: WireGuardPeerStats, nowMs: UInt64) -> Bool {
        guard token == epoch, baseline == nil else { return false }
        baseline = stats
        deadline = nowMs &+ WireGuardWakeCheck.windowMs
        return true
    }

    /// Sleep, rebind or stop: forgets the check and any pending baseline.
    mutating func cancel() {
        epoch &+= 1
        baseline = nil
    }

    /// One counter sample of the engine; ends the check unless `.waiting`.
    mutating func observe(_ stats: WireGuardPeerStats, nowMs: UInt64) -> Outcome {
        guard let baseline = baseline else { return .idle }
        if stats.rx != baseline.rx || stats.handshake != baseline.handshake {
            cancel()
            return .answered
        }
        guard nowMs >= deadline else { return .waiting }
        cancel()
        return stats.tx > baseline.tx ? .unanswered : .idle
    }
}
