#if DEBUG
import AppKit
import BridgeCore
import BridgeDemo
import SwiftUI

/// The app on invented texts and a server in memory, for looking at the
/// screens. Nothing of the person's is read and nothing leaves the Mac:
///
///   tools/run-demo.sh [state] [light|dark]
///
/// The states: new (texts waiting), done (after uploading them), signedout (a
/// new Mac), update (0.2.0's Mac, not signed in yet), noaccess, loading,
/// offline, uploading, reading, stopped (an upload that failed), empty, year
/// (a year of transactions, for the charts), gaps (a year with quiet stretches).
@MainActor
enum Demo {
    static var isOn: Bool { UserDefaults.standard.string(forKey: "demo") != nil }
    private static var state: String { UserDefaults.standard.string(forKey: "demo") ?? "" }

    /// -page charts, -open YES and -window log|start|settings go straight to a screen.
    static var page: MainScreen.Page? { UserDefaults.standard.string(forKey: "page").flatMap(MainScreen.Page.init) }
    static var opensFirst: Bool { UserDefaults.standard.bool(forKey: "open") }
    static var window: String? { isOn ? UserDefaults.standard.string(forKey: "window") : nil }

    static func appearance() {
        switch UserDefaults.standard.string(forKey: "look") {
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        default: break
        }
        // -tall YES shows more of the list than the usual window.
        if UserDefaults.standard.bool(forKey: "tall"), let window = NSApp.windows.first(where: \.isVisible) {
            window.setFrame(NSRect(x: window.frame.minX, y: 60, width: 980, height: 1200), display: true)
        }
    }

    private final class Memory: Secrets, @unchecked Sendable {
        private var kept: [String: String] = [:]
        func read(_ name: String) -> String? { kept[name] }
        func write(_ name: String, _ value: String?) { kept[name] = value }
    }

    static func bridge() -> Bridge {
        let folder = FileManager.default.temporaryDirectory.appending(path: "OditBridgeDemo/\(UUID().uuidString)")
        let suite = "com.robi.OditBridge.demo.run"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let messages = FakeMessages(folder: folder)
        keep = messages

        let odit = FakeOdit()
        let me = FakeOdit.Account(id: "demo", name: "Hanna Girma", email: "hanna@example.com")
        odit.accounts = [me.email: me]
        odit.categories = categories
        odit.delay = 0.25
        let rows = state == "empty" ? [] : state == "year" ? uploaded + year : state == "gaps" ? gaps : uploaded
        odit.summary = summary(rows)
        odit.transactions = rows.enumerated().map { $1.row(id: $0 + 1, rawId: "old-\($0)") }
        if state != "empty" {
            for text in waiting { messages.add(text.body, from: text.sender, at: text.date) }
            messages.add("Are we still on for lunch?", from: "+251911000000")
        }
        odit.reader = { sent in
            waiting.first { $0.body == sent["body"] }?.row(id: 1000 + Int(sent["id"]!)!, rawId: sent["id"]!)
        }

        let secrets = Memory(), address = ServerAddress("https://demo.invalid")!
        let device = DeviceID(defaults: defaults, secrets: secrets, oldSecrets: Memory(), library: folder)
        let id = device.current()
        odit.devices[id] = .some(me.id)
        if state != "signedout" { defaults.set(at(1, 21, 14), forKey: "odit.lastSyncDate") }
        if state != "signedout", state != "update" {
            let cookie = "better-auth.session_token=demo"
            odit.sessions[cookie] = me.id
            secrets.write("odit.session", """
                {"cookie":"\(cookie)","server":"\(address.text)","user":{"id":"\(me.id)","name":"\(me.name)","email":"\(me.email)"}}
                """)
            defaults.set(me.id, forKey: "odit.linkedAccount")
        }
        switch state {
        case "loading": odit.troubles["categories/me"] = Array(repeating: .status(429, headers: ["Retry-After": "60"]), count: 3)
        case "offline": odit.troubles["categories/me"] = Array(repeating: .offline, count: 4)
        case "stopped": odit.troubles["sync/sms"] = Array(repeating: .offline, count: 4)
        case "uploading": odit.troubles["sync/sms"] = [.status(200), .status(429, headers: ["Retry-After": "60"])]
        case "reading": odit.troubles["sync/finalize"] = [.status(429, headers: ["Retry-After": "60"])]
        default: break
        }
        if state == "uploading" {
            for i in 0..<120 { messages.add("Dear Customer, your account was credited with ETB \(i + 10).00.", from: "CBE", at: at(3, 9, i % 60)) }
        }
        // The states that stay put wait as long as they're told; the rest hurry.
        let stays = ["loading", "uploading", "reading"].contains(state)
        let pause: Server.Pause = { try await Server.sleep(stays ? $0 : 0.2) }
        let account = Account(server: Server(address: address, transport: odit, pause: pause), device: device,
                              secrets: secrets, defaults: defaults)
        let chat = state == "noaccess" ? locked(folder) : ChatDB(path: messages.path)
        let bridge = Bridge(account: account, chat: chat, defaults: defaults)
        if ["uploading", "reading", "stopped", "done"].contains(state) {
            Task {
                try? await Task.sleep(nanoseconds: 2_500_000_000)
                await bridge.upload()
            }
        }
        return bridge
    }

