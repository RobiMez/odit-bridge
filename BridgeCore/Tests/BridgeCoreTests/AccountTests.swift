import BridgeDemo
import XCTest
@testable import BridgeCore

@MainActor
final class DeviceIDTests: MacTestCase {
    private let id = TestMac.deviceId
    private func write(_ text: String, _ path: String) throws {
        let file = mac.folder.appending(path: path)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
    }

    func testEachPlace020KeptItIsEnough() throws {
        try write(id + "\n", "Application Support/com.robi.OditBridge/device-id.txt")
        XCTAssertEqual(mac.device.current(), id)
        XCTAssertEqual(mac.secrets.reads, 0, "an update must not make macOS ask about the Keychain")

        try FileManager.default.removeItem(at: mac.folder.appending(path: "Application Support"))
        XCTAssertEqual(mac.device.current(), id, "from the preferences, which the file filled in")

        try FileManager.default.removeItem(at: mac.folder.appending(path: "Application Support"))
        mac.defaults.removeObject(forKey: "odit.clientId")
        mac.secrets.kept["odit.clientId"] = id
        XCTAssertEqual(mac.device.current(), id)
        XCTAssertEqual(mac.defaults.string(forKey: "odit.clientId"), id)
    }

    func testComesFromBeforeTheRename() throws {
        for place in 0..<3 {
            let mac = TestMac()
            defer { mac.remove() }
            switch place {
            case 0:
                let file = mac.folder.appending(path: "Application Support/com.ayautomate.OditBridge/device-id.txt")
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(id.utf8).write(to: file)
            case 1:
                let folder = mac.folder.appending(path: "Preferences")
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try PropertyListSerialization.data(fromPropertyList: ["odit.clientId": id], format: .binary, options: 0)
                    .write(to: folder.appending(path: "com.ayautomate.OditBridge.plist"))
            default: mac.oldSecrets.kept["odit.clientId"] = id
            }
            XCTAssertEqual(mac.device.current(), id, "place \(place)")
            XCTAssertEqual(mac.secrets.kept["odit.clientId"], id)
        }
    }

    func testANewMacGetsOneIDAndKeepsIt() {
        let first = mac.device.current()
        XCTAssertNotNil(UUID(uuidString: first))
        XCTAssertEqual(first, first.lowercased())
        XCTAssertEqual(mac.device.current(), first)
        XCTAssertEqual(mac.secrets.kept["odit.clientId"], first)
    }

    func testTakesOnlyADeviceID() {
        XCTAssertFalse(mac.device.set("hello"))
        XCTAssertTrue(mac.device.set("  AAAAAAAA-2222-4333-8444-555555555555 "))
        XCTAssertEqual(mac.device.current(), "aaaaaaaa-2222-4333-8444-555555555555")
    }
}

final class ServerAddressTests: XCTestCase {
    func testOnlyHttpsOrThisMac() {
        XCTAssertEqual(ServerAddress(" s.odit.et/api/v2 ")?.text, "https://s.odit.et")
        XCTAssertEqual(ServerAddress("https://S.odit.et:8443/")?.text, "https://s.odit.et:8443")
        XCTAssertEqual(ServerAddress("http://localhost:2480")?.text, "http://localhost:2480")
        for bad in ["http://s.odit.et", "http://192.168.1.4:2480", "", "https://", "ftp://s.odit.et",
                    "https://s.odit.et@evil.example", "http://localhost@evil.example", "http://localhost.evil.example"] {
            XCTAssertNil(ServerAddress(bad), bad)
        }
    }

    @MainActor
    func testAnUpdateKeepsTheAddressSomeoneTypedAndNotTheOldDefault() async {
        let mac = TestMac(), usual = ServerAddress("https://usual.test")!
        defer { mac.remove() }
        func saved() -> String { ServerAddress.saved(in: mac.defaults, otherwise: usual).text }
        XCTAssertEqual(saved(), "https://usual.test")
        for (typed, used) in [("http://localhost:3000", "https://usual.test"), ("https://own.test/", "https://own.test"),
                              ("http://localhost:2480", "http://localhost:2480"), ("http://10.0.0.2:2480", "https://usual.test")] {
            mac.defaults.set(typed, forKey: "odit.apiBaseURL")
            XCTAssertEqual(saved(), used, typed)
        }
        mac.account().use(address: ServerAddress("https://next.test")!)
        XCTAssertEqual(saved(), "https://next.test")
    }

