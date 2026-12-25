import Foundation

/// What the server has for this Mac: the list, categories, charts, and edits.
struct OditData: Sendable {
    let server: Server
    let credential: Credential
    let deviceId: String

    private struct Page: Decodable {
        struct Pagination: Decodable { let hasMore: Bool? }
        /// A row that can't be read is left out, not the whole page with it.
        struct Row: Decodable {
            let transaction: Transaction?
            init(from decoder: Decoder) throws { transaction = try? Transaction(from: decoder) }
        }
        let data: [Row]
        let pagination: Pagination?
    }

    private struct Answer<T: Decodable>: Decodable { let data: T }

    /// Every transaction, newest first. `financial` leaves out the texts that
    /// move no money, by the rule the phones' lists use: adverts, codes, notices.
    func transactions(pageSize: Int = 1000) async throws -> [Transaction] {
        var all: [Transaction] = []
        var seen: Set<Int> = []
        var skip = 0
        while true {
            let page = try await server.json(Page.self, server.request("GET", "api/v2/messages/\(deviceId)", query: [
                "limit": String(pageSize), "skip": String(skip), "sortBy": "rawDate", "sortOrder": "desc", "financial": "true",
            ], as: credential))
            // A text that arrives between two pages pushes the rest down by one.
            all += page.data.compactMap(\.transaction).filter { seen.insert($0.id).inserted }
            skip += page.data.count
            guard !page.data.isEmpty, page.pagination?.hasMore ?? (page.data.count >= pageSize) else { return all }
        }
    }

    func categories() async throws -> [Category] {
        try await server.json(Answer<[Category]>.self, server.request("GET", "api/v2/categories/me", as: credential)).data
    }

    /// `minutes` ahead of UTC, so the server's days are this Mac's.
    func summary(minutes: Int) async throws -> ChartSummary {
        try await server.json(Answer<ChartSummary>.self, server.request(
            "GET", "api/v2/charts/\(deviceId)/summary-all", query: ["tz": String(minutes)], as: credential)).data
    }

    /// Changes only what is given. A category or reason of nil clears it.
    func change(_ id: Int, categoryId: Int?? = nil, reason: String?? = nil) async throws -> Transaction {
        var body: [String: Any] = [:]
        if let categoryId { body["categoryId"] = categoryId ?? NSNull() }
        if let reason { body["reason"] = reason ?? NSNull() }
        return try await server.json(Answer<Transaction>.self, server.request(
            "PATCH", "api/v2/messages/\(deviceId)/\(id)", body: JSONSerialization.data(withJSONObject: body), as: credential)).data
    }

    /// The server files these under a category of their own, and takes them
    /// back out of it, so the answer is the transaction as it is now.
    func markInternal(_ id: Int, _ isInternal: Bool) async throws -> Transaction {
        _ = try await server.send(server.request(
            "POST", "api/v2/messages/\(deviceId)/\(id)/mark-internal",
            body: JSONSerialization.data(withJSONObject: ["isInternal": isInternal]), as: credential))
        return try await server.json(Answer<Transaction>.self, server.request(
            "GET", "api/v2/messages/\(deviceId)/\(id)", as: credential)).data
    }

    /// The senders Odit knows today. Public, so it needs no account.
    static func senders(_ server: Server) async throws -> Senders {
        try await server.json(Senders.self, server.request("GET", "api/providers", as: .none))
    }
}
