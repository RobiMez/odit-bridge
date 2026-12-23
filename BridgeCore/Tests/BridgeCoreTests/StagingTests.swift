import BridgeDemo
import XCTest
@testable import BridgeCore

/// The real network against the staging server, signed out and from a Mac it
/// has never heard of, so nothing is stored there. Off unless asked for:
///
///   ODIT_STAGING=1 swift test --package-path BridgeCore --scratch-path build/core --filter StagingTests
@MainActor
final class StagingTests: MacTestCase {
    private var server: Server!

    override func setUp() async throws {
        try await super.setUp()
        try XCTSkipUnless(ProcessInfo.processInfo.environment["ODIT_STAGING"] == "1", "asks the staging server")
        server = Server(address: ServerAddress("https://staging.odit.et")!, transport: LiveTransport())
    }

    private func newMac() -> Account {
        Account(server: server, device: mac.device, secrets: mac.secrets, defaults: mac.defaults)
    }

    func testTheSenderListLoads() async throws {
        let senders = try await OditData.senders(server)
        XCTAssertNotNil(senders.provider(for: "CBE"))
        XCTAssertTrue(senders.providers.contains { $0.logo != nil })
    }

    func testAnUnknownMacIsToldToSignIn() async throws {
        mac.messages.add("Invented text", from: "CBE")
        let bridge = Bridge(account: newMac(), chat: ChatDB(path: mac.messages.path), defaults: mac.defaults)
        await bridge.look()
        await bridge.upload()
        XCTAssertEqual(bridge.problem, .needsSignIn)
        XCTAssertEqual(bridge.waiting?.texts.count, 1)
    }

    func testAMadeUpGoogleTokenIsRefused() async throws {
        let request = server.request("POST", "api/auth/sign-in/social", body: Data(
            #"{"provider":"google","callbackURL":"/api/auth/callback/google","idToken":{"token":"made-up","nonce":"n"}}"#.utf8), as: .none)
        do {
            _ = try await server.send(request)
            XCTFail("signed in")
        } catch { XCTAssertEqual(error as? ServerError, .signedOut(code: "INVALID_TOKEN")) }
    }

    func testAMadeUpSessionIsOver() async throws {
        mac.secrets.kept["odit.session"] = #"{"cookie":"better-auth.session_token=made-up","server":"https://staging.odit.et","user":{"id":"nobody"}}"#
        let account = newMac()
        XCTAssertNotNil(account.user)
        await account.refresh()
        XCTAssertNil(account.user)
        XCTAssertTrue(account.expired)
    }
}
