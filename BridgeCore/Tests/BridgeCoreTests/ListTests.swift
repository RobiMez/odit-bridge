import BridgeDemo
import XCTest
@testable import BridgeCore

@MainActor
final class ListTests: MacTestCase {
    private func row(_ id: Int, _ fields: [String: Any] = [:]) -> [String: Any] {
        ["id": id, "rawId": String(id), "rawAddress": "CBE", "rawDate": String(1_780_000_000_000 + id * 1000),
         "direction": "OUTGOING", "principalAmount": "100.00", "principalCurrency": "ETB",
         "extractionParticipants": [["accountIdentifier": "1000", "accountName": "Example Shop", "role": "RECEIVER"]]]
            .merging(fields) { $1 }
    }

    private func signedIn() async throws -> Bridge {
        let bridge = mac.launch()
        try await bridge.signIn(google: google, window: FakeWindow())
        return bridge
    }

    func testLoadsEveryPageOnce() async throws {
        mac.odit.transactions = (1...25).map { row($0) }
        let account = mac.account()
        try await account.signIn(google: google, window: FakeWindow())
        let data = OditData(server: account.server, credential: account.reading, deviceId: account.deviceId)
        let rows = try await data.transactions(pageSize: 10)
        XCTAssertEqual(rows.map(\.id), (1...25).reversed())
        XCTAssertEqual(mac.odit.requests(to: account.deviceId).count, 3)
    }

    func testATextArrivingBetweenTwoPagesIsNotADuplicate() async throws {
        mac.odit.transactions = (1...20).map { row($0) }
        let account = mac.account()
        try await account.signIn(google: google, window: FakeWindow())
        mac.odit.afterFirstPage = { [odit = mac.odit, late = row(21)] in odit.transactions.append(late) }
        let data = OditData(server: account.server, credential: account.reading, deviceId: account.deviceId)
        let rows = try await data.transactions(pageSize: 10)
        XCTAssertEqual(rows.map(\.id), (1...20).reversed())
    }

    func testAListThatArrivesAfterSigningOutIsNotShown() async throws {
        mac.odit.transactions = [row(1)]
        let bridge = try await signedIn()
        mac.odit.delay = 0.1
        let asked = mac.odit.requests(to: "categories/me").count
        let loading = Task { await bridge.reload() }
        while mac.odit.requests(to: "categories/me").count == asked { try await Task.sleep(nanoseconds: 5_000_000) }
        async let out: Void = bridge.signOut()
        _ = await (loading.value, out)
        XCTAssertEqual(bridge.transactions, [])
        XCTAssertEqual(bridge.list, .notLoaded)
    }

    func testOneOddRowDoesNotHideTheRest() async throws {
        mac.odit.transactions = [row(1), row(2, ["rawAddress": NSNull()]), row(3)]
        let bridge = try await signedIn()
        XCTAssertEqual(bridge.list, .loaded)
        XCTAssertEqual(bridge.transactions.map(\.id), [3, 1])
    }

    func testTextsThatMoveNoMoneyAreNotListed() async throws {
        mac.odit.transactions = [row(1), row(2, ["principalAmount": "0.00"]), row(3, ["principalAmount": NSNull()])]
        let bridge = try await signedIn()
        XCTAssertEqual(bridge.transactions.map(\.id), [1])
    }

    func testChangingACategoryLeavesTheReasonAndTheNames() async throws {
        mac.odit.transactions = [row(1, ["reason": "Lunch"])]
        let bridge = try await signedIn()
        try await bridge.setCategory(4, of: 1)
        XCTAssertEqual(bridge.transactions[0].categoryId, 4)
        XCTAssertEqual(bridge.transactions[0].reason, "Lunch")
        XCTAssertEqual(bridge.transactions[0].otherName, "Example Shop")
        let sent = try JSONSerialization.jsonObject(with: mac.odit.requests.last!.httpBody!) as! [String: Any]
        XCTAssertEqual(Array(sent.keys), ["categoryId"])

        try await bridge.setCategory(nil, of: 1)
        XCTAssertNil(bridge.transactions[0].categoryId)
        XCTAssertTrue(String(decoding: mac.odit.requests.last!.httpBody!, as: UTF8.self).contains("null"))
    }

