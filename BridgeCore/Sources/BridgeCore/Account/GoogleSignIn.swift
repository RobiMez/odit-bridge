import CryptoKit
import Foundation

/// Opens a sign-in page and waits for the address it comes back to. The app
/// does it in macOS's own sign-in window.
@MainActor
public protocol SignInWindow {
    func open(_ url: URL, returningTo scheme: String) async throws -> URL
}

public enum SignInError: Error, Equatable {
    /// The person closed the window.
    case closed
    case google(String)
}

/// Google sign-in as an installed app: a code with PKCE, swapped for an ID
/// token. The token is asked for in the web client's name, which is the one
/// the server already accepts from the phones, so the server needs no change.
public struct GoogleSignIn: Sendable {
    public struct Token: Equatable, Sendable {
        let idToken: String
        let nonce: String
    }

    let clientId: String
    let audience: String

    public init(clientId: String, audience: String) {
        self.clientId = clientId
        self.audience = audience
    }

    /// Google's own form: the client ID backwards.
    var scheme: String { clientId.split(separator: ".").reversed().joined(separator: ".") }
    private var redirect: String { "\(scheme):/oauth2redirect" }

    struct Attempt {
        let url: URL
        let state: String
        let verifier: String
        let nonce: String
    }

    func attempt() -> Attempt {
        let state = Self.random(), verifier = Self.random(), nonce = Self.random()
        var page = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        page.queryItems = [
            URLQueryItem(name: "client_id", value: clientId),
            URLQueryItem(name: "redirect_uri", value: redirect),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "scope", value: "openid email profile"),
            URLQueryItem(name: "code_challenge", value: Self.challenge(verifier)),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "nonce", value: nonce),
            URLQueryItem(name: "state", value: state),
            URLQueryItem(name: "audience", value: audience),
            URLQueryItem(name: "prompt", value: "select_account"),
        ]
        return Attempt(url: page.url!, state: state, verifier: verifier, nonce: nonce)
    }

    @MainActor
    func token(window: SignInWindow, transport: Transport) async throws -> Token {
        let attempt = attempt()
        let back = try await window.open(attempt.url, returningTo: scheme)
        let code = try Self.code(in: back, state: attempt.state)

        var form = URLComponents()
        form.queryItems = [
            URLQueryItem(name: "client_id", value: clientId),
            URLQueryItem(name: "code", value: code),
            URLQueryItem(name: "code_verifier", value: attempt.verifier),
            URLQueryItem(name: "grant_type", value: "authorization_code"),
            URLQueryItem(name: "redirect_uri", value: redirect),
            URLQueryItem(name: "audience", value: audience),
        ]
        var swap = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        swap.httpMethod = "POST"
        swap.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        // URLComponents leaves "+" alone, which a form reads as a space.
        swap.httpBody = Data((form.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B").utf8)

        let (data, response): (Data, HTTPURLResponse)
        do {
            (data, response) = try await transport.send(swap)
        } catch let error as URLError {
            throw ServerError.offline(error.localizedDescription)
        }
        let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard response.statusCode == 200, let idToken = body?["id_token"] as? String else {
            throw SignInError.google(body?["error_description"] as? String ?? body?["error"] as? String
                ?? "Google answered \(response.statusCode)")
        }
        return Token(idToken: idToken, nonce: attempt.nonce)
    }

    static func code(in back: URL, state: String) throws -> String {
        let items = URLComponents(url: back, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        // Someone else's answer, slipped into this window, has another state.
        guard value("state") == state else { throw SignInError.google("The answer wasn't for this sign-in") }
        if let error = value("error") {
            throw error == "access_denied" ? SignInError.closed : SignInError.google(error)
        }
        guard let code = value("code"), !code.isEmpty else { throw SignInError.google("Google sent no code") }
        return code
    }

    static func challenge(_ verifier: String) -> String { base64url(Data(SHA256.hash(data: Data(verifier.utf8)))) }

    private static func random() -> String {
        base64url(Data((0..<32).map { _ in UInt8.random(in: .min ... .max) }))
    }

    private static func base64url(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
