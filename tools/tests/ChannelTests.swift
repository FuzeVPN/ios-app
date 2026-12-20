import Foundation

@main
struct ChannelTests {
    static func main() throws {
        let call = BridgeCall(method: "test", arguments: [
            "present": NSNull(), "yes": true, "one": NSNumber(value: 1), "decimal": 1.0,
            "milliseconds": NSNumber(value: Int64(1_900_000_000_555)),
            "diagnostic_trace_id": "c1", "diagnostic_span_id": 1
        ])
        try call.requireOnly(["yes", "one", "decimal", "milliseconds", "present"])
        precondition((try? call.requireOnly(["present"])) == nil)
        precondition(call.has("present") && !call.has("missing"))
        let missing = try call.optionalString("missing")
        let empty = try call.optionalString("present")
        precondition(missing == nil && empty == nil)
        precondition((try? call.bool("yes")) == true)
        precondition((try? call.bool("one")) == nil)
        precondition((try? call.int("one")) == 1)
        precondition((try? call.int("yes")) == nil)
        precondition((try? call.int("decimal")) == nil)
        precondition((try? call.int("milliseconds")) == 1_900_000_000_555)
        precondition((try? call.string("present")) == nil)
        precondition((try? call.string("yes")) == nil)

        let report = """
        {"schema_version":1,"report_id":"bea873be-e45b-4097-835e-34e4c04dbf32",
         "app_version":"1.4.0","app_build":80400,"report_type":"full","platform":"ios",
         "consent":{"mode":"manual","notice_version":1},"created_at":"2026-10-12T10:00:00.123456Z",
         "environment":{"os_family":"ios","os_major":16},"state":"connected",
         "events":[{"source":"native","stage":"handshake","event":"end","offset_ms":15}],
         "snapshot":{"bytes_sent":42,"ip_families":["ipv4","ipv6"]}}
        """
        let data = try DiagnosticPayload.encode(report)
        let object = try JSONSerialization.jsonObject(with: data) as? NSDictionary
        let expected = try JSONSerialization.jsonObject(with: Data(report.utf8)) as? NSDictionary
        precondition(object != nil && object == expected)
        for (from, to) in [
            ("manual", "automatic_opt_in"), ("ios", "android"),
            ("bytes_sent", "access_token"), ("handshake", "synthetic@example.invalid"),
            ("offset_ms", "private_key"), ("os_major", "account_id")
        ] {
            let unsafe = report.replacingOccurrences(of: from, with: to)
            precondition((try? DiagnosticPayload.encode(unsafe)) == nil)
        }
    }
}
