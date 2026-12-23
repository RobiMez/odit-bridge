import Foundation

/// The list as a spreadsheet, in 0.2.0's columns (RFC 4180).
public enum CSV {
    static let columns = [
        "Date", "Direction", "Type", "Provider", "Counterparty", "Amount", "Currency", "Fee", "BalanceAfter",
        "Category", "Reason", "InternalTransfer", "MessageID", "RawBody",
    ]

    public static func text(_ transactions: [Transaction], categories: [Category]) -> String {
        let names = Dictionary(categories.map { ($0.id, $0.name) }) { first, _ in first }
        let dates = ISO8601DateFormatter()
        dates.formatOptions = [.withInternetDateTime]
        let rows = transactions.map { row in
            [
                dates.string(from: row.date),
                row.direction ?? "",
                row.messageType ?? "",
                row.rawAddress,
                row.otherName ?? "",
                row.principalAmount ?? "",
                row.principalCurrency ?? "",
                row.feeAmount ?? "",
                row.balanceAfterAmount ?? "",
                row.categoryId.flatMap { names[$0] } ?? "",
                row.reason ?? "",
                row.isInternal ? "YES" : "NO",
                row.rawId ?? "",
                row.rawBody ?? "",
            ]
        }
        return ([columns] + rows).map { $0.map(field).joined(separator: ",") }.joined(separator: "\n") + "\n"
    }

    /// Quoted when it has to be. Names, reasons and texts are other people's
    /// words, and a spreadsheet runs a cell that starts like a formula, so
    /// those get a ' in front. An amount such as -50 stays a number.
    static func field(_ value: String) -> String {
        var value = value
        if let first = value.first, "=+-@\t\r".contains(first), Double(value) == nil { value = "'" + value }
        guard value.contains(where: { ",\"\n\r\r\n".contains($0) }) else { return value }
        return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }
}