    /// Kept open, so its texts stay in the wal as while Messages runs.
    private static var keep: FakeMessages?

    private static func locked(_ folder: URL) -> ChatDB {
        let file = folder.appending(path: "locked.db")
        try? Data("locked".utf8).write(to: file)
        chmod(file.path, 0)
        return ChatDB(path: file.path)
    }

    /// The server's totals, near enough for a look at the charts.
    private static func summary(_ rows: [Text]) -> [String: Any] {
        func total(_ days: Int) -> [String: Any] {
            let start = at(days, 0, 0)
            let counted = rows.filter { $0.date >= start && !$0.isUncounted && $0.currency == "ETB" }
            func sum(_ rows: [Text], _ part: (Text) -> String?) -> Double {
                rows.compactMap { part($0).flatMap { Double($0.replacingOccurrences(of: ",", with: "")) } }.reduce(0, +)
            }
            let came = sum(counted.filter { !$0.out && !$0.isInternal }, \.amount), went = sum(counted.filter { $0.out && !$0.isInternal }, \.amount)
            let fees = sum(counted, \.fee)
            return ["combined": ["totalIncoming": came, "totalOutgoing": went, "totalFees": fees, "net": came - went - fees,
                                 "totalTransactions": counted.count] as [String: Any],
                    "period": ["startDate": start.formatted(.iso8601), "endDate": at(-1, 0, 0).formatted(.iso8601)]]
        }
        return ["periods": ["day": total(0), "week": total(6), "month": total(24), "quarter": total(85), "year": total(360), "all": total(4000)]]
    }

    /// Three busy times years apart, and nothing for the last two months.
    private static var gaps: [Text] {
        year.filter { text in
            let day = Int(Date.now.timeIntervalSince(text.date) / 86_400)
            return (60..<95).contains(day) || (190..<290).contains(day)
        } + year.prefix(60).map { text in
            var old = text
            old.date = text.date.addingTimeInterval(-900 * 86_400)
            return old
        }
    }

    /// Eleven months of an ordinary life, the same on every run.
    private static var year: [Text] {
        var seed: UInt64 = 7
        func roll(_ n: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int(seed >> 33) % n
        }
        let shops = [("Corner Cafe", 1, 420), ("Sunrise Supermarket", 1, 1900), ("Night Owl Taxi", 2, 300), ("City Water", 4, 900),
                     ("Green Fuel Station", 2, 2600), ("Dawit Bekele", 5, 2200), ("Yonas Haile", 0, 1200)]
        return (6..<330).flatMap { day -> [Text] in
            var rows = (0..<(day % 7 == 2 ? 0 : roll(5))).map { _ -> Text in
                let (name, category, most) = shops[roll(shops.count)]
                return Text(sender: roll(2) == 0 ? "CBE" : "127", date: at(day, 8 + roll(12), roll(60)), type: "Merchant payment", out: true,
                            amount: "\(40 + roll(most)).00", other: name, category: category == 0 ? nil : category, fee: roll(3) == 0 ? "5.75" : nil)
            }
            if day % 30 == 3 {
                rows.append(Text(sender: "CBE", date: at(day, 16, 0), type: "Salary", out: false, amount: "42,300.00",
                                 other: "Blue Nile Trading", account: "1*******4821", category: 3))
            }
            return rows
        }
    }

    // MARK: Invented texts

    private struct Text {
        let sender: String
        var date: Date
        let type: String
        let out: Bool
        let amount: String
        var other: String?
        var account: String?
        var category: Int?
        var reason: String?
        var fee: String?
        var currency = "ETB"
        var isInternal = false
        var isUncounted = false
        var body = ""

        func row(id: Int, rawId: String) -> [String: Any] {
            var people: [[String: Any]] = []
            if let other { people.append(["accountIdentifier": other, "accountName": other, "role": out ? "RECEIVER" : "SENDER"]) }
            if let account {
                people.append(["accountIdentifier": account, "role": out ? "SENDER" : "RECEIVER", "fragment": ["identifier": account]])
            }
            var row: [String: Any] = [
                "id": id, "rawId": rawId, "rawAddress": sender, "rawBody": body,
                "rawDate": String(Int(date.timeIntervalSince1970 * 1000)),
                "messageType": type.uppercased().replacingOccurrences(of: " ", with: "_"), "typeLabel": ["en": type],
                "direction": out ? "OUTGOING" : "INCOMING", "principalAmount": amount, "principalCurrency": currency,
                "extractedAt": "2026-12-01T00:00:00Z", "extractionParticipants": people, "isInternalTransfer": isInternal,
            ]
            row["categoryId"] = category
            row["reason"] = reason
            row["feeAmount"] = fee
            if isUncounted { row["uncountedAt"] = "2026-12-01T00:00:00Z" }
            return row
        }
    }

