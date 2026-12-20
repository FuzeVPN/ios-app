import Foundation

/// A document export can leave the app container. Accept only the field names
/// of the Dart v1 projection, including the fields in each event and check.
/// Re-encode the validated object so duplicate JSON members cannot survive.
enum DiagnosticPayload {
    private static let limit = 512 * 1024
    private static let fields: Set<String> = [
        "schema_version", "report_id", "report_type", "platform", "created_at", "protocol",
        "app_version", "app_build", "state", "occurrences", "truncated", "dropped_events",
        "consent", "environment", "error", "snapshot", "checks", "events"
    ]
    private static let groups: [String: Set<String>] = [
        "consent": ["mode", "notice_version"],
        "environment": ["architecture", "os_family", "os_major", "network_type", "build_mode"],
        "error": ["domain", "code", "operation", "stage", "http_status"],
        "snapshot": [
            "kill_switch_requested", "kill_switch_verified", "traffic_blocked", "always_on", "lockdown",
            "handshake_age_ms", "connection_duration_ms", "freshness_ms", "bytes_sent", "bytes_received",
            "reconnect_count", "phase", "recovery_state", "certificate_state", "cleanup_state", "ip_families"
        ],
        "events": [
            "source", "stage", "event", "offset_ms", "code", "http_status", "duration_ms",
            "span_id", "parent_span_id"
        ],
        "checks": ["id", "result", "code", "duration_ms", "age_ms"]
    ]

    private static func safeField(_ key: String, _ value: Any) -> Bool {
        if key == "ip_families" {
            guard let list = value as? [String], list.count <= 2 else { return false }
            return list.allSatisfy { $0 == "ipv4" || $0 == "ipv6" }
        }
        if let text = value as? String {
            return text.utf8.count <= 64 && text.range(of: #"\A[a-z0-9_]+\z"#, options: .regularExpression) != nil
        }
        return value is NSNumber
    }

    static func encode(_ json: String) throws -> Data {
        let invalid = BridgeError("diagnostic_export_invalid")
        guard json.utf8.count <= limit,
              let report = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
              fields.isSuperset(of: report.keys),
              report["schema_version"] as? Int == 1, report["platform"] as? String == "ios",
              let type = report["report_type"] as? String, ["simple", "full"].contains(type),
              let consent = report["consent"] as? [String: Any], consent["mode"] as? String == "manual",
              let id = report["report_id"] as? String, UUID(uuidString: id) != nil,
              let created = report["created_at"] as? String,
              created.range(of: #"\A\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d\.\d{3,6}Z\z"#, options: .regularExpression) != nil,
              let version = report["app_version"] as? String, version.utf8.count <= 64,
              version.range(of: #"\A[0-9]+(?:\.[0-9]+){2,3}(?:[+-](?:dev|beta|rc)(?:\.[0-9]+)?|\+[0-9]+)?\z"#,
                            options: .regularExpression) != nil else { throw invalid }
        for (key, value) in report {
            if let keys = groups[key] {
                let rows: [[String: Any]]
                if key == "events" || key == "checks" {
                    guard let list = value as? [[String: Any]] else { throw invalid }
                    rows = list
                } else {
                    guard let group = value as? [String: Any] else { throw invalid }
                    rows = [group]
                }
                for row in rows {
                    guard keys.isSuperset(of: row.keys),
                          row.allSatisfy({ safeField($0.key, $0.value) }) else { throw invalid }
                }
            } else if !["report_id", "created_at", "app_version"].contains(key), !safeField(key, value) {
                throw invalid
            }
        }
        guard let data = try? JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]),
              data.count <= limit else { throw invalid }
        return data
    }
}
