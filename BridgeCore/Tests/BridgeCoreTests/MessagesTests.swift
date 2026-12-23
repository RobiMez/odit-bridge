import BridgeDemo
import XCTest
@testable import BridgeCore

@MainActor
final class MessagesTests: MacTestCase {
    private func rows() throws -> [ChatRow] {
        try ChatDB(path: mac.messages.path).open().sms(after: 0, through: .max, limit: 100)
    }

    func testReadsATextMessagesHasNotMovedIntoItsMainFileYet() throws {
        mac.messages.add("Old one", from: "CBE")
        mac.messages.checkpoint()
        mac.messages.add("Just arrived", from: "CBE")
        XCTAssertEqual(try rows().map(\.body), ["Old one", "Just arrived"])
    }

    func testReadsWhenMessagesIsClosedAndAddsNoFiles() throws {
        mac.messages.add("Only one", from: "CBE")
        mac.messages.checkpoint()
        mac.messages.close()
        let folder = URL(filePath: mac.messages.path).deletingLastPathComponent()
        // macOS's SQLite leaves these behind, empty. A database copied from
        // another Mac comes without them.
        try FileManager.default.removeItem(atPath: mac.messages.path + "-wal")
        try FileManager.default.removeItem(atPath: mac.messages.path + "-shm")
        let before = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        let reading = try ChatDB(path: mac.messages.path).open()
        XCTAssertEqual(try reading.sms(after: 0, through: .max, limit: 100).map(\.body), ["Only one"])
        // Looked at while still reading: SQLite tidies up its own files at the end.
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted(), before)
    }

    func testReadingNeverChangesTheDatabase() throws {
        mac.messages.add("Only one", from: "CBE")
        let before = try Data(contentsOf: URL(filePath: mac.messages.path))
        let wal = try Data(contentsOf: URL(filePath: mac.messages.path + "-wal"))
        _ = try rows()
        XCTAssertEqual(try Data(contentsOf: URL(filePath: mac.messages.path)), before)
        XCTAssertEqual(try Data(contentsOf: URL(filePath: mac.messages.path + "-wal")), wal)
    }

    func testSaysWhyItCannotRead() throws {
        XCTAssertThrowsError(try ChatDB(path: mac.folder.path + "/nowhere/chat.db").open()) {
            XCTAssertEqual($0 as? ChatDBError, .notFound)
        }
        // The nearest a test gets to a missing Full Disk Access: EACCES, where
        // macOS answers EPERM.
        chmod(mac.messages.path, 0)
        XCTAssertThrowsError(try ChatDB(path: mac.messages.path).open()) {
            XCTAssertEqual($0 as? ChatDBError, .noAccess)
        }
        chmod(mac.messages.path, 0o600)
        let text = mac.folder.appending(path: "not-a-database")
        try Data(repeating: 65, count: 4096).write(to: text)
        XCTAssertThrowsError(try ChatDB(path: text.path).open()) {
            guard case .unreadable = $0 as? ChatDBError else { return XCTFail("\($0)") }
        }
    }

    func testLeavesOutIMessages() throws {
        mac.messages.add("Hello", from: "sara@example.com", service: "iMessage")
        mac.messages.add("Credited", from: "CBE")
        XCTAssertEqual(try rows().map(\.body), ["Credited"])
    }

    func testTakesTheWordsFromAttributedBody() throws {
        let short = "Dear Customer, ETB 50.00 ደርሷል"
        let long = String(repeating: "ETB 1,250.00 credited. ", count: 40)
        for text in [short, long, String(repeating: "x", count: 127), String(repeating: "x", count: 128), String(repeating: "ab", count: 40_000)] {
            XCTAssertEqual(AttributedBody.text(from: archived(text)), text, "\(text.utf8.count) bytes")
        }
        mac.messages.add(nil, from: "CBE", attributed: archived(short))
        mac.messages.add("", from: "CBE", attributed: archived(long))
        XCTAssertEqual(try rows().map(\.body), [short, long])
    }

    func testBrokenAttributedBodyIsUnreadableAndNotACrash() throws {
        let whole = archived("Dear Customer, ETB 50.00")
        for end in 0..<whole.count { _ = AttributedBody.text(from: whole.prefix(end)) }
        XCTAssertNil(AttributedBody.text(from: Data()))
        XCTAssertNil(AttributedBody.text(from: Data("NSString".utf8) + Data([1, 2, 3, 4, 5, 0x82, 0xFF, 0xFF, 0xFF, 0xFF, 65])))
        mac.messages.add(nil, from: "CBE", attributed: Data([1, 2, 3]))
        let found = try Inbox(chat: ChatDB(path: mac.messages.path)).look(after: Place(), senders: .bundled)
        XCTAssertEqual(found.texts, [])
        XCTAssertEqual(found.unreadable, 1)
    }

    func testKeepsTheWordsAfterANulByte() throws {
        mac.messages.add("Credited\0\0 ETB 20", from: "Abay Bank")
        XCTAssertEqual(try rows().first?.body, "Credited ETB 20")
    }

    /// macOS's own writer of the format, so the reader isn't tested against
    /// our idea of it. Swift hides the class, not the Objective-C runtime.
    private func archived(_ text: String) -> Data {
        let archiver = NSClassFromString("NSArchiver") as! NSObject.Type
        let data = archiver.perform(NSSelectorFromString("archivedDataWithRootObject:"), with: NSAttributedString(string: text))
        return data!.takeUnretainedValue() as! Data
    }
}

