// SPDX-License-Identifier: MPL-2.0
import Foundation

// Compile the actual TunnelMonitoring and TunnelState with a deterministic
// scheduler. Only the scheduled closure can advance the retry in these tests.
final class MonitorQueue {
    private var timer: (() -> Void)?
    func async(_ action: () -> Void) { action() }
    func asyncAfter(deadline: DispatchTime, execute action: @escaping () -> Void) {
        precondition(timer == nil, "Duplicate timer")
        timer = action
    }
    var pending: Bool { timer != nil }
    func tick() {
        guard let action = timer else { preconditionFailure("No retry was scheduled") }
        timer = nil
        action()
    }
}

enum StoreKeys {
    static let activeUser = "account", activeTunnel = "active", pendingTunnel = "pending"
    static let quickTileProfile = "tile"
    static func currentDevice(_ account: String) -> String { "device." + account }
}

final class SecureStore {
    struct Transaction {
        var records = [StoreKeys.activeUser: "a", StoreKeys.currentDevice("a"): "d"]
        func checkRestoration() throws {}
        func read(_ key: String) -> String? { records[key] }
        mutating func write(_ key: String, _ value: String) { records[key] = value }
        mutating func remove(_ key: String) { records[key] = nil }
    }
    var readFailures = 0, writeFailures = 0
    private var saved = Transaction()
    func read(_ key: String) throws -> String? { saved.read(key) }
    func remove(_ key: String) throws { try commit { $0.remove(key) } }
    func snapshot<T>(_ action: (Transaction) throws -> T) throws -> T {
        if readFailures > 0 {
            readFailures -= 1
            throw BridgeError("secure_storage_read_failed")
        }
        return try action(saved)
    }
    func commit(_ action: (inout Transaction) throws -> Void) throws {
        var next = saved
        try action(&next)
        if writeFailures > 0 {
            writeFailures -= 1
            throw BridgeError("secure_storage_write_failed")
        }
        saved = next
    }
}

final class MonitorProvider {
    enum Phase { case connecting, connected, reasserting, disconnecting, disconnected }
    var status = Phase.disconnected
    var cause = TunnelDisconnectCause.provider(TunnelError("openvpn_certificate_expired"))
    var statusDuringCauseRead: Phase?
    var loaded = false
    let authorized = true
    var running: Bool { status != .disconnected }
    func load() throws { loaded = true }
    func lastDisconnectCause() -> TunnelDisconnectCause {
        if let phase = statusDuringCauseRead {
            status = phase
            statusDuringCauseRead = nil
        }
        return cause
    }
    var client: MonitorProvider? { self }
    func status(timeout: Double) throws -> TunnelSessionStatus {
        TunnelSessionStatus(owner: .openvpn, phase: .tunnel, killSwitch: false, ipv4Only: true,
                            engineRunning: true, peerHealthy: true, connectInFlight: false, relayPort: nil)
    }
}

struct MonitorDependencies {
    var lifecycle: Self { self }
    func ticket() -> UInt64 { 1 }
    func isCurrent(_ ticket: UInt64) -> Bool { ticket == self.ticket() }
    func current<T>(_ ticket: UInt64, _ action: () throws -> T) throws -> T {
        precondition(isCurrent(ticket))
        return try action()
    }
    func revocation() throws -> [String: Any]? { nil }
    struct Path { let online = true }
    let current = Path()
    func countNetworks(_ status: TunnelSessionStatus) {}
    func follow(_ status: TunnelSessionStatus, accountId: String, deviceId: String,
                locationId: String, before: Path, after: Path, automatic: Bool) {}
}

