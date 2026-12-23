import Foundation

/// Where the Odit server is. Only https, apart from a server running on this
/// Mac: bank texts and the session never cross a network in the open.
public struct ServerAddress: Equatable, Sendable {
    public let url: URL

    public init?(_ typed: String) {
        var text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.contains("://") { text = "https://" + text }
        guard let parts = URLComponents(string: text), let host = parts.host?.lowercased(), !host.isEmpty,
              parts.user == nil, parts.password == nil
        else { return nil }
        let scheme = parts.scheme?.lowercased()
        guard scheme == "https" || (scheme == "http" && Self.thisMac.contains(host)) else { return nil }

        // The scheme, host and port alone: the paths are the app's.
        var clean = URLComponents()
        clean.scheme = scheme
        clean.host = host
        clean.port = parts.port
        guard let url = clean.url else { return nil }
        self.url = url
    }

    private static let thisMac: Set<String> = ["localhost", "127.0.0.1", "[::1]"]

    /// What the sign-in routes want in the Origin header. The live server
    /// answers on several hosts but trusts only its website's.
    var origin: String {
        let host = url.host() ?? ""
        return host == "s.odit.et" || host == "sp.odit.et" ? "https://odit.et" : url.absoluteString
    }

    public var text: String { url.absoluteString }

    // MARK: The person's own choice

    private static let key = "odit.apiBaseURL"
    /// 0.2.0 wrote this into the preferences on its first launch, so finding
    /// it there doesn't mean anyone chose it.
    private static let old = "http://localhost:3000"

    /// The address typed in Settings, or the app's own. An open http address
    /// counts as none: macOS never let 0.2.0 use one.
    public static func saved(in defaults: UserDefaults, otherwise usual: ServerAddress) -> ServerAddress {
        guard let text = defaults.string(forKey: key), text != old else { return usual }
        return ServerAddress(text) ?? usual
    }

    func save(in defaults: UserDefaults) { defaults.set(text, forKey: Self.key) }
}
