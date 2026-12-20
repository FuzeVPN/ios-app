import Foundation

struct RenewalResponse {
    let status: Int
    let body: Data
    let noStore: Bool
    let retryAfter: Int?
    let serverTime: Date
    let received: ContinuousClock.Instant

    var object: [String: Any]? {
        guard String(data: body, encoding: .utf8) != nil else { return nil }
        return try? JSONSerialization.jsonObject(with: body) as? [String: Any]
    }

    init(_ response: HTTPURLResponse, body: Data) {
        func httpDate(_ raw: String?) -> Date? {
            guard let raw else { return nil }
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
            return formatter.date(from: raw.trimmingCharacters(in: .whitespaces))
        }

        received = ContinuousClock().now
        let now = Date()
        status = response.statusCode
        self.body = body
        noStore = response.value(forHTTPHeaderField: "Cache-Control")?.split(separator: ",")
            .contains { $0.trimmingCharacters(in: .whitespaces).lowercased() == "no-store" } == true
        let issuedAt = httpDate(response.value(forHTTPHeaderField: "Date")) ?? now
        serverTime = issuedAt
        let raw = response.value(forHTTPHeaderField: "Retry-After")?.trimmingCharacters(in: .whitespaces)
        let seconds = raw.flatMap { Int($0) } ?? httpDate(raw).map { Int(floor($0.timeIntervalSince(issuedAt))) }
        retryAfter = seconds.map { min(86_400, max(0, $0)) }
    }
}

private final class RenewalDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        // A bearer credential is valid only for the original API request.
        completionHandler(nil)
    }
}

enum SessionRenewalAPI {
    static func rotate(_ pending: PendingRenewal,
                       isCurrent: @escaping () -> Bool) async -> RenewalResponse? {
        await send("session/" + pending.route.rawValue, token: pending.token,
                   body: pending.requestBody, isCurrent: isCurrent)
    }

    static func logout(_ token: String) async -> Int? {
        let response = await send("logout", token: token, body: nil, isCurrent: { true })
        return response?.status
    }

    private static func send(_ route: String, token: String, body: Data?,
                             isCurrent: @escaping () -> Bool) async -> RenewalResponse? {
        guard let url = URL(string: "https://api.fuzevpn.com/v1/auth/" + route),
              SessionGrant.validToken(token), isCurrent() else { return nil }
        let timeout = body == nil ? 10 : 20
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: TimeInterval(min(15, timeout)))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = TimeInterval(timeout)
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        let session = URLSession(configuration: configuration, delegate: RenewalDelegate(), delegateQueue: nil)
        let deadline = ContinuousClock().now.advanced(by: .seconds(timeout))
        return await withTaskGroup(of: RenewalResponse?.self) { tasks in
            tasks.addTask { [request] in
                do {
                    let (bytes, raw) = try await session.bytes(for: request)
                    guard let response = raw as? HTTPURLResponse else { return nil }
                    var body = Data()
                    for try await byte in bytes {
                        guard body.count < 16 * 1024 else { return nil }
                        body.append(byte)
                    }
                    return RenewalResponse(response, body: body)
                } catch {
                    // Transport errors may contain private request information.
                    return nil
                }
            }
            tasks.addTask {
                while !Task.isCancelled && isCurrent() && ContinuousClock().now < deadline {
                    try? await Task.sleep(for: .milliseconds(100))
                }
                return nil
            }
            let result = await tasks.next()
            tasks.cancelAll()
            session.invalidateAndCancel()
            return result ?? nil
        }
    }
}
