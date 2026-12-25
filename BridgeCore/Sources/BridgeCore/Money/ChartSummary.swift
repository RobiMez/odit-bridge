import Foundation

/// The periods the server adds up, by the names it gives them.
public enum Span: String, CaseIterable, Identifiable, Sendable {
    case day, week, month, quarter, year, all
    public var id: String { rawValue }
}

/// GET /api/v2/charts/:deviceId/summary-all: the server's totals for its six
/// periods. The charts show these and not sums of the list, so they match the
/// website.
public struct ChartSummary: Decodable, Equatable, Sendable {
    public struct Period: Decodable, Equatable, Sendable {
        public let combined: Combined
        public let period: Bounds
    }

    public struct Combined: Decodable, Equatable, Sendable {
        public let totalIncoming: Double
        public let totalOutgoing: Double
        public let totalFees: Double
        public let net: Double
        public let totalTransactions: Int
        public let currentBalance: Double?
    }

    public struct Bounds: Decodable, Equatable, Sendable {
        public let startDate: String
        public let endDate: String

        /// Nil when the server's dates can't be read.
        public var interval: DateInterval? {
            guard let start = Self.date(startDate), let end = Self.date(endDate), start <= end else { return nil }
            return DateInterval(start: start, end: end)
        }

        private static func date(_ text: String) -> Date? {
            (try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
                ?? (try? Date(text, strategy: .iso8601))
        }
    }

    public let periods: [String: Period]
    public let balances: [String: Double]?

    public subscript(span: Span) -> Period? { periods[span.rawValue] }
}
