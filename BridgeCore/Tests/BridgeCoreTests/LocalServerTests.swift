import BridgeDemo
import XCTest
@testable import BridgeCore

/// The whole way through against odit-mono's real API running on this Mac, on
/// a test database holding one email account. Off unless asked for:
///
///   ODIT_LOCAL=http://localhost:2551 ODIT_EMAIL=… ODIT_PASSWORD=… \
///     swift test --package-path BridgeCore --scratch-path build/core --filter LocalServerTests
@MainActor
final class LocalServerTests: MacTestCase {
    private var address: ServerAddress!
    private var email = "", password = ""

    override func setUp() async throws {
        try await super.setUp()
        let given = ProcessInfo.processInfo.environment
        address = given["ODIT_LOCAL"].flatMap(ServerAddress.init)
        try XCTSkipUnless(address?.url.host() == "localhost", "asks a server on this Mac")
        email = given["ODIT_EMAIL"] ?? ""
        password = given["ODIT_PASSWORD"] ?? ""
    }

    private func launch() -> Bridge {
        let account = Account(server: Server(address: address, transport: LiveTransport()), device: mac.device,
                              secrets: mac.secrets, defaults: mac.defaults)
        return Bridge(account: account, chat: ChatDB(path: mac.messages.path), defaults: mac.defaults)
    }

    func testFromSigningInToTheChartsAndBack() async throws {
        // A text of its own each run: the server knows the last run's.
        let reference = "FT26359" + String((0..<5).map { _ in "ABCDEFGHJKLMNPQRSTUVWXYZ".randomElement()! })
        mac.messages.add("Dear Hanna, You have transfered ETB 1,000.00 to Yonas Haile on 25/12/2026 at 10:15:00 from your account 1*****4821. Your account has been debited with a S.charge of ETB 5.00 and 15% VAT of ETB0.75, with a total of ETB1005.75. Your Current Balance is ETB 41,207.50. Thank you for Banking with CBE! \(reference)", from: "CBE")
        // An advert, which the server keeps and the list leaves out.
        mac.messages.add("Dear customer, enjoy our new offers this holiday! \(reference)", from: "CBE")
        mac.messages.add("Are we still on for lunch?", from: "+251911000000")

        let bridge = launch()
        await bridge.start()
        XCTAssertFalse(bridge.canUpload)
        do {
            try await bridge.signIn(email: email, password: "not the password")
            XCTFail("signed in")
        } catch { XCTAssertEqual(error as? Problem, .needsSignIn) }

        try await bridge.signIn(email: email, password: password)
        XCTAssertEqual(bridge.account.user?.email, email)
        XCTAssertEqual(bridge.account.link, .linked)
        XCTAssertEqual(bridge.list, .loaded)
        XCTAssertEqual(bridge.waiting?.texts.count, 2)

        await bridge.upload()
        XCTAssertNil(bridge.problem)
        XCTAssertEqual(bridge.waiting?.texts.count, 0)
        XCTAssertFalse(bridge.readingOwed)
        XCTAssertFalse(bridge.transactions.contains { $0.rawBody?.contains("offers") == true })
        let row = try XCTUnwrap(bridge.transactions.first, bridge.log.map(\.text).joined(separator: "\n"))
        XCTAssertEqual(row.way, .outgoing)
        XCTAssertEqual(row.amount, 1000)
        XCTAssertEqual(row.otherName, "Yonas Haile")

        // What the payment's own window changes.
        let category = try XCTUnwrap(bridge.categories.first)
        try await bridge.setInternal(true, of: row.id)
        let filed = bridge.transactions.first
        XCTAssertNotNil(filed?.categoryId)
        await bridge.reload()
        XCTAssertEqual(bridge.transactions.first?.categoryId, filed?.categoryId)
        try await bridge.setCategory(category.id, of: row.id)
        try await bridge.setReason("Lunch", of: row.id)
        await bridge.reload()
        XCTAssertEqual(bridge.transactions.first?.categoryId, category.id)
        XCTAssertEqual(bridge.transactions.first?.reason, "Lunch")
        XCTAssertEqual(bridge.transactions.first?.isInternal, true)
        try await bridge.setInternal(false, of: row.id)

        await bridge.loadSummary()
        for span in Span.allCases {
            let period = try XCTUnwrap(bridge.summary?[span], span.rawValue)
            XCTAssertNotNil(period.period.interval, "\(span.rawValue): \(period.period)")
        }
        XCTAssertGreaterThanOrEqual(bridge.summary?[.all]?.combined.totalOutgoing ?? 0, 1000)

        // Closed and opened again: still signed in, nothing to upload twice.
        let again = launch()
        XCTAssertNotNil(again.account.user)
        await again.start()
        XCTAssertEqual(again.list, .loaded)
        XCTAssertEqual(again.waiting?.texts.count, 0)

        // Signed out here, the session is over on the server too.
        let cookie = again.account.reading
        await again.signOut()
        XCTAssertFalse(again.canUpload)
        let old = OditData(server: again.account.server, credential: cookie, deviceId: again.account.deviceId)
        do {
            _ = try await old.categories()
            XCTFail("still signed in")
        } catch { XCTAssertEqual((error as? ServerError)?.isAboutSession, true) }
    }
}
