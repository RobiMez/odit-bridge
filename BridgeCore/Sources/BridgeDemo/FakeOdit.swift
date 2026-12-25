#if DEBUG
import BridgeCore
import Foundation

/// An Odit server in memory, answering as odit-mono's routes do: who may ask
/// for what, which texts count as duplicates, and how reading them reports.
public final class FakeOdit: Transport, @unchecked Sendable {
    public struct Account: Sendable {
        public let id: String
        public let name: String
        public let email: String
        public init(id: String, name: String, email: String) {
            self.id = id
            self.name = name
            self.email = email
        }
    }

    public enum Trouble {
        case status(Int, body: String = "{}", headers: [String: String] = [:])
        case offline
    }

    private let lock = NSRecursiveLock()

    // MARK: What it knows

    /// Email to account. The password is always "password".
    public var accounts: [String: Account] = [:]
    /// The account Google's sign-in comes back as.
    public var googleAccount: Account?
    /// Live sessions, cookie to account id.
    public var sessions: [String: String] = [:]
    /// Device id to its owner's account id; nil while it has none.
    public var devices: [String: String?] = [:]
    public private(set) var texts: [[String: String]] = []
    /// Rows of GET /messages, as JSON.
    public var transactions: [[String: Any]] = []
    public var categories: [[String: Any]] = []
    /// Where a move between someone's own accounts is filed.
    public var internalCategory: Int?
    /// What the charts get.
    public var summary: [String: Any] = [:]
    /// Turns an uploaded text into a transaction when finalize runs.
    public var reader: ([String: String]) -> [String: Any]? = { _ in nil }

    /// What finalize says before it closes.
    public var finalizeLines = ["event: status", "data: {\"step\":\"extract\"}", ": hb", "event: done", "data: {\"message\":\"ok\"}"]
    /// Answers to give before the real one, by path.
    public var troubles: [String: [Trouble]] = [:]
    /// Seconds each answer takes, so a demo shows its states.
    public var delay = 0.0
    /// Runs once, after the first page of the list has been answered.
    public var afterFirstPage: (() -> Void)?
    public private(set) var requests: [URLRequest] = []

    public init() {}

    public func requests(to path: String) -> [URLRequest] {
        lock.withLock { requests.filter { $0.url?.path().hasSuffix(path) == true } }
    }

    // MARK: Transport

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lock.withLock { requests.append(request) }
        let answered = Result { try lock.withLock { try answer(request) } }
        if delay > 0 { try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
        return try answered.get()
    }

    public func lines(_ request: URLRequest) async throws -> (HTTPURLResponse, AsyncThrowingStream<String, Error>) {
        let (data, response) = try await send(request)
        let lines = String(decoding: data, as: UTF8.self).split(separator: "\n").map(String.init)
        let delay = delay
        return (response, AsyncThrowingStream { continuation in
            Task {
                for line in lines {
                    if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
                    if line == "drop" { return continuation.finish(throwing: URLError(.networkConnectionLost)) }
                    continuation.yield(line)
                }
                continuation.finish()
            }
        })
    }

    private func answer(_ request: URLRequest) throws -> (Data, HTTPURLResponse) {
        let path = request.url!.path()
        if let key = troubles.keys.first(where: { path.hasSuffix($0) }), !troubles[key]!.isEmpty {
            switch troubles[key]!.removeFirst() {
            case .offline: throw URLError(.notConnectedToInternet)
            case .status(let status, let body, let headers): return reply(request, status, Data(body.utf8), headers)
            }
        }
        let body = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        let parts = path.split(separator: "/").map(String.init)

        if request.url?.host() == "oauth2.googleapis.com" { return json(request, 200, ["id_token": "google-id-token"]) }
        switch (request.httpMethod ?? "GET", path) {
        case ("GET", "/api/providers"): return json(request, 200, ["providers": [] as [Any]])
        case ("POST", "/api/auth/sign-in/social"):
            guard let account = googleAccount, (body["idToken"] as? [String: Any])?["token"] as? String == "google-id-token"
            else { return json(request, 401, ["code": "INVALID_TOKEN", "message": "Invalid token"]) }
            return signIn(request, account)
        case ("POST", "/api/auth/sign-in/email"):
            guard let account = accounts[body["email"] as? String ?? ""], body["password"] as? String == "password"
            else { return json(request, 401, ["code": "INVALID_EMAIL_OR_PASSWORD", "message": "Invalid email or password"]) }
            return signIn(request, account)
        case ("GET", "/api/auth/get-session"):
            guard let account = account(request) else { return reply(request, 200, Data("null".utf8)) }
            return json(request, 200, ["session": [:] as [String: Any], "user": user(account)])
        case ("POST", "/api/auth/sign-out"):
            sessions[request.value(forHTTPHeaderField: "Cookie") ?? ""] = nil
            return json(request, 200, ["success": true])
        case ("POST", "/api/v2/sync/sms"), ("POST", "/api/v2/sync/finalize"):
            return upload(request, path, body)
        default: break
        }

        // Everything else wants a session, and a device that is its own.
        guard let account = account(request) else { return json(request, 401, ["error": "Unauthorized"]) }
        if path == "/api/v2/devices" { return register(request, body, account) }
        if path == "/api/v2/categories/me" { return json(request, 200, ["success": true, "data": categories]) }
        guard parts.count >= 4, devices[parts[3]] == .some(account.id) else {
            return json(request, 404, ["success": false, "error": "Device not found"])
        }
        switch (request.httpMethod!, parts.count) {
        case ("GET", 4): return list(request)
        case ("GET", 5) where parts[2] == "messages":
            guard let row = transactions.first(where: { $0["id"] as? Int == Int(parts[4]) }) else {
                return json(request, 404, ["success": false, "error": "Message not found"])
            }
            return json(request, 200, ["success": true, "data": row])
        case ("GET", 5) where parts[2] == "charts": return json(request, 200, ["success": true, "data": summary])
        case ("PATCH", 5), ("POST", 6): return change(request, Int(parts[4]), body)
        default: return json(request, 404, ["error": "Not found"])
        }
    }

