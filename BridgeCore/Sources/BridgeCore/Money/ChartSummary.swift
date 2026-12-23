import Foundation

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
    }

    public let periods: [String: Period]
    public let balances: [String: Double]?
}