    private static func at(_ daysAgo: Int, _ hour: Int, _ minute: Int) -> Date {
        let day = Calendar.current.date(byAdding: .day, value: -daysAgo, to: Calendar.current.startOfDay(for: .now))!
        return day.addingTimeInterval(Double(hour * 3600 + minute * 60))
    }

    private static let categories: [[String: Any]] = [
        ["id": 1, "name": "Food", "color": "#C2703D"], ["id": 2, "name": "Transport", "color": "#3D7EC2"],
        ["id": 3, "name": "Salary", "color": "#40875A"], ["id": 4, "name": "Bills", "color": "#8A5BB5"],
        ["id": 5, "name": "Family", "color": "#B54A6E"],
    ]

    private static let uploaded: [Text] = [
        Text(sender: "CBE", date: at(1, 20, 47), type: "Transfer sent", out: true, amount: "1,500.00", other: "Dawit Bekele",
             account: "1*******4821", category: 5, reason: "School books", fee: "5.75"),
        Text(sender: "127", date: at(1, 18, 12), type: "Merchant payment", out: true, amount: "385.00", other: "Corner Cafe",
             category: 1, reason: "Lunch with Sara"),
        Text(sender: "127", date: at(1, 8, 5), type: "Airtime purchase", out: true, amount: "50.00", category: 4),
        Text(sender: "Awash Bank", date: at(2, 17, 30), type: "Transfer received", out: false, amount: "5,000.00",
             other: "Selam Tesfaye", account: "0132****3333"),
        Text(sender: "CBE", date: at(2, 13, 2), type: "Transfer sent", out: true, amount: "2,000.00", other: "Hanna Girma",
             account: "1*******4821", reason: "To my telebirr", isInternal: true),
        Text(sender: "BOA", date: at(2, 9, 41), type: "Fuel purchase", out: true, amount: "2,350.00", other: "Green Fuel Station",
             account: "7*****910", category: 2),
        Text(sender: "CBE", date: at(3, 16, 0), type: "Salary", out: false, amount: "42,300.00", other: "Blue Nile Trading",
             account: "1*******4821", category: 3),
        Text(sender: "DashenBank", date: at(3, 12, 26), type: "Card payment", out: true, amount: "1,120.00",
             other: "Sunrise Supermarket", account: "5*******0077", category: 1),
        Text(sender: "127", date: at(3, 12, 25), type: "Merchant payment", out: true, amount: "1,120.00",
             other: "Sunrise Supermarket", isUncounted: true),
        Text(sender: "CBE", date: at(5, 19, 18), type: "Withdrawal", out: true, amount: "3,000.00", account: "1*******4821", fee: "3.00"),
        Text(sender: "Awash Bank", date: at(5, 10, 9), type: "Transfer received", out: false, amount: "120.00",
             other: "Global Freelance", account: "0132****3333", category: 3, currency: "USD"),
    ]

    private static let waiting: [Text] = [
        Text(sender: "CBE", date: at(0, 0, 4), type: "Transfer received", out: false, amount: "850.00", other: "Meron Alemu",
             account: "1*******4821",
             body: "Dear Hanna, your account 1*******4821 has been credited with ETB 850.00 by Meron Alemu. Your current balance is ETB 41,207.50. Thank you for banking with CBE."),
        Text(sender: "127", date: at(0, 0, 11), type: "Merchant payment", out: true, amount: "240.00", other: "Night Owl Taxi",
             category: 2,
             body: "Dear Hanna, you have paid ETB 240.00 to Night Owl Taxi.\nYour current balance is ETB 1,630.00."),
        Text(sender: "CBE", date: at(0, 0, 19), type: "Transfer sent", out: true, amount: "1,000.00", other: "Yonas Haile",
             account: "1*******4821", fee: "5.75",
             body: "Dear Hanna, you have transferred ETB 1,000.00 to Yonas Haile from your account 1*******4821. Service charge ETB 5.00, VAT ETB 0.75."),
        Text(sender: "Awash Bank", date: at(0, 0, 26), type: "Bill payment", out: true, amount: "612.40", other: "City Water",
             account: "0132****3333", category: 4,
             body: "ውድ ደንበኛ፣ ከሂሳብዎ 0132****3333 ብር 612.40 ለCity Water ተከፍሏል።"),
        Text(sender: "BOA", date: at(0, 0, 31), type: "Transfer received", out: false, amount: "3,200.00", other: "Sara Example",
             account: "7*****910",
             body: "Dear Customer, your account 7*****910 was credited with ETB 3,200.00 by Sara Example."),
        Text(sender: "127", date: at(0, 0, 38), type: "Airtime purchase", out: true, amount: "25.00",
             body: "You have recharged ETB 25.00 airtime. Your current balance is ETB 1,605.00."),
    ]
}
#endif
