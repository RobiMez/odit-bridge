import Foundation
import Security

/// Small secrets by name. The app keeps them in the Keychain, the tests in memory.
public protocol Secrets: Sendable {
    func read(_ name: String) -> String?
    func write(_ name: String, _ value: String?)
}

/// The login Keychain, under the service name 0.2.0 already uses.
public struct Keychain: Secrets {
    public let service: String

    public init(service: String) { self.service = service }

    private func item(_ name: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: name,
        ]
    }

    public func read(_ name: String) -> String? {
        var query = item(name)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var found: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &found) == errSecSuccess, let data = found as? Data
        else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public func write(_ name: String, _ value: String?) {
        guard let value else {
            SecItemDelete(item(name) as CFDictionary)
            return
        }
        let data = [kSecValueData as String: Data(value.utf8)]
        guard SecItemUpdate(item(name) as CFDictionary, data as CFDictionary) == errSecItemNotFound else { return }
        var fresh = item(name).merging(data) { $1 }
        // Stays on this Mac: a restored backup elsewhere has to sign in again.
        fresh[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(fresh as CFDictionary, nil)
    }
}
