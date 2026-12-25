import Foundation

/// Birr in less birr out, over one bar of the chart.
public struct NetBar: Identifiable, Equatable, Sendable {
    public let start: Date
    public let net: Decimal
    public var id: Date { start }

    /// Bars narrow enough to tell apart: hours in a day, days in a month,
    /// weeks in a quarter, months over a year or more.
    public static func unit(for interval: DateInterval) -> Calendar.Component {
        switch interval.duration / 86_400 {
        case ...2: .hour
        case ...45: .day
        case ...130: .weekOfYear
        default: .month
        }
    }

    public static func over(_ transactions: some Sequence<Transaction>, by unit: Calendar.Component,
                            calendar: Calendar = .current) -> [NetBar] {
        Dictionary(grouping: transactions) { calendar.dateInterval(of: unit, for: $0.date)?.start ?? $0.date }
            .map { NetBar(start: $0, net: Flow($1).birr.net) }
            .filter { $0.net != 0 }
            .sorted { $0.start < $1.start }
    }
}

/// How many transactions each day had, a column a week, up to today.
public struct Activity: Equatable, Sendable {
    public struct Cell: Identifiable, Equatable, Sendable {
        public let day: Date
        public let count: Int
        /// 0 for none, then 1 to 4.
        public let level: Int
        public var id: Date { day }
    }

    public let weeks: [[Cell]]

    public init(_ days: [Day], now: Date = .now, calendar: Calendar = .current) {
        guard let first = days.last?.start, let firstWeek = calendar.dateInterval(of: .weekOfYear, for: first)?.start else {
            weeks = []
            return
        }
        let counts = Dictionary(days.map { ($0.start, $0.transactions.count) }) { $0 + $1 }
        // The busiest day would leave every other one pale, so the top tenth share the darkest.
        let sorted = counts.values.sorted()
        let top = max(sorted[min(sorted.count - 1, sorted.count * 9 / 10)], 1)
        let today = calendar.startOfDay(for: now)

        var weeks: [[Cell]] = [], week: [Cell] = []
        var day = firstWeek
        while day <= today {
            let count = counts[day] ?? 0
            let level = count == 0 ? 0 : min(4, max(1, Int((Double(count) / Double(top) * 4).rounded(.up))))
            week.append(Cell(day: day, count: count, level: level))
            if week.count == 7 {
                weeks.append(week)
                week = []
            }
            // Not 24 hours: some days have 23 or 25.
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = calendar.startOfDay(for: next)
        }
        if !week.isEmpty { weeks.append(week) }
        self.weeks = weeks
    }
}
