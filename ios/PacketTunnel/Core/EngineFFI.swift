// SPDX-License-Identifier: MPL-2.0
//
// Thin Swift wrappers over the C API of the Go engine (ios/engine,
// fuzeengine.h, go-engine spec section 4). Every profile buffer handed to
// the engine is zeroed as soon as the call returns; the engine copies what
// it needs. No function here formats an address, a key or a profile.

import Foundation
import os

/// Loggers of the extension. Messages carry fixed identifiers only.
enum TunnelLog {
    static let subsystem = Bundle.main.bundleIdentifier ?? "com.fuzevpn.app.tunnel"
    static let provider = Logger(subsystem: subsystem, category: "provider")
    static let engine = Logger(subsystem: subsystem, category: "engine")
    static let wireguard = Logger(subsystem: subsystem, category: "wireguard")
    static let relay = Logger(subsystem: subsystem, category: "relay")
}

/// Return codes of the engine. Declared here instead of importing the
/// header macros so that the parenthesized negative values never depend on
/// how the Clang importer treats them.
enum FuzeCode {
    static let ok: Int32 = 0
    static let invalidConfig: Int32 = -1
    static let engineConfig: Int32 = -2
    static let tun: Int32 = -3
    static let engineStart: Int32 = -4
    static let engineStopped: Int32 = -5
    static let engineStats: Int32 = -6
    static let network: Int32 = -7
    static let busy: Int32 = -8
    static let unknownHandle: Int32 = -9
    static let exhausted: Int32 = -10

    /// Windows diagnostic spelling of a code (go-engine spec 4.3).
    static func name(_ code: Int32) -> String {
        switch code {
        case ok: return "ok"
        case invalidConfig: return "invalid_config"
        case engineConfig: return "engine_config"
        case tun: return "adapter_create"
        case engineStart: return "engine_start"
        case engineStopped: return "engine_stopped"
        case engineStats: return "engine_stats"
        case network: return "network"
        case busy: return "busy"
        case unknownHandle: return "unknown_handle"
        case exhausted: return "exhausted"
        default: return "unknown"
        }
    }
}

/// One status sample of the running tunnel (`fuze_tunnel_status`).
struct EngineStatus: Equatable {
    var lastHandshakeUnixSeconds: Int64
    var rxBytes: UInt64
    var txBytes: UInt64
    /// Handshakes excluded, keepalives of the server included.
    var rxDataMessages: UInt64
    /// Packets of the device the engine routed to the server.
    var txDataPackets: UInt64
    var probePassed: Bool
    var stoppedCode: Int32

    /// Handshake time as the unsigned value Windows compares (0 = none).
    var handshake: UInt64 {
        lastHandshakeUnixSeconds > 0 ? UInt64(lastHandshakeUnixSeconds) : 0
    }

    /// Both session.status and trafficStatistics publish Unix milliseconds.
    var handshakeMilliseconds: Int64? {
        guard lastHandshakeUnixSeconds > 0, lastHandshakeUnixSeconds <= Int64.max / 1_000 else { return nil }
        return lastHandshakeUnixSeconds * 1_000
    }
}

/// Converts the C string handed to the log callback. Accepts both the
/// optional and the non-optional import of the pointer.
private func engineLogText(_ code: UnsafePointer<CChar>?) -> String? {
    guard let code = code else { return nil }
    // A future engine must never send arbitrary text to the unified log.
    // Keep this list in sync with allLogCodes in engine/logsink_test.go.
    let text = String(cString: code)
    switch text {
    case "wg_tun_io", "wg_config", "wg_start", "wg_bind", "wg_send",
         "wg_handshake", "wg_engine_error", "awg_invalid_config", "wg_invalid_config",
         "tun_open_failed", "probe_passed", "probe_http_failed", "probe_dns_failed",
         "xray_error", "xray_warning", "xray_dial_refused", "xray_bind_failed",
         "xray_stop_timeout", "xray_version_mismatch":
        return text
    default:
        return "engine_log_rejected"
    }
}

private func recordEngineLog(level: Int32, code: String) {
    switch level {
    case 3:
        TunnelLog.engine.error("engine \(code, privacy: .public)")
    case 2:
        TunnelLog.engine.warning("engine \(code, privacy: .public)")
    case 1:
        TunnelLog.engine.info("engine \(code, privacy: .public)")
    default:
        TunnelLog.engine.debug("engine \(code, privacy: .public)")
    }
}

/// C-convention log sink. It captures nothing, never blocks and never calls
/// back into the engine (go-engine spec 4.4).
private let fuzeEngineLogSink: fuze_log_fn = { _, level, code in
    guard let text = engineLogText(code) else { return }
    recordEngineLog(level: level, code: text)
}