    func testMarkingATransferShowsTheCategoryTheServerGivesIt() async throws {
        mac.odit.transactions = [row(1, ["categoryId": 4])]
        mac.odit.internalCategory = 9
        let bridge = try await signedIn()
        try await bridge.setInternal(true, of: 1)
        XCTAssertTrue(bridge.transactions[0].isInternal)
        XCTAssertEqual(bridge.transactions[0].categoryId, 9)
        try await bridge.setInternal(false, of: 1)
        XCTAssertFalse(bridge.transactions[0].isInternal)
        XCTAssertNil(bridge.transactions[0].categoryId)
        XCTAssertEqual(bridge.transactions[0].otherName, "Example Shop")
    }

    func testAFailedChangeSaysSoAndChangesNothing() async throws {
        mac.odit.transactions = [row(1)]
        let bridge = try await signedIn()
        mac.odit.troubles["/1"] = Array(repeating: .offline, count: 4)
        do {
            try await bridge.setReason("Lunch", of: 1)
            XCTFail("saved")
        } catch { XCTAssertEqual(error as? Problem, .offline) }
        XCTAssertNil(bridge.transactions[0].reason)
    }

    func testAFailedReloadKeepsTheListOnScreen() async throws {
        mac.odit.transactions = [row(1)]
        let bridge = try await signedIn()
        mac.odit.troubles["categories/me"] = Array(repeating: .status(500), count: 4)
        await bridge.reload()
        XCTAssertEqual(bridge.list, .loaded)
        XCTAssertEqual(bridge.transactions.count, 1)
    }

    func testSigningOutClearsTheList() async throws {
        mac.odit.transactions = [row(1)]
        let bridge = try await signedIn()
        await bridge.signOut()
        XCTAssertEqual(bridge.transactions, [])
        XCTAssertEqual(bridge.days, [])
        XCTAssertEqual(bridge.list, .notLoaded)
    }

    func testTheLogHoldsNobodysDetails() async throws {
        mac.odit.transactions = [row(1)]
        mac.messages.add("Dear Sara, ETB 777.00 credited", from: "CBE")
        let bridge = try await signedIn()
        await bridge.look()
        await bridge.upload()
        await bridge.signOut()
        let log = bridge.log.map(\.text).joined(separator: "\n")
        for secret in ["Sara", "777", "Example Shop", "example.com", "session", bridge.account.deviceId] {
            XCTAssertFalse(log.contains(secret), secret)
        }
    }
}

final class MoneyTests: XCTestCase {
    func testDirectionIsThePaymentsAndNotTheTexts() {
        let paid = transaction(["rawMessageDirection": "INCOMING", "direction": "OUTGOING", "principalAmount": "1,250.50"])
        XCTAssertEqual(paid.way, .outgoing)
        XCTAssertEqual(Flow([paid]).birr.net, Decimal(string: "-1250.50"))
        XCTAssertEqual(transaction(["direction": NSNull()]).way, .unknown)
    }

    func testTotalsFollowTheServersRules() {
        func row(_ way: String, _ amount: String, _ more: [String: Any] = [:]) -> Transaction {
            transaction(["direction": way, "principalAmount": amount, "principalCurrency": "ETB"].merging(more) { $1 })
        }
        let flow = Flow([
            row("INCOMING", "1000"),
            row("OUTGOING", "200", ["feeAmount": "5"]),
            row("OUTGOING", "300", ["isInternalTransfer": true, "feeAmount": "2"]),
            row("INCOMING", "300", ["isInternalTransfer": true]),
            row("INCOMING", "400", ["debtMark": ["kind": "OWED"]]),
            row("OUTGOING", "150", ["debtMark": ["kind": "REPAID"], "feeAmount": "1"]),
            row("OUTGOING", "70", ["debtMark": ["kind": "LENT"]]),
            row("OUTGOING", "9999", ["uncountedAt": "2026-06-01T00:00:00Z", "feeAmount": "99"]),
            row("OUTGOING", "9999", ["twinOfId": 7]),
            row("UNKNOWN", "888", ["feeAmount": "3"]),
            row("OUTGOING", "0", ["feeAmount": "50"]),
            row("INCOMING", "20", ["principalCurrency": "USD"]),
        ])
        XCTAssertEqual(flow.birr, Flow.Amounts(received: 1000, spent: 270, fees: 11))
        XCTAssertEqual(flow.birr.net, 719)
        XCTAssertEqual(flow.byCurrency["USD"]?.net, 20)
        XCTAssertEqual(flow.byCurrency.count, 2)
    }