    func testTheLiveServerTrustsOnlyItsWebsite() {
        XCTAssertEqual(ServerAddress("https://s.odit.et")?.origin, "https://odit.et")
        XCTAssertEqual(ServerAddress("https://staging.odit.et")?.origin, "https://staging.odit.et")
    }
}

@MainActor
final class AccountTests: MacTestCase {
    func testGoogleSignInLinksThisMacAndIsKept() async throws {
        let account = mac.account()
        try await account.signIn(google: google, window: FakeWindow())
        XCTAssertEqual(account.user?.email, "sara@example.com")
        XCTAssertEqual(account.link, .linked)
        XCTAssertEqual(mac.odit.devices[account.deviceId], .some(TestMac.sara.id))

        let sent = try XCTUnwrap(mac.odit.requests(to: "sign-in/social").first)
        let body = try JSONSerialization.jsonObject(with: sent.httpBody!) as! [String: Any]
        let nonce = (body["idToken"] as? [String: String])?["nonce"]
        XCTAssertFalse(nonce?.isEmpty ?? true)
        XCTAssertEqual(sent.value(forHTTPHeaderField: "Origin"), "https://odit.test")
        // "ios" would close email sign-in to everyone but the App Store's reviewer.
        XCTAssertNil(sent.value(forHTTPHeaderField: "x-odit-client"))

        let next = mac.account()
        XCTAssertEqual(next.user, account.user)
        XCTAssertEqual(next.link, .linked)
        XCTAssertEqual(next.reading, account.reading)
    }

