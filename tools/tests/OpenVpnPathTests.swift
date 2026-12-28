// SPDX-License-Identifier: MPL-2.0
//
// openvpn_test_sources.py supplies the production controller methods and
// PathObserver.State. The physical path and Core bridge are local doubles.

import Foundation

final class PathObserver {
    var current = State()
}

final class Host {
    let pathObserver = PathObserver()
    let cleared = DispatchSemaphore(value: 0)
    var health: Bool? = true
    func physicalInterfaceIndex() -> UInt32 { pathObserver.current.interfaceIndex }
    func updatePeerHealth(_ value: Bool?) {
        health = value
        if value == nil { cleared.signal() }
    }
}

final class FZOpenVPNClient {
    var isConnected = true
    var reconnects = 0
    var stalledGeneration: UInt64 = 0
    func reconnectTransport() { reconnects += 1 }
    func checkLiveness() -> UInt64 { stalledGeneration }
}

final class OpenVpnController {
    let host = Host()
    let lock = NSLock()
    let clientStorage: FZOpenVPNClient? = FZOpenVPNClient()
    var provider: Host? { host }
    var committedGeneration: UInt64? = 10
    var watchdog: DispatchSourceTimer?
    var transportPath: PathObserver.State?
    var observedPath: PathObserver.State?
    var transportReconnect: DispatchWorkItem?
    var diagnosticPhase = "connected"
    var reconnectCount = 0

    init(_ initial: PathObserver.State) {
        host.pathObserver.current = initial
        observedPath = initial
        openSocket()
    }

    func move(_ path: PathObserver.State, wake: Bool = false) {
        host.pathObserver.current = path
        if wake { systemDidWake() } else { defaultPathDidChange() }
    }

    func reopen() {
        clientStorage!.isConnected = false
        health(false)
        openSocket()
        clientStorage!.isConnected = true
        health(true)
    }

    // Deliver the queued block synchronously at the point under test.
    func fire(expecting count: Int) {
        guard let work = transportReconnect else { preconditionFailure("Missing path notification") }
        work.perform()
        work.cancel()
        precondition(clientStorage!.reconnects == count)
    }
}

@main
struct OpenVpnPathTests {
    static func main() {
        let cellular = PathObserver.State(satisfied: true, interfaceIndex: 2, interfaceName: "pdp_ip0")
        let wifi = PathObserver.State(satisfied: true, interfaceIndex: 6, interfaceName: "en0",
                                      supportsIPv4: true, gateways: ["192.168.1.1"])
        var office = wifi
        office.gateways = ["192.168.2.1"]
        var dual = wifi
        dual.supportsIPv6 = true
        let unchanged = OpenVpnController(wifi)
        unchanged.move(dual)
        unchanged.move(dual, wake: true)
        precondition(unchanged.transportReconnect == nil)

        // The interface may have a different address after an outage even
        // when its index and gateways are unchanged.
        var offline = wifi
        offline.satisfied = false
        for recovered in [false, true] {
            let returning = OpenVpnController(wifi)
            returning.move(offline)
            returning.fire(expecting: 0)
            returning.move(wifi)
            if recovered { returning.reopen() }
            returning.fire(expecting: recovered ? 0 : 1)
        }

        // A later move gets its own delay. The old work must not reconnect
        // the socket on a path that has not yet been delivered.
        let superseded = OpenVpnController(cellular)
        superseded.move(wifi)
        superseded.host.pathObserver.current = office
        superseded.fire(expecting: 0)
        superseded.defaultPathDidChange()
        superseded.fire(expecting: 1)

        for wake in [false, true] {
            for destination in [cellular, office] {
                let old = OpenVpnController(wifi)
                old.reopen()
                old.move(destination, wake: wake)
                old.fire(expecting: 1)

                let fresh = OpenVpnController(wifi)
                fresh.move(destination, wake: wake)
                fresh.reopen()
                fresh.fire(expecting: 0)

                let replaced = OpenVpnController(wifi)
                replaced.move(destination, wake: wake)
                replaced.committedGeneration = 11
                replaced.fire(expecting: 0)
            }
        }

        // A path change while Core negotiates cannot move the old socket
        // until CONNECTED arrives, even if the original delay expired.
        let late = OpenVpnController(cellular)
        late.clientStorage!.isConnected = false
        late.health(false)
        late.move(wifi)
        late.fire(expecting: 0)
        late.clientStorage!.isConnected = true
        late.health(true)
        late.fire(expecting: 1)

        let stalled = OpenVpnController(wifi)
        stalled.stalled(9)
        precondition(stalled.host.health == true)
        stalled.health(false)
        stalled.clientStorage!.stalledGeneration = 10
        stalled.watch()
        precondition(stalled.host.cleared.wait(timeout: .now() + 5) == .success)
        stalled.health(true)
        precondition(stalled.diagnosticPhase == "cleanup" && stalled.host.health == nil)
        precondition(stalled.committedGeneration == 10 && stalled.watchdog == nil)
        print("OpenVPN path, wake and stalled-generation checks passed")
    }
}