    // MARK: Routes

    private func user(_ account: Account) -> [String: Any] { ["id": account.id, "name": account.name, "email": account.email] }

    private func account(_ request: URLRequest) -> Account? {
        guard let id = request.value(forHTTPHeaderField: "Cookie").flatMap({ sessions[$0] }) else { return nil }
        return ([googleAccount].compactMap { $0 } + accounts.values).first { $0.id == id }
    }

    private func signIn(_ request: URLRequest, _ account: Account) -> (Data, HTTPURLResponse) {
        let value = "session-\(sessions.count + 1)-\(account.id)"
        sessions["better-auth.session_token=\(value)"] = account.id
        return json(request, 200, ["redirect": false, "user": user(account)],
                    ["Set-Cookie": "better-auth.session_token=\(value); Path=/; HttpOnly; Secure; SameSite=Lax"])
    }

    private func register(_ request: URLRequest, _ body: [String: Any], _ account: Account) -> (Data, HTTPURLResponse) {
        let id = body["deviceId"] as? String ?? ""
        if case .some(.some(let owner)) = devices[id], owner != account.id {
            return json(request, 400, ["success": false, "error": "Device already registered to another account",
                                       "code": "DEVICE_OWNED_BY_OTHER"])
        }
        devices[id] = .some(account.id)
        return json(request, 200, ["success": true])
    }

    private func upload(_ request: URLRequest, _ path: String, _ body: [String: Any]) -> (Data, HTTPURLResponse) {
        let id = body["clientId"] as? String ?? ""
        if let header = request.value(forHTTPHeaderField: "x-odit-device-id") {
            guard let owner = devices[header] else { return json(request, 401, ["error": "Unknown device", "code": "DEVICE_UNKNOWN"]) }
            guard owner != nil else { return json(request, 401, ["error": "Not linked", "code": "DEVICE_NOT_LINKED"]) }
        } else {
            guard let account = account(request) else { return json(request, 401, ["error": "Unauthorized"]) }
            if case .some(.some(let owner)) = devices[id], owner != account.id {
                return json(request, 403, ["error": "Device belongs to another account"])
            }
            devices[id] = .some(account.id)
        }
        if path.hasSuffix("finalize") {
            if finalizeLines.contains("event: done") {
                let known = Set(transactions.compactMap { $0["rawId"] as? String })
                transactions += texts.filter { !known.contains($0["id"]!) }.compactMap(reader)
            }
            return reply(request, 200, Data(finalizeLines.joined(separator: "\n").utf8))
        }
        let sent = (body["messages"] as? [[String: Any]] ?? []).map { $0.compactMapValues { $0 as? String } }
        var new = 0
        for text in sent {
            // The server's two rules: same id and date, or same date and words.
            if texts.contains(where: { $0["date"] == text["date"] && ($0["id"] == text["id"] || $0["body"] == text["body"]) }) { continue }
            texts.append(text)
            new += 1
        }
        return json(request, 200, ["status": "ok", "received": sent.count, "newMessages": new, "duplicates": sent.count - new])
    }

    private func list(_ request: URLRequest) -> (Data, HTTPURLResponse) {
        let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func number(_ name: String) -> Int { query.first { $0.name == name }?.value.flatMap(Int.init) ?? 0 }
        let asked = query.contains { $0.name == "financial" && $0.value == "true" }
            ? transactions.filter { !["", "0", "0.00"].contains($0["principalAmount"] as? String ?? "") } : transactions
        let sorted = asked.sorted { Double($0["rawDate"] as! String)! > Double($1["rawDate"] as! String)! }
        let page = Array(sorted.dropFirst(number("skip")).prefix(number("limit")))
        defer {
            afterFirstPage?()
            afterFirstPage = nil
        }
        return json(request, 200, ["success": true, "data": page, "pagination": [
            "total": sorted.count, "limit": number("limit"), "skip": number("skip"),
            "hasMore": number("skip") + page.count < sorted.count,
        ] as [String: Any]])
    }

    private func change(_ request: URLRequest, _ id: Int?, _ body: [String: Any]) -> (Data, HTTPURLResponse) {
        guard let i = transactions.firstIndex(where: { $0["id"] as? Int == id }) else {
            return json(request, 404, ["success": false, "error": "Message not found"])
        }
        if let isInternal = body["isInternal"] as? Bool {
            transactions[i]["isInternalTransfer"] = isInternal
            transactions[i]["categoryId"] = isInternal ? internalCategory : nil
        }
        for name in ["categoryId", "reason"] where body.keys.contains(name) { transactions[i][name] = body[name] }
        // The real answer to a change leaves the joined names out.
        return json(request, 200, ["success": true, "data": transactions[i].filter { $0.key != "extractionParticipants" }])
    }

    private func json(_ request: URLRequest, _ status: Int, _ body: [String: Any],
                      _ headers: [String: String] = [:]) -> (Data, HTTPURLResponse) {
        reply(request, status, try! JSONSerialization.data(withJSONObject: body), headers)
    }

    private func reply(_ request: URLRequest, _ status: Int, _ body: Data,
                       _ headers: [String: String] = [:]) -> (Data, HTTPURLResponse) {
        (body, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!)
    }
}
#endif
