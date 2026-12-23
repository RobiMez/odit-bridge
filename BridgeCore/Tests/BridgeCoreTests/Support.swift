import BridgeDemo
import Foundation
import XCTest
@testable import BridgeCore

/// Secrets in memory, so no test touches a real Keychain.
final class MemorySecrets: Secrets, @unchecked Sendable {
    var kept: [String: String] = [:]
    private(set) var reads = 0
    func read(_ name: String) -> String? {
        reads += 1
        return kept[name]
    }
    func write(_ name: String, _ value: String?) { kept[name] = value }
}

/// Preferences in memory. A suite of its own would leave a file in
/// ~/Library/Preferences for every test, even after its domain is removed.
final class MemoryDefaults: UserDefaults {
    private var kept: [String: Any] = [:]
    init() { super.init(suiteName: "BridgeCoreTests")! }
    override func object(forKey name: String) -> Any? { kept[name] }
    override func set(_ value: Any?, forKey name: String) { kept[name] = value }
    override func removeObject(forKey name: String) { kept[name] = nil }
}

final class Waits: @unchecked Sendable {
    var seconds: [Double] = []
}

/// A Mac of the test's own: a folder for its Library, its preferences and
/// Keychain, a Messages database and a server.
@MainActor
final class TestMac {
    static let deviceId = "11111111-2222-4333-8444-555555555555"
    nonisolated static let address = ServerAddress("https://odit.test")!
    static let sara = FakeOdit.Account(id: "user-sara", name: "Sara Example", email: "sara@example.com")
    static let dawit = FakeOdit.Account(id: "user-dawit", name: "Dawit Example", email: "dawit@example.com")

    let folder: URL
    let defaults: UserDefaults = MemoryDefaults()
    let secrets = MemorySecrets(), oldSecrets = MemorySecrets()
    let messages: FakeMessages
    let odit = FakeOdit()
    let waits = Waits()

    init() {
        folder = FileManager.default.temporaryDirectory.appending(path: "BridgeCoreTests/\(UUID().uuidString)")
        messages = FakeMessages(folder: folder.appending(path: "Messages"))
        odit.accounts = [Self.sara.email: Self.sara, Self.dawit.email: Self.dawit]
        odit.googleAccount = Self.sara
    }

    func remove() {
        messages.close()
        try? FileManager.default.removeItem(at: folder)
    }

    var device: DeviceID { DeviceID(defaults: defaults, secrets: secrets, oldSecrets: oldSecrets, library: folder) }
    var ledger: Ledger { Ledger(defaults: defaults) }

    func server(_ address: ServerAddress = TestMac.address) -> Server {
        Server(address: address, transport: odit) { [waits] in waits.seconds.append($0) }
    }

    /// A launch of the app: everything it remembers comes from this Mac.
    func account(_ address: ServerAddress = TestMac.address) -> Account {
        Account(server: server(address), device: device, secrets: secrets, defaults: defaults)
    }

    func launch() -> Bridge {
        Bridge(account: account(), chat: ChatDB(path: messages.path), defaults: defaults)
    }

    /// 0.2.0, linked to Sara on the website, stopped after `row`.
    func hadOldApp(upTo row: Int64 = 0) {
        defaults.set(Self.deviceId, forKey: "odit.clientId")
        defaults.set(Int(row), forKey: "odit.lastSyncedRowId")
        odit.devices[Self.deviceId] = .some(Self.sara.id)
    }
}

@MainActor
class MacTestCase: XCTestCase {
    var mac: TestMac!
    override func setUp() async throws { mac = TestMac() }
    override func tearDown() async throws { mac.remove() }
}

@MainActor
struct FakeWindow: SignInWindow {
    var answer: (URL) throws -> URL = { page in
        let state = URLComponents(url: page, resolvingAgainstBaseURL: false)!.queryItems!.first { $0.name == "state" }!.value!
        return URL(string: "com.googleusercontent.apps.mac:/oauth2redirect?state=\(state)&code=a-code")!
    }
    func open(_ url: URL, returningTo scheme: String) async throws -> URL { try answer(url) }
}

let google = GoogleSignIn(clientId: "mac.apps.googleusercontent.com", audience: "web.apps.googleusercontent.com")

func transaction(_ fields: [String: Any]) -> Transaction {
    let base: [String: Any] = ["id": 1, "rawAddress": "CBE", "rawDate": "1780000000000", "extractedAt": "2026-06-01T00:00:00Z"]
    let data = try! JSONSerialization.data(withJSONObject: base.merging(fields) { $1 })
    return try! JSONDecoder().decode(Transaction.self, from: data)
}