    func testDaysAreTheMacsOwn() throws {
        var addis = Calendar(identifier: .gregorian)
        addis.timeZone = try XCTUnwrap(TimeZone(identifier: "Africa/Addis_Ababa"))
        // 21:30 and 20:30 UTC on June 1, 2026: either side of midnight in Addis.
        let late = transaction(["id": 1, "rawDate": "1780345800000"]), early = transaction(["id": 2, "rawDate": "1780349400000"])
        let days = Day.group([late, early], calendar: addis)
        XCTAssertEqual(days.map { $0.transactions.map(\.id) }, [[2], [1]])
        XCTAssertEqual(addis.dateComponents([.month, .day], from: days[0].start), DateComponents(month: 6, day: 2))
    }

    func testCategorySpendCountsSpendingOnly() {
        let rows = [
            transaction(["id": 1, "direction": "OUTGOING", "principalAmount": "50", "categoryId": 1]),
            transaction(["id": 2, "direction": "OUTGOING", "principalAmount": "80"]),
            transaction(["id": 3, "direction": "INCOMING", "principalAmount": "900", "categoryId": 2]),
            transaction(["id": 4, "direction": "OUTGOING", "principalAmount": "45", "categoryId": 1]),
        ]
        XCTAssertEqual(CategorySpend.birr(rows), [CategorySpend(categoryId: 1, amount: 95), CategorySpend(categoryId: nil, amount: 80)])
    }

    func testNamesTheOtherSideAndTheOwnersAccount() {
        let people: [[String: Any]] = [
            ["role": "SENDER", "accountIdentifier": "1000*****4821", "accountName": "Sara Example", "fragment": ["identifier": "1000*****4821"]],
            ["role": "RECEIVER", "accountIdentifier": "1000000000042", "accountName": "Dawit Example"],
        ]
        let paid = transaction(["direction": "OUTGOING", "extractionParticipants": people])
        XCTAssertEqual(paid.otherName, "Dawit Example")
        XCTAssertEqual(paid.ownAccount, "···4821")
        for (id, shown) in [("7*****910", "···910"), ("1000123454821", "···4821"), ("10001234****", nil), ("cash", nil)] {
            let row = transaction(["direction": "OUTGOING", "extractionParticipants": [
                ["role": "SENDER", "accountIdentifier": id, "fragment": ["identifier": id]],
            ]])
            XCTAssertEqual(row.ownAccount, shown, id)
        }
        let got = transaction(["direction": "INCOMING", "extractionParticipants": people])
        XCTAssertEqual(got.otherName, "Sara Example")
        XCTAssertNil(got.ownAccount)
        XCTAssertEqual(transaction(["messageType": "AIRTIME_PURCHASE"]).typeName, "Airtime purchase")
        XCTAssertEqual(transaction(["messageType": "X", "typeLabel": ["en": "Bill payment"]]).typeName, "Bill payment")
    }

    func testCSVKeepsTheColumnsAndSurvivesOddWords() {
        let row = transaction([
            "rawId": "7", "direction": "OUTGOING", "messageType": "TRANSFER_SENT", "principalAmount": "50.00",
            "principalCurrency": "ETB", "categoryId": 1, "reason": "Say \"hi\", then go", "rawBody": "Line one\r\nLine two",
            "extractionParticipants": [["role": "RECEIVER", "accountIdentifier": "+251911000000", "accountName": "=HYPERLINK(\"x\")"]],
        ])
        let csv = CSV.text([row], categories: [Category(id: 1, name: "Food", color: nil, parentId: nil)])
        XCTAssertEqual(csv, """
            Date,Direction,Type,Provider,Counterparty,Amount,Currency,Fee,BalanceAfter,Category,Reason,InternalTransfer,MessageID,RawBody
            2026-05-28T20:26:40Z,OUTGOING,TRANSFER_SENT,CBE,"'=HYPERLINK(""x"")",50.00,ETB,,,Food,"Say ""hi"", then go",NO,7,"Line one\r\nLine two"

            """)
        XCTAssertEqual(CSV.field("-50"), "-50")
        XCTAssertEqual(CSV.field("+251911000000"), "+251911000000")
        XCTAssertEqual(CSV.field("@cmd"), "'@cmd")
    }
}
