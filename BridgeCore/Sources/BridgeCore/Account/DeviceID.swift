import Foundation

/// This Mac's ID on the server. Every text already uploaded hangs off it, so
/// 0.2.0 kept it in three places and this reads the same three: a file, the
/// preferences and the Keychain, then the places from before the app's rename.
public struct DeviceID {
    static let key = "odit.clientId"
    static let service = "com.robi.OditBridge"
    static let oldService = "com.ayautomate.OditBridge"

    let defaults: UserDefaults
    let secrets: Secrets
    let oldSecrets: Secrets
    /// ~/Library, or a folder of the test's own.
    let library: URL

    public init(defaults: UserDefaults, secrets: Secrets, oldSecrets: Secrets, library: URL) {
        self.defaults = defaults
        self.secrets = secrets
        self.oldSecrets = oldSecrets
        self.library = library
    }

    private func file(_ service: String) -> URL {
        library.appending(path: "Application Support/\(service)/device-id.txt")
    }

    /// The ID, made on the first launch ever.
    public func current() -> String {
        // The Keychain comes last: macOS asks the person before letting an app
        // signed by someone else read an item, and the other two hold the same.
        if let id = valid(try? String(contentsOf: file(Self.service), encoding: .utf8)) {
            if defaults.string(forKey: Self.key) != id { defaults.set(id, forKey: Self.key) }
            return id
        }
        if let id = valid(defaults.string(forKey: Self.key)) ?? valid(secrets.read(Self.key)) {
            writeFile(id)
            defaults.set(id, forKey: Self.key)
            return id
        }
        let id = old() ?? UUID().uuidString.lowercased()
        set(id)
        return id
    }

    /// False when it isn't a device ID.
    @discardableResult
    public func set(_ typed: String) -> Bool {
        guard let id = valid(typed) else { return false }
        writeFile(id)
        defaults.set(id, forKey: Self.key)
        secrets.write(Self.key, id)
        return true
    }

    private func old() -> String? {
        let preferences = library.appending(path: "Preferences/\(Self.oldService).plist")
        let plist = (try? Data(contentsOf: preferences))
            .flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) } as? [String: Any]
        return valid(try? String(contentsOf: file(Self.oldService), encoding: .utf8))
            ?? valid(plist?[Self.key] as? String)
            ?? valid(oldSecrets.read(Self.key))
    }

    private func valid(_ text: String?) -> String? {
        guard let id = text?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), UUID(uuidString: id) != nil
        else { return nil }
        return id
    }

    private func writeFile(_ id: String) {
        let file = file(Self.service)
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(id.utf8).write(to: file, options: .atomic)
    }
}