/// Swift entry points of the engine. All functions are thread-safe; the
/// start and stop functions are bounded but may block briefly, so they are
/// never called on the main queue.
enum FuzeEngine {
    /// Largest profile the engine accepts (Windows `maxConfigSize`).
    static let maximumProfileBytes = 65536

    private static let loggerOnce: Void = {
        fuze_set_logger(nil, fuzeEngineLogSink)
    }()

    /// Installs the log sink once per process, before any other call.
    static func installLogger() {
        _ = loggerOnce
    }

    /// Engine description (`fuze_engine_info`), or nil when unreadable.
    static func info() -> [String: JSONValue]? {
        guard let pointer = fuze_engine_info() else { return nil }
        defer { fuze_free(pointer) }
        let text = String(cString: pointer)
        guard let data = text.data(using: .utf8),
              let value = try? JSONDecoder().decode(JSONValue.self, from: data) else {
            return nil
        }
        return value.objectValue
    }

    /// Runs `body` with the profile bytes, then wipes them whatever happens.
    private static func withProfile(
        _ profile: inout [UInt8],
        _ body: (UnsafeMutablePointer<UInt8>, Int) -> Int32
    ) -> Int32 {
        defer { SecureMemory.wipe(&profile) }
        guard !profile.isEmpty, profile.count <= maximumProfileBytes else {
            return FuzeCode.invalidConfig
        }
        return profile.withUnsafeMutableBufferPointer { buffer -> Int32 in
            guard let base = buffer.baseAddress else { return FuzeCode.invalidConfig }
            return body(base, buffer.count)
        }
    }

    /// Starts AmneziaWG on the utun descriptor. Handle >= 0 or a FuzeCode.
    static func startAmneziaWg(fileDescriptor: Int32, profile: inout [UInt8]) -> Int32 {
        withProfile(&profile) { base, count in
            fuze_awg_start(fileDescriptor, base, count)
        }
    }

    /// Starts plain WireGuard on the utun descriptor. Handle >= 0 or a FuzeCode.
    static func startWireGuard(fileDescriptor: Int32, profile: inout [UInt8]) -> Int32 {
        withProfile(&profile) { base, count in
            fuze_wg_start(fileDescriptor, base, count)
        }
    }

    /// One status sample, or the engine code when none is available.
    static func status(_ handle: Int32) -> Result<EngineStatus, EngineCallError> {
        var raw = fuze_tunnel_status()
        let code = fuze_tunnel_status_get(handle, &raw)
        guard code == FuzeCode.ok else { return .failure(EngineCallError(code: code)) }
        return .success(EngineStatus(
            lastHandshakeUnixSeconds: raw.last_handshake_unix_sec,
            rxBytes: raw.rx_bytes,
            txBytes: raw.tx_bytes,
            rxDataMessages: raw.rx_data_messages,
            txDataPackets: raw.tx_data_packets,
            probePassed: raw.probe_passed == 1,
            stoppedCode: raw.stopped_code
        ))
    }

    /// Sends the fixed solicitation queries through the tunnel, after
    /// renewing keys that aged past their life during a sleep.
    static func solicit(_ handle: Int32) {
        _ = fuze_tunnel_solicit(handle)
    }

    /// Re-resolves an IPv4 endpoint for the new path (NAT64), rebinds the
    /// engine sockets and renews aged keys after a network change or a wake.
    static func pathChanged(_ handle: Int32) {
        _ = fuze_tunnel_path_changed(handle)
    }

    /// Stops a tunnel handle (idempotent).
    static func stopTunnel(_ handle: Int32) {
        fuze_tunnel_stop(handle)
    }

    /// Starts the Stealth relay. Returns the handle (>= 0) and the loopback
    /// UDP port, or a FuzeCode and 0.
    static func startStealth(profile: inout [UInt8], boundInterface: UInt32) -> (code: Int32, port: UInt16) {
        var port: UInt16 = 0
        let code = withProfile(&profile) { base, count in
            fuze_stealth_start(base, count, boundInterface, &port)
        }
        return (code, code >= 0 ? port : 0)
    }

    /// 1 alive, 0 stopped, or FuzeCode.unknownHandle.
    static func stealthAlive(_ handle: Int32) -> Int32 {
        fuze_stealth_alive(handle)
    }

    /// Stops the Stealth relay (idempotent).
    static func stopStealth(_ handle: Int32) {
        fuze_stealth_stop(handle)
    }

    /// Stops every engine instance (provider teardown safety net).
    static func stopAll() {
        fuze_stop_all()
    }
}

/// An engine call that returned a FuzeCode instead of a value.
struct EngineCallError: Error, Equatable {
    var code: Int32
}
