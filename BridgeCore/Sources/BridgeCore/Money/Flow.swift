import Foundation

/// Money in, out and in fees over some transactions, by the server's rules
/// (odit-mono, stats-services/flow-math.ts), so a total here says what the
/// phone and the website say:
///
/// - Moves between the person's own accounts are neither in nor out. Their
///   fees are real, and count.
/// - Borrowed money isn't income, and paying it back isn't spending.
/// - A text whose direction the server couldn't tell counts for its fee only.
/// - Uncounted transactions, and second texts about one payment, don't count.
/// - One currency is never added to another.
public struct Flow: Equatable, Sendable {
    public struct Amounts: Equatable, Sendable {
        public var received: Decimal = 0
        public var spent: Decimal = 0
        public var fees: Decimal = 0
        public var net: Decimal { received - spent - fees }
    }

    public private(set) var byCurrency: [String: Amounts] = [:]

    public init(_ transactions: some Sequence<Transaction> = []) {
        for transaction in transactions { add(transaction) }
    }

    public var birr: Amounts { byCurrency["ETB"] ?? Amounts() }

    mutating func add(_ row: Transaction) {
        // The server's totals start from rows with an amount.
        guard row.isCounted, let amount = row.amount, amount != 0 else { return }
        if !row.isInternal {
            switch row.way {
            case .incoming where row.debtMark?.kind != "OWED": byCurrency[row.currency, default: Amounts()].received += amount
            case .outgoing where row.debtMark?.kind != "REPAID": byCurrency[row.currency, default: Amounts()].spent += amount
            default: break
            }
        }
        if let fee = row.fee, fee != 0 {
            byCurrency[row.feeCurrency ?? row.currency, default: Amounts()].fees += fee
        }
    }
}

/// A day's transactions, newest first, with what the day came to.
public struct Day: Identifiable, Equatable, Sendable {
    public let start: Date
    public let transactions: [Transaction]
    public let flow: Flow
    public var id: Date { start }

    public static func group(_ transactions: [Transaction], calendar: Calendar = .current) -> [Day] {
        Dictionary(grouping: transactions) { calendar.startOfDay(for: $0.date) }
            .map { start, rows in
                Day(start: start, transactions: rows.sorted { ($0.date, $0.id) > ($1.date, $1.id) }, flow: Flow(rows))
            }
            .sorted { $0.start > $1.start }
    }
}

/// Spending by category over some transactions, most first: the charts' ring.
public struct CategorySpend: Equatable, Identifiable, Sendable {
    /// Nil gathers what has no category.
    public let categoryId: Int?
    public let amount: Decimal
    public var id: Int { categoryId ?? -1 }

    public static func birr(_ transactions: [Transaction]) -> [CategorySpend] {
        Dictionary(grouping: transactions, by: \.categoryId)
            .map { CategorySpend(categoryId: $0, amount: Flow($1).birr.spent) }
            .filter { $0.amount > 0 }
            .sorted { ($0.amount, $1.id) > ($1.amount, $0.id) }
    }
}
