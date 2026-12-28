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
    /// Packets routed to the peer, including unsuccessful UDP writes.
    var sentPackets: UInt64 = 0
    /// An engine that stopped itself still returns its last counters.
    var stoppedCode: Int32 = 0

    init(tx: UInt64 = 0, rx: UInt64 = 0, handshake: UInt64 = 0, sentPackets: UInt64 = 0,
         stoppedCode: Int32 = 0) {
        self.tx = tx
        self.rx = rx
        self.handshake = handshake
        self.sentPackets = sentPackets
        self.stoppedCode = stoppedCode
    }

    var hasHandshake: Bool { stoppedCode == 0 && handshake != 0 }

    func receivedTraffic(since first: WireGuardPeerStats) -> Bool {
        first.hasHandshake && hasHandshake && handshake == first.handshake && rx > first.rx
    }

    /// One generation owns all three cumulative counters. The utun reader
    /// counts a packet before the UDP write, so concurrent observations can
    /// have equal packet counts and still arrive in reverse byte order.
    func precedes(_ previous: WireGuardPeerStats) -> Bool {
        sentPackets < previous.sentPackets || tx < previous.tx || rx < previous.rx
    }

    func attemptedSend(since baseline: WireGuardPeerStats) -> Bool {
        tx > baseline.tx || sentPackets > baseline.sentPackets
    }
}

struct WireGuardPeerHealth {
    static let pendingGapMs: UInt64 = 60_000
    static let stallMs: UInt64 = 240_000

    private var previous = WireGuardPeerStats()
    private var pendingSince: UInt64 = 0
    private var lastSend: UInt64 = 0
    private var lastWrite: UInt64 = 0
    private var initialized = false
    private var pending = false
    private var stalled = false
    private(set) var needsRebind = false

    /// One observation; false when the peer is considered unresponsive.
    mutating func observe(_ current: WireGuardPeerStats, nowMs: UInt64) -> Bool {
        guard current.hasHandshake else { return false }
        guard !current.precedes(previous) else { return !stalled }
        if !initialized || current.handshake != previous.handshake || current.rx > previous.rx {
            pending = false
            stalled = false
            startWriteWindow(nowMs: nowMs)
        } else if current.attemptedSend(since: previous) {
            if current.tx > previous.tx { startWriteWindow(nowMs: nowMs) }
            if !stalled {
                // Two 25 s keepalive intervals plus sampling jitter. A longer
                // pause ends this run of traffic, even if the next sample has new TX.
                if pending && nowMs &- lastSend > WireGuardPeerHealth.pendingGapMs { pending = false }
                if !pending { pendingSince = nowMs }
                pending = true
                lastSend = nowMs
                // Only a new attempt can establish a stall. It is reported
                // until there is evidence of recovery, even if traffic then stops.
                stalled = nowMs &- pendingSince >= WireGuardPeerHealth.stallMs
            }
            // A remote silence can become a local write failure during
            // recovery. Reassess on new attempts, never on an idle sample.
            needsRebind = stalled && nowMs &- lastWrite >= WireGuardPeerHealth.pendingGapMs
        }
        previous = current
        initialized = true
        return !stalled
    }

    /// Old write failures say nothing about a new socket. Only an answer
    /// may clear the silence of the peer itself.
    mutating func startWriteWindow(nowMs: UInt64) {
        lastWrite = nowMs
        needsRebind = false
    }

    mutating func reset() {
        self = WireGuardPeerHealth()
    }
}

/// Observation identity of the active peer (WireGuardActivePeer).
struct WireGuardActivePeer {
    private(set) var publicKey = ""
    private var health = WireGuardPeerHealth()
    private var rebindIssued = false

    var isActive: Bool { !publicKey.isEmpty }
    var needsRebind: Bool { isActive && health.needsRebind }

    mutating func activate(publicKey: String, stats: WireGuardPeerStats, nowMs: UInt64) {
        self.publicKey = publicKey
        health.reset()
        rebindIssued = false
        _ = health.observe(stats, nowMs: nowMs)
    }

    mutating func stopped() {
        publicKey = ""
        health.reset()
        rebindIssued = false
    }

    mutating func observe(_ stats: WireGuardPeerStats, nowMs: UInt64) -> Bool {
        if publicKey.isEmpty { return false }
        let healthy = health.observe(stats, nowMs: nowMs)
        if healthy { rebindIssued = false }
        return healthy
    }

    mutating func socketsReopened(nowMs: UInt64) {
        health.startWriteWindow(nowMs: nowMs)
        rebindIssued = false
    }

    /// Status reads and the runtime share the same episode. The runtime
    /// issues the command once per silent peer on a given path.
    mutating func takeRebind() -> Bool {
        guard needsRebind, !rebindIssued else { return false }
        rebindIssued = true
        return true
    }
}

/// First seconds of a tunnel that just proved itself (InitialTunnelWatch of
/// Android). Some networks let the handshake and a few packets through, then
/// drop the rest. Both counters exclude the handshakes: a server answers any
/// data within ten seconds, with a keepalive at least, so packets left
/// unanswered for `freezeMs` prove a freeze, and an idle tunnel never does.
/// Not thread-safe (WireGuardController.lock).
struct WireGuardInitialWatch {
    static let probeIntervalMs: UInt64 = 5_000
    static let freezeMs: UInt64 = 15_000
    static let stableReceiveMs: UInt64 = 4_000
    /// Longest pause between two samples. A longer one is a sleep, which
    /// proves nothing about the network: the watch starts over.
    static let maximumGapMs: UInt64 = 3_000