    func testGoogleIsAskedForTheWebClientsToken() async throws {
        var asked: URL?
        var window = FakeWindow()
        let answer = window.answer
        window.answer = { asked = $0; return try answer($0) }
        try await mac.account().signIn(google: google, window: window)

        let items = URLComponents(url: try XCTUnwrap(asked), resolvingAgainstBaseURL: false)!.queryItems!
        let page = Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value!) })
        XCTAssertEqual(page["redirect_uri"], "com.googleusercontent.apps.mac:/oauth2redirect")
        XCTAssertEqual(page["audience"], "web.apps.googleusercontent.com")
        let swap = try XCTUnwrap(mac.odit.requests(to: "token").first)
        var form = URLComponents()
        form.percentEncodedQuery = String(decoding: swap.httpBody!, as: UTF8.self)
        let verifier = try XCTUnwrap(form.queryItems?.first { $0.name == "code_verifier" }?.value)
        XCTAssertEqual(GoogleSignIn.challenge(verifier), page["code_challenge"])
        XCTAssertEqual(form.queryItems?.first { $0.name == "code" }?.value, "a-code")
    }

    /// The example in the PKCE standard, RFC 7636, appendix B.
    func testTheChallengeIsTheStandards() {
        XCTAssertEqual(GoogleSignIn.challenge("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"),
                       "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
    }

    func testAnAnswerForAnotherSignInIsRefused() {
        let back = URL(string: "x:/oauth2redirect?state=theirs&code=stolen")!
        XCTAssertThrowsError(try GoogleSignIn.code(in: back, state: "mine"))
        XCTAssertThrowsError(try GoogleSignIn.code(in: URL(string: "x:/r?state=mine")!, state: "mine"))
        XCTAssertThrowsError(try GoogleSignIn.code(in: URL(string: "x:/r?state=mine&error=access_denied")!, state: "mine")) {
            XCTAssertEqual($0 as? SignInError, .closed)
        }
        XCTAssertEqual(try GoogleSignIn.code(in: URL(string: "x:/r?state=mine&code=4%2F0A")!, state: "mine"), "4/0A")
    }

    func testClosingTheWindowChangesNothing() async {
        let account = mac.account()
        do {
            try await account.signIn(google: google, window: FakeWindow { _ in throw SignInError.closed })
            XCTFail("signed in")
        } catch { XCTAssertEqual(error as? SignInError, .closed) }
        XCTAssertNil(account.user)
        XCTAssertTrue(mac.odit.requests.isEmpty)
    }

    func testEmailSignIn() async throws {
        let account = mac.account()
        do {
            try await account.signIn(email: "dawit@example.com", password: "wrong")
            XCTFail("signed in")
        } catch { XCTAssertEqual(error as? ServerError, .signedOut(code: "INVALID_EMAIL_OR_PASSWORD")) }
        XCTAssertNil(account.user)
        try await account.signIn(email: "dawit@example.com", password: "password")
        XCTAssertEqual(account.user?.name, "Dawit Example")
    }

    func testAMacOnAnotherAccountUploadsNothing() async throws {
        mac.hadOldApp()
        let account = mac.account()
        try await account.signIn(email: "dawit@example.com", password: "password")
        XCTAssertEqual(account.link, .anotherAccount)
        XCTAssertNil(account.uploading)
        XCTAssertEqual(mac.odit.devices[TestMac.deviceId], .some(TestMac.sara.id))
    }

    func testAnEndedSessionAsksForSignInAgain() async throws {
        let account = mac.account()
        try await account.signIn(google: google, window: FakeWindow())
        mac.odit.sessions = [:]
        await account.refresh()
        XCTAssertNil(account.user)
        XCTAssertTrue(account.expired)
        XCTAssertNil(mac.secrets.kept["odit.session"])
        XCTAssertEqual(account.uploading, .device(account.deviceId))
    }

    func testANetworkOrServerFailureKeepsTheSession() async throws {
        let account = mac.account()
        try await account.signIn(google: google, window: FakeWindow())
        for trouble in [FakeOdit.Trouble.offline, .status(502, body: "<html>"), .status(200, body: "<html>")] {
            mac.odit.troubles["get-session"] = Array(repeating: trouble, count: 4)
            await account.refresh()
            XCTAssertNotNil(account.user)
        }
    }

    func testSigningOutStopsUploads() async throws {
        mac.hadOldApp()
        let account = mac.account()
        XCTAssertEqual(account.uploading, .device(TestMac.deviceId))
        try await account.signIn(google: google, window: FakeWindow())
        await account.signOut()
        XCTAssertNil(account.uploading)
        XCTAssertNil(mac.account().uploading, "and after a relaunch")
        XCTAssertTrue(mac.odit.sessions.isEmpty)
        XCTAssertNil(mac.secrets.kept["odit.session"])
        try await account.signIn(google: google, window: FakeWindow())
        XCTAssertNotNil(account.uploading)
    }

    func testTheSessionNeverGoesToAnotherServer() async throws {
        let account = mac.account()
        try await account.signIn(google: google, window: FakeWindow())
        let other = ServerAddress("https://other.test")!
        XCTAssertNil(mac.account(other).user, "a launch with another address")
        account.use(address: other)
        XCTAssertNil(account.user)
        XCTAssertEqual(account.reading, .none)
    }

    func testAMacNotLinkedAtSignInIsLinkedLater() async throws {
        mac.odit.troubles["/devices"] = Array(repeating: .offline, count: 4)
        let account = mac.account()
        do {
            try await account.signIn(google: google, window: FakeWindow())
            XCTFail("linked while offline")
        } catch { XCTAssertNotNil(account.user) }
        XCTAssertEqual(account.link, .unknown)
        await account.refresh()
        XCTAssertEqual(account.link, .linked)
    }

    /// Registering a Mac its owner deleted would bring it back, so it
    /// happens at sign-in and not on every launch.
    func testALinkedMacIsNotRegisteredAgain() async throws {
        try await mac.account().signIn(google: google, window: FakeWindow())
        await mac.account().refresh()
        XCTAssertEqual(mac.odit.requests(to: "/devices").count, 1)
    }
}