final class TunnelModule {
    let queue = MonitorQueue(), manager = MonitorProvider()
    let paths = MonitorDependencies(), routes = MonitorDependencies()
    let session = MonitorDependencies(), openvpn = MonitorDependencies()
    let store: SecureStore
    var state = TunnelState()
    var nextCheckScheduled = false, retryUnseenEnd = false
    var deferredEnd: DeferredTunnelEnd?
    var lastSample: DispatchTime?, pendingStealthRefresh: DispatchTime?
    var errors = [String]()
    var startNotices = 0
    init(_ store: SecureStore) { self.store = store }
    func publish(_ status: String, _ message: String? = nil, owner: TunnelOwner? = nil) {
        state.update(status, message, owner: owner)
        if status == "error" { errors.append(message ?? "") }
        if message == "start_requires_app" { startNotices += 1 }
    }
    static func failure(_ error: TunnelError, owner: TunnelOwner) -> BridgeError { BridgeError(error.code) }
    func stop(interrupt: Bool) throws { preconditionFailure("Unexpected stop") }
    func refreshStealthEntries(ticket: UInt64) { preconditionFailure("Unexpected owner") }
    @discardableResult
    func clearActive() -> Bool {
        deferredEnd = nil
        retryUnseenEnd = false
        lastSample = nil
        pendingStealthRefresh = nil
        return state.clearTunnel(in: store)
    }
}

@main
struct TunnelMonitoringTests {
    static let reason = "openvpn_certificate_expired"

    static func fixture(pending: Bool = false) throws -> TunnelModule {
        let store = SecureStore()
        var record = ActiveTunnel(TunnelStage(
            accountId: "a", deviceId: "d", locationId: "p", locationName: "Paris",
            ipFamilies: ["ipv4"], owner: .openvpn,
            prepare: TunnelRequest(method: "openvpn.prepareConnection"),
            connect: TunnelRequest(method: "openvpn.connect")))
        if pending {
            try record.persistPending(in: store)
        } else {
            record.connectedAt = TunnelState.now - 20000
            try record.persist(in: store)
        }
        return TunnelModule(store)
    }

    static func deliveredOnce(_ app: TunnelModule) throws {
        precondition(app.errors == [reason], "Expected exactly one provider error")
        precondition(app.state.message == reason && app.state.owner == .openvpn)
        precondition(!app.queue.pending && !app.nextCheckScheduled)
        let active = try ActiveTunnel.read(from: app.store)
        let pending = try ActiveTunnel.readPending(from: app.store)
        precondition(active == nil && pending == nil)
        app.refresh(reload: true)
        precondition(app.errors == [reason])
        for _ in 1...2 {
            let relaunched = TunnelModule(app.store)
            relaunched.refresh(reload: true)
            precondition(relaunched.errors.isEmpty && !relaunched.queue.pending)
        }
    }

    static func backgroundEnd(pending: Bool) throws {
        for (reads, writes) in [(0, 0), (1, 0), (0, 1), (2, 1)] {
            let app = try fixture(pending: pending)
            app.store.readFailures = reads
            app.store.writeFailures = writes
            app.refresh(reload: true)
            for _ in 0..<(reads + writes) {
                precondition(app.errors.isEmpty && app.nextCheckScheduled && app.queue.pending)
                app.scheduleCheck() // A second observer must not queue a second retry.
                app.queue.tick()
            }
            try deliveredOnce(app)
        }
        let interrupted = try fixture(pending: pending)
        interrupted.store.writeFailures = 1
        interrupted.refresh()
        precondition(interrupted.errors.isEmpty && interrupted.queue.pending)
        // A new launch consumes the persisted record before the initial
        // process would retry. Its stale timer must not repeat the message.
        let relaunched = TunnelModule(interrupted.store)
        relaunched.refresh()
        try deliveredOnce(relaunched)
        interrupted.queue.tick()
        precondition(interrupted.errors.isEmpty && !interrupted.queue.pending)

        let ending = try fixture(pending: pending)
        ending.manager.status = .disconnecting
        ending.refresh()
        precondition(ending.state.status == "disconnecting" && ending.errors.isEmpty)
        ending.manager.status = .disconnected
        ending.queue.tick()
        try deliveredOnce(ending)
    }

