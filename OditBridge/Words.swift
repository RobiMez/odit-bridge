import BridgeCore
import Foundation

/// Amounts and dates as Odit writes them everywhere.
enum Words {
    private static func number(_ value: Decimal, digits: Int) -> String {
        value.formatted(.number.precision(.fractionLength(digits)).locale(Locale(identifier: "en_US")))
    }

    /// "-1,250.00"
    static func amount(_ transaction: Transaction) -> String? {
        guard let amount = transaction.amount else { return nil }
        let sign = switch transaction.way {
        case .incoming: "+"
        case .outgoing: "-"
        case .unknown: ""
        }
        return sign + number(amount, digits: 2)
    }

    /// "-5,275 ETB", birr first when a day has other money too.
    static func net(_ flow: Flow) -> String? {
        let nets = flow.byCurrency.sorted { ($0.key == "ETB" ? 0 : 1, $0.key) < ($1.key == "ETB" ? 0 : 1, $1.key) }
        guard !nets.isEmpty else { return nil }
        return nets.map { currency, amounts in
            let digits = currency == "ETB" ? 0 : 2
            return (amounts.net > 0 ? "+" : "") + number(amounts.net, digits: digits) + " " + currency
        }.joined(separator: ", ")
    }

    /// "5.75", for a fee or a balance.
    static func exact(_ value: Decimal) -> String { number(value, digits: 2) }

    /// "12,340", and with a sign "+12,340".
    static func birr(_ value: Decimal, sign: Bool = false) -> String {
        (sign && value > 0 ? "+" : "") + number(value, digits: 0)
    }

    static func birr(_ value: Double, sign: Bool = false) -> String { birr(Decimal(value.rounded()), sign: sign) }

    /// Under a bar of the chart: "3 PM", "Dec 24" or "Dec 2026".
    static func bar(_ date: Date, _ unit: Calendar.Component) -> String {
        switch unit {
        case .hour: date.formatted(.dateTime.hour())
        case .month: date.formatted(.dateTime.month(.abbreviated).year())
        default: date.formatted(.dateTime.month(.abbreviated).day())
        }
    }

    /// "6 weeks", "5 months" or "2 years", for a gap.
    static func length(weeks: Int) -> String {
        if weeks >= 104 { return "\(weeks / 52) years" }
        // Up to two years in months, so a year and a half doesn't read as a year.
        if weeks >= 9 { return "\(Int((Double(weeks) / 4.35).rounded())) months" }
        return "\(weeks) weeks"
    }

    static func count(_ n: Int, _ one: String, _ many: String) -> String { "\(n.formatted()) \(n == 1 ? one : many)" }

    static func time(_ date: Date) -> String { date.formatted(.dateTime.hour().minute()) }

    /// "Today", "Thu, Dec 24" and "Sunday", "Dec 20".
    static func day(_ date: Date, calendar: Calendar = .current) -> (String, String) {
        let short = calendar.isDate(date, equalTo: .now, toGranularity: .year)
            ? date.formatted(.dateTime.month(.abbreviated).day()) : date.formatted(.dateTime.month(.abbreviated).day().year())
        let weekday = date.formatted(.dateTime.weekday(.abbreviated))
        if calendar.isDateInToday(date) { return ("Today", "\(weekday), \(short)") }
        if calendar.isDateInYesterday(date) { return ("Yesterday", "\(weekday), \(short)") }
        return (date.formatted(.dateTime.weekday(.wide)), short)
    }

    /// "today, 1:24 AM"
    static func moment(_ date: Date, calendar: Calendar = .current) -> String {
        if calendar.isDateInToday(date) { return "today, \(time(date))" }
        if calendar.isDateInYesterday(date) { return "yesterday, \(time(date))" }
        return "\(day(date).1), \(time(date))"
    }
}
