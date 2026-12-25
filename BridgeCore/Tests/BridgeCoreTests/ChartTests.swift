import BridgeDemo
import XCTest
@testable import BridgeCore

final class ChartTests: XCTestCase {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Africa/Addis_Ababa")!
        calendar.firstWeekday = 1
        return calendar
    }()

    private func date(_ text: String) -> Date { try! Date(text + "+03:00", strategy: .iso8601) }

    private func row(_ id: Int, _ when: String, _ amount: String, out: Bool = true, internal isInternal: Bool = false,
                     currency: String = "ETB") throws -> Transaction {
        try JSONDecoder().decode(Transaction.self, from: JSONSerialization.data(withJSONObject: [
            "id": id, "rawAddress": "CBE", "rawDate": String(Int(date(when).timeIntervalSince1970 * 1000)),
            "direction": out ? "OUTGOING" : "INCOMING", "principalAmount": amount, "principalCurrency": currency,
            "isInternalTransfer": isInternal,
        ] as [String: Any]))
    }

    func testBarsNetTheMoneyThatCounts() throws {
        let rows = [
            try row(1, "2026-12-01T09:00:00", "1,000.00", out: false), try row(2, "2026-12-01T23:30:00", "250.00"),
            try row(3, "2026-12-02T00:10:00", "40.00"), try row(4, "2026-12-03T10:00:00", "500.00", internal: true),
            try row(5, "2026-12-04T10:00:00", "90.00", currency: "USD"),
        ]
        let bars = NetBar.over(rows, by: .day, calendar: calendar)
        XCTAssertEqual(bars.map(\.net), [750, -40])
        XCTAssertEqual(bars.map(\.start), [date("2026-12-01T00:00:00"), date("2026-12-02T00:00:00")])
        XCTAssertEqual(NetBar.over(rows, by: .month, calendar: calendar).map(\.net), [710])
    }

    func testBarsGetWiderOverALongerTime() {
        func unit(_ days: Double) -> Calendar.Component {
            NetBar.unit(for: DateInterval(start: .now, duration: days * 86_400))
        }
        XCTAssertEqual([1, 7, 31, 92, 366, 2000].map(unit), [.hour, .day, .day, .weekOfYear, .month, .month])
    }

    func testActivityRunsFromTheFirstWeekToToday() throws {
        let rows = [try row(1, "2026-12-02T09:00:00", "1.00")] + (2...9).map { try! row($0, "2026-12-14T09:00:00", "1.00") }
        let activity = Activity(Day.group(rows, calendar: calendar), now: date("2026-12-15T12:00:00"), calendar: calendar)
        // November 29 is that week's Sunday, and December 15 a Tuesday.
        XCTAssertEqual(activity.weeks.map(\.count), [7, 7, 3])
        XCTAssertEqual(activity.weeks.first?.first?.day, date("2026-11-29T00:00:00"))
        XCTAssertEqual(activity.weeks.last?.last?.day, date("2026-12-15T00:00:00"))
        XCTAssertEqual(activity.weeks[0][3].count, 1)
        XCTAssertEqual(activity.weeks[0][3].level, 1)
        XCTAssertEqual(activity.weeks[2][1].count, 8)
        XCTAssertEqual(activity.weeks[2][1].level, 4)
        XCTAssertEqual(activity.weeks[2][2].level, 0)
        XCTAssertEqual(Activity([]).weeks, [])
    }

    func testALongTimeWithNothingIsOneBlock() throws {
        func stretches(_ days: [String], now: String) throws -> [Activity.Stretch] {
            let rows = try days.enumerated().map { try row($0 + 1, "\($1)T09:00:00", "1.00") }
            return Activity(Day.group(rows, calendar: calendar), now: date("\(now)T12:00:00"), calendar: calendar).stretches
        }
        func shape(_ stretches: [Activity.Stretch]) -> [Int] {
            stretches.map { if case .busy(let weeks) = $0 { weeks.count } else if case .quiet(let weeks, _, _) = $0 { -weeks } else { 0 } }
        }
        // Weeks begin on Sunday: September 6, then October 11 with four empty ones between.
        let gap = try stretches(["2026-09-08", "2026-10-13"], now: "2026-10-14")
        XCTAssertEqual(shape(gap), [1, -4, 1])
        XCTAssertEqual(gap[1], .quiet(weeks: 4, from: date("2026-09-13T00:00:00"), through: date("2026-10-10T00:00:00")))
        // Three empty weeks are drawn like any other.
        XCTAssertEqual(shape(try stretches(["2026-09-08", "2026-10-06"], now: "2026-10-07")), [5])
        // Nothing since: the gap runs up to today.
        let since = try stretches(["2024-07-16"], now: "2026-12-26")
        XCTAssertEqual(shape(since), [1, -127])
        guard case .quiet(_, _, let through) = since[1] else { return XCTFail("no gap") }
        XCTAssertEqual(through, date("2026-12-26T00:00:00"))
        XCTAssertEqual(Activity([]).stretches, [])
    }

    func testReadsTheServersPeriods() throws {
        let json = #"""
            {"periods":{"month":{"combined":{"totalIncoming":10.5,"totalOutgoing":4,"totalFees":0.5,"net":6,"totalTransactions":3,"currentBalance":null},
            "period":{"type":"month","startDate":"2026-11-30T21:00:00.000Z","endDate":"2026-12-31T20:59:59.999Z"}}},"balances":{"cbe":12.5}}
            """#
        let summary = try JSONDecoder().decode(ChartSummary.self, from: Data(json.utf8))
        XCTAssertEqual(summary[.month]?.combined.net, 6)
        XCTAssertEqual(summary[.month]?.period.interval?.start, date("2026-12-01T00:00:00"))
        XCTAssertNil(summary[.week])
    }
}
