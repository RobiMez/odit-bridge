import BridgeDemo
import XCTest
@testable import BridgeCore

@MainActor
final class UploadTests: MacTestCase {
    private func addTexts(_ count: Int, from start: Int = 0) {
        for i in start..<(start + count) {
            mac.messages.add("Credited \(i)", from: "CBE", at: Date(timeIntervalSince1970: 1_780_000_000 + Double(i)), guid: "text-\(i)")
        }
    }

    func testAnUpdateFrom020CarriesOnWithoutSignIn() async {
        addTexts(3)
        mac.hadOldApp(upTo: 2)
        let bridge = mac.launch()
        await bridge.look()
        XCTAssertEqual(bridge.waiting?.texts.map(\.body), ["Credited 2"])
        await bridge.upload()
        XCTAssertNil(bridge.problem)
        XCTAssertEqual(mac.odit.texts.map { $0["body"] }, ["Credited 2"])
        XCTAssertEqual(mac.odit.requests(to: "sync/sms").first?.value(forHTTPHeaderField: "x-odit-device-id"), TestMac.deviceId)
        XCTAssertEqual(bridge.waiting?.texts, [])
        XCTAssertNotNil(bridge.lastUpload)
    }

    func testNothingUploadsWithoutBeingAsked() async throws {
        addTexts(3)
        mac.hadOldApp()
        let bridge = mac.launch()
        await bridge.start()
        try await bridge.signIn(google: google, window: FakeWindow())
        XCTAssertEqual(bridge.waiting?.texts.count, 3)
        XCTAssertTrue(mac.odit.requests(to: "sync/sms").isEmpty)
        XCTAssertTrue(mac.odit.texts.isEmpty)
    }

    func testASignedInAccountSendsItsSessionAndNotTheDevice() async throws {
        addTexts(1)
        let bridge = mac.launch()
        try await bridge.signIn(google: google, window: FakeWindow())
        await bridge.look()
        await bridge.upload()
        for request in mac.odit.requests(to: "sync/sms") + mac.odit.requests(to: "sync/finalize") {
            XCTAssertNil(request.value(forHTTPHeaderField: "x-odit-device-id"))
            XCTAssertTrue(request.value(forHTTPHeaderField: "Cookie")?.hasPrefix("better-auth.session_token=") ?? false)
        }
        XCTAssertEqual(mac.odit.texts.count, 1)
    }

    func testGoesUpInFifties() async {
        addTexts(120)
        mac.hadOldApp()
        let bridge = mac.launch()
        await bridge.look()
        await bridge.upload()
        let sizes = mac.odit.requests(to: "sync/sms").map {
            ((try! JSONSerialization.jsonObject(with: $0.httpBody!) as! [String: Any])["messages"] as! [Any]).count
        }
        XCTAssertEqual(sizes, [50, 50, 20])
        XCTAssertEqual(mac.odit.requests(to: "sync/finalize").count, 1)
        XCTAssertEqual(mac.ledger.place, Place(rowId: 120, guid: "text-119"))
    }

    func testAStoppedUploadCarriesOnWhereItStopped() async {
        addTexts(120)
        mac.hadOldApp()
        // The first 50 arrive, then the network goes for good.
        let bridge = mac.launch()
        await bridge.look()
        mac.odit.troubles["sync/sms"] = [.status(200)] + Array(repeating: .offline, count: 4)
        await bridge.upload()
        XCTAssertEqual(bridge.problem, .offline)
        XCTAssertEqual(bridge.waiting?.texts.count, 70)
        XCTAssertEqual(mac.ledger.place.rowId, 50)
        XCTAssertTrue(bridge.readingOwed)
        XCTAssertTrue(mac.odit.requests(to: "sync/finalize").isEmpty)

        let next = mac.launch()
        await next.look()
        XCTAssertEqual(next.waiting?.texts.first?.body, "Credited 50")
        await next.upload()
        XCTAssertEqual(mac.odit.texts.count, 70)
        XCTAssertFalse(next.readingOwed)
    }

    func testTriesAgainWhenTheServerIsBusyOrDown() async {
        addTexts(1)
        mac.hadOldApp()
        mac.odit.troubles["sync/sms"] = [.status(503), .offline, .status(429, headers: ["Retry-After": "7"])]
        let bridge = mac.launch()
        await bridge.look()
        await bridge.upload()
        XCTAssertNil(bridge.problem)
        XCTAssertEqual(mac.odit.texts.count, 1)
        XCTAssertEqual(mac.waits.seconds, [2, 4, 7])
    }

    func testGivesUpAfterThreeMoreTries() async {
        addTexts(1)
        mac.hadOldApp()
        mac.odit.troubles["sync/sms"] = Array(repeating: .status(500), count: 10)
        let bridge = mac.launch()
        await bridge.look()
        await bridge.upload()
        XCTAssertEqual(bridge.problem, .serverTrouble)
        XCTAssertEqual(mac.odit.requests(to: "sync/sms").count, 4)
        XCTAssertEqual(mac.ledger.place.rowId, 0)
        XCTAssertFalse(bridge.readingOwed)
    }

