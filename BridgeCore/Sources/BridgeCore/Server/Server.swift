import Foundation

/// How a request says who is asking.
public enum Credential: Equatable, Sendable {
    /// better-auth's session cookie, once someone has signed in.
    case session(String)
    /// This Mac's device ID. The server takes it for uploads only.
    case device(String)
    case none
}

public enum ServerError: Error, Equatable {
    /// 401. The code says why when it's about the device.
    case signedOut(code: String?)
    case refused(status: Int, code: String?, message: String?)
    /// Still failing after the retries: the server's own trouble, or too busy.
    case unavailable(status: Int)
    case offline(String)
    case unexpectedAnswer

    var isAboutSession: Bool {
        if case .signedOut = self { return true }
        return false
    }
}

public struct Server: Sendable {
    public typealias Pause = @Sendable (Double) async throws -> Void

    public let address: ServerAddress
    let transport: Transport
    let pause: Pause

    /// How often a request is sent again before giving up.
    static let retries = 3

    public init(address: ServerAddress, transport: Transport, pause: @escaping Pause = Server.sleep) {
        self.address = address
        self.transport = transport
        self.pause = pause
    }

    public static let sleep: Pause = { try await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }

    func request(_ method: String, _ path: String, query: [String: String] = [:], body: Data? = nil,
                 as credential: Credential) -> URLRequest {
        var parts = URLComponents(url: address.url.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty {
            parts.queryItems = query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        var request = URLRequest(url: parts.url!)
        request.httpMethod = method
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        if method != "GET" { request.setValue(address.origin, forHTTPHeaderField: "Origin") }
        switch credential {
        case .session(let cookie): request.setValue(cookie, forHTTPHeaderField: "Cookie")
        case .device(let id): request.setValue(id, forHTTPHeaderField: "x-odit-device-id")
        case .none: break
        }
        return request
    }

    /// One request, sent again when the network drops, the server is busy
    /// (429) or in trouble (5xx). Everything sent this way is safe to repeat:
    /// the server counts a text it already has as a duplicate.
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        try await retrying { try await transport.send(request) } check: { data, response in
            try Self.check(response, data)
        }
    }

    func json<T: Decodable>(_ type: T.Type, _ request: URLRequest) async throws -> T {
        let (data, _) = try await send(request)
        guard let value = try? JSONDecoder().decode(T.self, from: data) else { throw ServerError.unexpectedAnswer }
        return value
    }

    func retrying<A>(_ call: () async throws -> (A, HTTPURLResponse),
                     check: (A, HTTPURLResponse) async throws -> Void) async throws -> (A, HTTPURLResponse) {
        var attempt = 0
        while true {
            attempt += 1
            let wait: Double
            do {
                let (answer, response) = try await call()
                do {
                    try await check(answer, response)
                    return (answer, response)
                } catch ServerError.unavailable(let status) {
                    guard attempt <= Self.retries else { throw ServerError.unavailable(status: status) }
                    wait = Self.wait(response, attempt)
                }
            } catch let error as URLError {
                if error.code == .cancelled { throw CancellationError() }
                guard attempt <= Self.retries else { throw ServerError.offline(error.localizedDescription) }
                wait = Self.wait(nil, attempt)
            }
            try await pause(wait)
        }
    }

    /// What the server asked for, up to a minute, else 2, 4, 8 seconds.
    private static func wait(_ response: HTTPURLResponse?, _ attempt: Int) -> Double {
        if let asked = response?.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init), asked >= 0 {
            return min(asked, 60)
        }
        return pow(2, Double(attempt))
    }

    static func check(_ response: HTTPURLResponse, _ data: Data) throws {
        switch response.statusCode {
        case 200..<300: return
        case 401: throw ServerError.signedOut(code: Refusal(data).code)
        case 429, 500...: throw ServerError.unavailable(status: response.statusCode)
        case let status:
            let refusal = Refusal(data)
            throw ServerError.refused(status: status, code: refusal.code, message: refusal.message)
        }
    }

    /// `{ error, code }` from Odit's own routes, `{ message, code }` from the
    /// sign-in ones.
    private struct Refusal {
        var code: String?
        var message: String?

        init(_ data: Data) {
            let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            code = body?["code"] as? String
            message = body?["error"] as? String ?? body?["message"] as? String
        }
    }
}
