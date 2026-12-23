import Foundation
import Observation

/// Who is signed in on this Mac, and what a request may say about that.
@MainActor
@Observable
public final class Account {
    public enum State: Equatable, Sendable {
        case signedOut
        case signedIn(User)
    }

    public struct User: Codable, Equatable, Sendable {
        public let id: String
        public let name: String?
        public let email: String?
    }

    /// Whether this Mac's texts belong to the signed-in account.
    public enum Link: Equatable, Sendable {
        case unknown
        case linked
        /// Another account has this Mac. Nothing uploads: the texts would land there.
        case anotherAccount
    }

    /// The cookie and the server that gave it, so it never goes to another one.
    private struct Kept: Codable {
        let cookie: String
        let server: String
        var user: User
    }

    public private(set) var state: State = .signedOut
    public private(set) var link: Link = .unknown
    /// The server ended the session, so the person has to sign in again.
    public private(set) var expired = false
    public private(set) var deviceId: String
    public private(set) var server: Server

    private let secrets: Secrets
    private let defaults: UserDefaults
    private let device: DeviceID
    private var kept: Kept?

    private static let session = "odit.session"
    private static let signedOutOnPurpose = "odit.signedOutOnPurpose"
    private static let linkedAccount = "odit.linkedAccount"

    public init(server: Server, device: DeviceID, secrets: Secrets, defaults: UserDefaults) {
        self.server = server
        self.device = device
        self.secrets = secrets
        self.defaults = defaults
        deviceId = device.current()
        if let text = secrets.read(Self.session),
           let kept = try? JSONDecoder().decode(Kept.self, from: Data(text.utf8)), kept.server == server.address.text {
            self.kept = kept
            state = .signedIn(kept.user)
            if defaults.string(forKey: Self.linkedAccount) == kept.user.id { link = .linked }
        }
    }

    public var user: User? {
        if case .signedIn(let user) = state { return user }
        return nil
    }

    /// For the list and the charts: a signed-in account or nothing.
    var reading: Credential { kept.map { .session($0.cookie) } ?? .none }

    /// For uploads: the account, or the device ID for a Mac linked before
    /// sign-in existed or whose session ran out. Nil once someone has signed
    /// out on purpose, or when this Mac is another account's.
    var uploading: Credential? {
        if let kept { return link == .anotherAccount ? nil : .session(kept.cookie) }
        return defaults.bool(forKey: Self.signedOutOnPurpose) ? nil : .device(deviceId)
    }

    // MARK: Signing in

    public func signIn(google: GoogleSignIn, window: SignInWindow) async throws {
        let token = try await google.token(window: window, transport: server.transport)
        try await signIn("api/auth/sign-in/social", [
            "provider": "google",
            "callbackURL": "/api/auth/callback/google",
            "idToken": ["token": token.idToken, "nonce": token.nonce],
        ])
    }

    /// For accounts made before Google was the only way in.
    public func signIn(email: String, password: String) async throws {
        try await signIn("api/auth/sign-in/email", ["email": email, "password": password])
    }

    private struct SignedIn: Decodable { let user: User }

    private func signIn(_ path: String, _ body: [String: Any]) async throws {
        let request = server.request("POST", path, body: try JSONSerialization.data(withJSONObject: body), as: .none)
        let (data, response) = try await server.send(request)
        guard let cookie = Self.cookie(in: response) else { throw ServerError.unexpectedAnswer }
        // The answer names the account; the session does too, if it doesn't.
        let user: User
        if let answer = try? JSONDecoder().decode(SignedIn.self, from: data) {
            user = answer.user
        } else {
            user = try await server.json(SignedIn.self, server.request("GET", "api/auth/get-session", as: .session(cookie))).user
        }
        keep(Kept(cookie: cookie, server: server.address.text, user: user))
        defaults.removeObject(forKey: Self.signedOutOnPurpose)
        expired = false
        link = .unknown
        try await linkThisMac()
    }

    /// `name=value` of every cookie the answer sets, without their rules.
    static func cookie(in response: HTTPURLResponse) -> String? {
        let headers = response.allHeaderFields as? [String: String] ?? [:]
        let cookies = HTTPCookie.cookies(withResponseHeaderFields: headers, for: response.url ?? URL(fileURLWithPath: "/"))
        let pairs = cookies.filter { !$0.value.isEmpty }.map { "\($0.name)=\($0.value)" }
        return pairs.isEmpty ? nil : pairs.joined(separator: "; ")
    }

    // MARK: The session over time

    /// Asks the server whether the session still holds. A server that can't
    /// be reached changes nothing.
    public func refresh() async {
        guard let asked = kept else { return }
        do {
            let request = server.request("GET", "api/auth/get-session", as: .session(asked.cookie))
            let (data, _) = try await server.send(request)
            // Signed out or in again while this was on its way.
            guard kept?.cookie == asked.cookie else { return }
            if let answer = try? JSONDecoder().decode(SignedIn.self, from: data) {
                keep(Kept(cookie: asked.cookie, server: asked.server, user: answer.user))
            } else if String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines) == "null" {
                // better-auth's way of saying the session ran out.
                sessionEnded()
                return
            }
        } catch let error as ServerError where error.isAboutSession {
            if kept?.cookie == asked.cookie { sessionEnded() }
            return
        } catch {
            return
        }
        // Signed in with the network gone before this Mac was linked.
        if link == .unknown { try? await linkThisMac() }
    }

    private struct Registered: Decodable { let success: Bool }

    /// Puts this Mac on the account, so its texts show up there. A Mac 0.2.0
    /// linked through the website is already on it, which is fine too.
    public func linkThisMac() async throws {
        guard let user else { return }
        do {
            let body = try JSONSerialization.data(withJSONObject: ["deviceId": deviceId, "model": "Mac"])
            _ = try await server.json(Registered.self, server.request("POST", "api/v2/devices", body: body, as: reading))
            link = .linked
            defaults.set(user.id, forKey: Self.linkedAccount)
        } catch ServerError.refused(_, code: "DEVICE_OWNED_BY_OTHER", _) {
            link = .anotherAccount
            defaults.removeObject(forKey: Self.linkedAccount)
        }
    }

    public func signOut() async {
        let ending = reading
        forget()
        defaults.set(true, forKey: Self.signedOutOnPurpose)
        // Gone from this Mac either way; the server hears it if it can.
        guard case .session = ending else { return }
        _ = try? await server.transport.send(server.request("POST", "api/auth/sign-out", body: Data("{}".utf8), as: ending))
    }

    private func sessionEnded() {
        forget()
        expired = true
    }

    private func forget() {
        keep(nil)
        link = .unknown
        expired = false
    }

    private func keep(_ value: Kept?) {
        kept = value
        state = value.map { .signedIn($0.user) } ?? .signedOut
        let text = value.flatMap { try? JSONEncoder().encode($0) }.map { String(decoding: $0, as: UTF8.self) }
        secrets.write(Self.session, text)
    }

    // MARK: This Mac

    /// Takes on another device ID. False when it isn't one.
    public func use(deviceId typed: String) async -> Bool {
        guard device.set(typed) else { return false }
        deviceId = device.current()
        link = .unknown
        defaults.removeObject(forKey: Self.linkedAccount)
        try? await linkThisMac()
        return true
    }

    /// Another server knows nothing of this session, so it ends here.
    public func use(address: ServerAddress) {
        guard address != server.address else { return }
        address.save(in: defaults)
        server = Server(address: address, transport: server.transport, pause: server.pause)
        defaults.removeObject(forKey: Self.linkedAccount)
        forget()
    }
}