    func testARefusalIsNotTriedAgain() async {
        addTexts(1)
        mac.hadOldApp()
        mac.odit.troubles["sync/sms"] = [.status(400, body: #"{"error":"Update OditBridge to keep uploading"}"#)]
        let bridge = mac.launch()
        await bridge.look()
        await bridge.upload()
        XCTAssertEqual(bridge.problem, .other("Update OditBridge to keep uploading"))
        XCTAssertEqual(mac.odit.requests(to: "sync/sms").count, 1)
        XCTAssertEqual(bridge.waiting?.texts.count, 1)
    }

    func testAMacNobodyLinkedAsksForSignIn() async {
        addTexts(1)
        let bridge = mac.launch()
        await bridge.look()
        await bridge.upload()
        XCTAssertEqual(bridge.problem, .needsSignIn)
        XCTAssertEqual(mac.ledger.place.rowId, 0)
    }

    func testOffersAnUploadOnlyWhereItCanWork() async throws {
        let new = mac.launch()
        XCTAssertFalse(new.canUpload, "a new Mac, before anyone signs in")
        try await new.signIn(google: google, window: FakeWindow())
        XCTAssertTrue(new.canUpload)
        await new.signOut()
        XCTAssertFalse(new.canUpload)

        let old = TestMac()
        defer { old.remove() }
        old.hadOldApp(upTo: 5)
        XCTAssertTrue(old.launch().canUpload, "0.2.0's Mac, still signed out")
    }

    func testAfterSigningOutNothingIsSent() async throws {
        addTexts(1)
        mac.hadOldApp()
        let bridge = mac.launch()
        try await bridge.signIn(google: google, window: FakeWindow())
        await bridge.signOut()
        await bridge.look()
        await bridge.upload()
        XCTAssertEqual(bridge.problem, .needsSignIn)
        XCTAssertTrue(mac.odit.requests(to: "sync/sms").isEmpty)
    }

    func testAnotherAccountsMacSendsNothing() async throws {
        addTexts(1)
        mac.hadOldApp()
        let bridge = mac.launch()
        try await bridge.signIn(email: "dawit@example.com", password: "password")
        await bridge.look()
        await bridge.upload()
        XCTAssertEqual(bridge.problem, .anotherAccount)
        XCTAssertEqual(bridge.list, .failed(.anotherAccount))
        XCTAssertTrue(mac.odit.requests(to: "sync/sms").isEmpty)
    }

    func testAnEndedSessionStillUploadsFromALinkedMac() async throws {
        addTexts(1)
        let bridge = mac.launch()
        try await bridge.signIn(google: google, window: FakeWindow())
        await bridge.look()
        mac.odit.sessions = [:]
        await bridge.upload()
        XCTAssertNil(bridge.problem)
        XCTAssertEqual(mac.odit.texts.count, 1)
        XCTAssertNil(bridge.account.user)
        XCTAssertTrue(bridge.account.expired)
    }

    func testStartingOverLeavesNoDuplicates() async {
        addTexts(60)
        mac.hadOldApp()
        let bridge = mac.launch()
        await bridge.look()
        await bridge.upload()
        await bridge.startOver()
        XCTAssertEqual(bridge.waiting?.texts.count, 60)
        await bridge.upload()
        XCTAssertEqual(mac.odit.texts.count, 60)
        XCTAssertTrue(bridge.log.contains { $0.text.contains("0 new, 60 already there") }, "\(bridge.log.map(\.text))")
    }

    func testARebuiltMessagesDatabaseUploadsAgainWithoutDuplicates() async {
        addTexts(3)
        mac.hadOldApp()
        let before = mac.launch()
        await before.look()
        await before.upload()

        // The same texts on new rows, and one that is new.
        let rebuilt = FakeMessages(folder: mac.folder.appending(path: "Rebuilt"))
        defer { rebuilt.close() }
        rebuilt.add("Something else", from: "+251911000000")
        for i in 0..<4 {
            rebuilt.add("Credited \(i)", from: "CBE", at: Date(timeIntervalSince1970: 1_780_000_000 + Double(i)))
        }
        let after = Bridge(account: mac.account(), chat: ChatDB(path: rebuilt.path), defaults: mac.defaults)
        await after.look()
        XCTAssertEqual(after.waiting?.startedOver, true)
        await after.upload()
        XCTAssertEqual(mac.odit.texts.map { $0["body"] }, ["Credited 0", "Credited 1", "Credited 2", "Credited 3"])
        await after.look()
        XCTAssertEqual(after.waiting?.startedOver, false)
    }

    // MARK: The server reading them

    func testAReadingThatStopsIsAskedForAgain() async {
        addTexts(1)
        mac.hadOldApp()
        for lines in [["event: status", "data: {}", "drop"], ["event: error", "data: {\"message\":\"Processing failed\"}"], []] {
            mac.ledger.startOver()
            mac.odit.finalizeLines = lines
            let bridge = mac.launch()
            await bridge.look()
            await bridge.upload()
            XCTAssertNil(bridge.problem, "the texts themselves arrived")
            XCTAssertTrue(bridge.readingOwed)
        }
        // A step that fails partway reports it and carries on to the end.
        mac.odit.finalizeLines = ["event: error", "data: {\"step\":\"wallets\"}", ": hb", "event: done", "data: {}"]
        let next = mac.launch()
        XCTAssertTrue(next.readingOwed)
        await next.start()
        XCTAssertFalse(next.readingOwed)
    }

    func testWaitsForAReadingThatIsAlreadyRunning() async {
        addTexts(1)
        mac.hadOldApp()
        mac.odit.troubles["sync/finalize"] = [.status(409, body: #"{"error":"Extraction already in progress"}"#)]
        let bridge = mac.launch()
        await bridge.look()
        await bridge.upload()
        XCTAssertFalse(bridge.readingOwed)
        XCTAssertEqual(mac.odit.requests(to: "sync/finalize").count, 2)
    }
}