    static func silentEnds() throws {
        for key in [StoreKeys.activeUser, StoreKeys.currentDevice("a")] {
            let changed = try fixture()
            changed.store.writeFailures = 1
            changed.refresh()
            try changed.store.commit { $0.write(key, "other") }
            changed.queue.tick()
            precondition(changed.errors.isEmpty && !changed.queue.pending)
            let saved = try ActiveTunnel.read(from: changed.store)
            precondition(saved == nil)
        }
        // A newly selected protocol cannot inherit the previous provider's
        // error, even if its record shares account, location and timestamp.
        let switched = try fixture()
        switched.store.writeFailures = 1
        switched.refresh()
        guard var replacement = try ActiveTunnel.read(from: switched.store) else {
            preconditionFailure("Failed cleanup lost the record")
        }
        replacement.owner = .wireguard
        try replacement.persist(in: switched.store)
        switched.manager.cause = .none
        switched.queue.tick()
        precondition(switched.errors.isEmpty && !switched.queue.pending)
        let remaining = try ActiveTunnel.read(from: switched.store)
        precondition(remaining == nil)

        for cause in [TunnelDisconnectCause.none, .unanswered, .provider(TunnelError("connection_cancelled"))] {
            let quiet = try fixture()
            quiet.manager.cause = cause
            quiet.store.writeFailures = 1
            quiet.refresh()
            quiet.queue.tick()
            precondition(quiet.errors.isEmpty && !quiet.queue.pending)
            let relaunched = TunnelModule(quiet.store)
            relaunched.refresh()
            precondition(relaunched.errors.isEmpty && !relaunched.queue.pending)
        }
    }

    static func startFromSettings(foreground: Bool, writeFailure: Bool) throws {
        let app = try fixture()
        if foreground {
            app.manager.status = .connected
            app.refresh()
            precondition(app.state.status == "connected" && app.state.owner == .openvpn)
        }
        app.manager.status = .disconnected
        app.manager.cause = .provider(TunnelError("start_requires_app"))
        app.store.writeFailures = writeFailure ? 1 : 0
        if foreground { app.queue.tick() }
        else { app.refresh(reload: true) }
        if writeFailure {
            precondition(app.startNotices == 0 && app.errors.isEmpty)
            app.manager.cause = .none
            app.queue.tick()
        }
        precondition(app.state.status == "idle" && app.state.message == "start_requires_app")
        precondition(app.state.owner == .none && app.errors.isEmpty && app.startNotices == 1)
        precondition(!app.queue.pending && !app.nextCheckScheduled)
        app.manager.cause = .provider(TunnelError("start_requires_app"))
        app.refresh(reload: true)
        precondition(app.startNotices == 1 && app.errors.isEmpty)
        for _ in 1...2 {
            let relaunched = TunnelModule(app.store)
            relaunched.manager.cause = app.manager.cause
            relaunched.refresh()
            precondition(relaunched.state.status == "idle" && relaunched.state.message == nil)
            precondition(relaunched.startNotices == 0 && relaunched.errors.isEmpty && !relaunched.queue.pending)
        }
    }

    static func main() throws {
        for pending in [false, true] {
            try backgroundEnd(pending: pending)
        }
        try silentEnds()
        let unsettled = try fixture()
        unsettled.manager.statusDuringCauseRead = .connected
        unsettled.refresh()
        precondition(unsettled.errors.isEmpty && unsettled.queue.pending)
        let retained = try ActiveTunnel.read(from: unsettled.store)
        precondition(retained != nil)
        unsettled.manager.status = .disconnected
        unsettled.queue.tick()
        try deliveredOnce(unsettled)
        for foreground in [false, true] {
            for writeFailure in [false, true] {
                try startFromSettings(foreground: foreground, writeFailure: writeFailure)
            }
        }
        let foreground = try fixture()
        foreground.store.readFailures = 1
        foreground.manager.status = .connected
        foreground.refresh()
        precondition(foreground.state.awaitingAssociation && foreground.state.owner == .none)
        precondition(foreground.state.map["location_id"] == nil)
        foreground.queue.tick()
        precondition(foreground.state.status == "connected")
        foreground.manager.status = .disconnected
        foreground.store.writeFailures = 1
        foreground.queue.tick()
        precondition(foreground.errors.isEmpty)
        foreground.manager.cause = .none // Do not lose the reason observed before the failed write.
        foreground.queue.tick()
        try deliveredOnce(foreground)
        print("TunnelMonitoring: timer, storage retries, foreground, relaunch and account change passed")
    }
}