    enum Action: Equatable {
        case wait
        /// Send traffic the server has to answer.
        case probe
        /// Steady answers, or nothing left unanswered: the watch is over.
        case stable
        /// Packets left and nothing came back: the watch is over.
        case frozen
    }

    private let start: UInt64
    private var sampledAt: UInt64
    private var nextProbe: UInt64
    private var previousSent: UInt64?
    private var previousReceived: UInt64 = 0
    private var firstReceive: UInt64?
    private var unansweredSince: UInt64?

    /// The server answered since the proof. Otherwise `.stable` only tells
    /// that the tunnel stayed idle.
    var answered: Bool { firstReceive != nil }

    init(nowMs: UInt64) {
        start = nowMs
        sampledAt = nowMs
        nextProbe = nowMs
    }

    /// One sample of the engine's data counters.
    mutating func observe(sent: UInt64, received: UInt64, nowMs: UInt64) -> Action {
        if nowMs < sampledAt || nowMs - sampledAt > WireGuardInitialWatch.maximumGapMs {
            self = WireGuardInitialWatch(nowMs: nowMs)
        }
        let elapsed = nowMs - start
        if let previous = previousSent {
            if sent < previous || received < previousReceived {
                firstReceive = nil
                unansweredSince = nil
            } else if received > previousReceived {
                // One early answer is compatible with a path that freezes
                // right after it.
                if let first = firstReceive {
                    if nowMs - first >= WireGuardInitialWatch.stableReceiveMs { return .stable }
                } else {
                    firstReceive = nowMs
                }
                unansweredSince = nil
            } else if sent > previous && unansweredSince == nil {
                unansweredSince = sampledAt
            }
        }
        previousSent = sent
        previousReceived = received
        sampledAt = nowMs
        if let since = unansweredSince {
            if nowMs - since >= WireGuardInitialWatch.freezeMs { return .frozen }
        } else if elapsed >= WireGuardInitialWatch.freezeMs {
            return .stable
        }
        guard nowMs >= nextProbe, elapsed < WireGuardInitialWatch.freezeMs else { return .wait }
        nextProbe = start + (elapsed / WireGuardInitialWatch.probeIntervalMs + 1) * WireGuardInitialWatch.probeIntervalMs
        return .probe
    }
}

/// WireGuard renews its keys every two minutes, and after fifteen seconds of
/// data left unanswered. Two handshakes closer than that renewal with no data
/// received in between tell that only the handshakes may pass. That is no
/// verdict: the first seconds are watched again. Not thread-safe
/// (WireGuardController.lock).
struct WireGuardSilentHandshakes {
    static let earlySeconds: UInt64 = 100

    private var handshake: UInt64 = 0
    private var received: UInt64 = 0

    init() {}

    /// One sample: the latest handshake (Unix seconds) and the data received,
    /// handshakes excluded.
    mutating func observe(handshake latest: UInt64, received data: UInt64) -> Bool {
        guard latest != handshake else { return false }
        let silent = handshake != 0 && latest > handshake && data == received &&
            latest - handshake < WireGuardSilentHandshakes.earlySeconds
        handshake = latest
        received = data
        return silent
    }
}

/// How long the recovery of a direct protocol waits for the server before
/// Automatic moves on: packets left for `windowMs` and nothing came back. Not
/// thread-safe (PacketTunnelProvider.workQueue).
struct WireGuardRecoveryWindow {
    /// Longer than the renewal of a session the server lost: fifteen seconds
    /// of unanswered data, then one handshake.
    static let windowMs: UInt64 = 20_000
    /// As for WireGuardInitialWatch: a longer pause is a sleep, or a path that
    /// was gone, and the wait starts over.
    static let maximumGapMs: UInt64 = 3_000

    private var sampledAt: UInt64
    private var previousSent: Int64?
    private var unansweredSince: UInt64?

    init(nowMs: UInt64) {
        sampledAt = nowMs
    }

    /// One sample of the data packets sent, while nothing is received.
    mutating func expired(sent: Int64, nowMs: UInt64) -> Bool {
        if nowMs < sampledAt || nowMs - sampledAt > WireGuardRecoveryWindow.maximumGapMs {
            self = WireGuardRecoveryWindow(nowMs: nowMs)
        }
        if let previous = previousSent {
            if sent < previous {
                unansweredSince = nil
            } else if sent > previous && unansweredSince == nil {
                unansweredSince = sampledAt
            }
        }
        previousSent = sent
        sampledAt = nowMs
        guard let since = unansweredSince else { return false }
        return nowMs - since >= WireGuardRecoveryWindow.windowMs
    }
}

/// Answer to the solicitation sent after a wake that kept the engine's
/// sockets (same attachment). A Stealth connection, or a NAT mapping, lost
/// during sleep leaves the counters still: without a reception or a new
/// handshake within `windowMs` of the solicitation, the controller rebinds
/// as after a change of network. The solicitation itself first renews keys
/// the server dropped during a long sleep (fuze_tunnel_solicit): the window
/// measures the path, not the age of the session. Not thread-safe
/// (WireGuardController.lock).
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
        return stats.attemptedSend(since: baseline) ? .unanswered : .idle
    }
}