final class SendersTests: XCTestCase {
    private let senders = Senders.bundled

    func testTheShippedListLoads() {
        XCTAssertGreaterThan(senders.providers.count, 40)
        XCTAssertEqual(senders.provider(for: "CBE")?.name, "CBE")
        XCTAssertEqual(senders.name(for: "127"), senders.provider(for: "127")?.name)
        XCTAssertNil(senders.name(for: "SomeShop"))
    }

    func testPeopleStayOnTheMac() {
        for number in ["+251911000000", "0911000000", "0911 000 000", "+1 (555) 010-0000", "5550100", "+251911000000251922000000"] {
            XCTAssertTrue(senders.isPersonal(number), number)
        }
    }

    func testBusinessesGoUp() {
        for sender in ["CBE", "127", "889", "251994", "SomeShop", "8397", "", "ኢትዮ"] {
            XCTAssertFalse(senders.isPersonal(sender), sender)
        }
    }

    /// 0.2.0 took these for people, because they are long numbers.
    func testKnownNumbersAreNotPeople() {
        let numbers = senders.providers.flatMap(\.addresses).filter { $0.filter(\.isNumber).count >= 7 }
        XCTAssertTrue(numbers.contains("+251251994"), "\(numbers)")
        for number in numbers { XCTAssertFalse(senders.isPersonal(number), number) }
    }
}

@MainActor
final class InboxTests: MacTestCase {
    private func look(after place: Place = Place(), page: Int = 1000) throws -> Waiting {
        try Inbox(chat: ChatDB(path: mac.messages.path), page: page).look(after: place, senders: .bundled)
    }

    func testFindsBankTextsAndCountsTheRest() throws {
        mac.messages.add("Credited", from: "CBE")
        mac.messages.add("Lunch?", from: "+251911000000")
        let last = mac.messages.add("Paid", from: "127", guid: "last")
        let found = try look()
        XCTAssertEqual(found.texts.map(\.body), ["Credited", "Paid"])
        XCTAssertEqual(found.personal, 1)
        XCTAssertEqual(found.through, Place(rowId: last, guid: "last"))
        XCTAssertFalse(found.startedOver)
    }

    func testOnlyWhatCameAfterTheLastUpload() throws {
        let first = mac.messages.add("One", from: "CBE")
        mac.messages.add("Two", from: "CBE")
        XCTAssertEqual(try look(after: Place(rowId: first)).texts.map(\.body), ["Two"])
    }

    func testReadsPastPagesFullOfPeople() throws {
        for i in 0..<10 { mac.messages.add("Hi \(i)", from: "+251911000000") }
        for i in 0..<7 { mac.messages.add("Bank \(i)", from: "CBE") }
        XCTAssertEqual(try look(page: 3).texts.map(\.body), (0..<7).map { "Bank \($0)" })
    }

    func testARebuiltDatabaseStartsOver() throws {
        mac.messages.add("One", from: "CBE", guid: "one")
        XCTAssertTrue(try look(after: Place(rowId: 900)).startedOver, "row ids went back")
        XCTAssertTrue(try look(after: Place(rowId: 1, guid: "another")).startedOver, "same row, another text")
        XCTAssertFalse(try look(after: Place(rowId: 1, guid: "one")).startedOver)
        XCTAssertEqual(try look(after: Place(rowId: 900)).texts.map(\.body), ["One"])
    }

    func testDeletingTheLastTextsIsNotARebuild() throws {
        mac.messages.add("One", from: "CBE")
        let last = mac.messages.add("Two", from: "CBE", guid: "two")
        mac.messages.delete(last)
        let found = try look(after: Place(rowId: last, guid: "two"))
        XCTAssertFalse(found.startedOver)
        XCTAssertEqual(found.texts, [])
    }

    /// The row the server sees, field for field as 0.2.0 sent it.
    func testATextGoesUpInTheShapeTheServerAlreadyHas() throws {
        mac.messages.add("Credited", from: "CBE", at: Date(timeIntervalSince1970: 1_780_000_000.123))
        mac.messages.add("Balance", from: "889", fromMe: true, read: false)
        let encoded = try look().texts.map { try JSONSerialization.jsonObject(with: JSONEncoder().encode($0)) as! [String: String] }
        XCTAssertEqual(encoded[0], [
            "id": "1", "threadId": "1", "address": "CBE", "contactName": "CBE", "body": "Credited",
            "date": "1780000000123", "type": "1", "messageType": "SMS", "messageDirection": "INCOMING",
            "read": "1", "seen": "1", "status": "-1", "errorCode": "0", "replyPathPresent": "0", "locked": "0", "protocol": "0",
        ])
        XCTAssertEqual(encoded[1]["type"], "2")
        XCTAssertEqual(encoded[1]["messageDirection"], "OUTGOING")
        XCTAssertEqual(encoded[1]["read"], "0")
        XCTAssertEqual(encoded[1]["threadId"], "2")
    }
}
