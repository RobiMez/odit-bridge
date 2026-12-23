import Foundation

/// A text as the server read it: one row of GET /api/v2/messages/:deviceId.
public struct Transaction: Codable, Identifiable, Hashable, Sendable {
    public let id: Int
    public let rawId: String?
    public let rawAddress: String
    public let rawBody: String?
    public let rawDate: String
    public let messageType: String?
    /// The type in words, from the text's own pattern.
    public let typeLabel: TypeLabel?
    /// Which way the money went: INCOMING, OUTGOING or UNKNOWN. Not the
    /// text's own direction, which is incoming for everything a bank sends.
    public let direction: String?
    public let principalAmount: String?
    public let principalCurrency: String?
    public let feeAmount: String?
    public let feeCurrency: String?
    public let balanceAfterAmount: String?
    public let balanceAfterCurrency: String?
    public let extractedAt: String?
    public var categoryId: Int?
    public var reason: String?
    public var isInternalTransfer: Bool?
    /// Taken out of the totals by the person.
    public let uncountedAt: String?
    /// The same payment told by another text, which counts instead.
    public let twinOfId: Int?
    public let debtMark: DebtMark?
    public let extractionParticipants: [Participant]?

    public struct TypeLabel: Codable, Hashable, Sendable {
        public let en: String?
        public let am: String?
    }

    public struct DebtMark: Codable, Hashable, Sendable {
        /// LENT, OWED or REPAID.
        public let kind: String?
    }

    public struct Participant: Codable, Hashable, Sendable {
        public let accountIdentifier: String
        public let accountName: String?
        /// SENDER, RECEIVER or MERCHANT.
        public let role: String
        /// The person said this account isn't theirs.
        public let notMine: Bool?
        public let wallet: Wallet?
        public let fragment: Fragment?
    }

    public struct Wallet: Codable, Hashable, Sendable {
        public let isOwn: Bool?
        public let provider: String?
        public let label: String?
    }

    public struct Fragment: Codable, Hashable, Sendable {
        public let identifier: String?
    }

    public enum Way: Equatable, Sendable { case incoming, outgoing, unknown }

    public var way: Way {
        switch direction {
        case "INCOMING": .incoming
        case "OUTGOING": .outgoing
        default: .unknown
        }
    }

    public var date: Date {
        Date(timeIntervalSince1970: (Double(rawDate) ?? 0) / 1000)
    }

    public var amount: Decimal? { Self.decimal(principalAmount) }
    public var fee: Decimal? { Self.decimal(feeAmount) }
    public var balanceAfter: Decimal? { Self.decimal(balanceAfterAmount) }
    public var currency: String { principalCurrency ?? "ETB" }

    public var isInternal: Bool { isInternalTransfer == true }
    public var isCounted: Bool { uncountedAt == nil && twinOfId == nil }
    /// The server made nothing of this text.
    public var isUnread: Bool { extractedAt == nil }

    /// "10,000.50", as some patterns leave it.
    static func decimal(_ text: String?) -> Decimal? {
        guard let text else { return nil }
        return Decimal(string: text.replacingOccurrences(of: ",", with: ""), locale: Locale(identifier: "en_US_POSIX"))
    }

    // MARK: Who and what

    /// "Transfer sent", from the server, else its type name in plain words.
    public var typeName: String {
        if let name = typeLabel?.en, !name.isEmpty { return name }
        guard let messageType, !messageType.isEmpty else { return "Transaction" }
        let words = messageType.replacingOccurrences(of: "_", with: " ").lowercased()
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    private func side(_ roles: String...) -> Participant? {
        extractionParticipants?.first { roles.contains($0.role.uppercased()) }
    }

    /// The side that isn't the owner: who was paid, or who paid.
    public var otherSide: Participant? {
        switch way {
        case .outgoing: side("RECEIVER", "MERCHANT")
        case .incoming: side("SENDER")
        case .unknown: side("SENDER") ?? side("RECEIVER", "MERCHANT")
        }
    }

    public var otherName: String? {
        guard let other = otherSide else { return nil }
        let name = [other.accountName, other.accountIdentifier]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty }
        return name
    }

    /// "···4821" for the owner's own account, when the text named it.
    public var ownAccount: String? {
        let mine = way == .outgoing ? side("SENDER") : side("RECEIVER")
        guard let mine, mine.notMine != true, let id = mine.fragment?.identifier ?? mine.wallet.map({ _ in mine.accountIdentifier })
        else { return nil }
        // The digits after the mask: "7*****910" ends in 910, not 7910.
        let tail = id.reversed().prefix { $0.isNumber }.prefix(4).reversed()
        return tail.count >= 2 ? "···" + String(tail) : nil
    }
}

public struct Category: Codable, Identifiable, Hashable, Sendable {
    public let id: Int
    public let name: String
    public let color: String?
    public let parentId: Int?
}
