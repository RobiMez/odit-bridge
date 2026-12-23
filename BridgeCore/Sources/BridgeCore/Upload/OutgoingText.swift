import Foundation

/// One text as the server takes it. The fields are an Android phone's, because
/// that upload came first. They have to keep coming out as in 0.2.0: the
/// server knows a text it already has by its id and date, or its date and words.
public struct OutgoingText: Encodable, Equatable, Identifiable, Sendable {
    public let id: String
    let threadId: String
    public let address: String
    let contactName: String
    public let body: String
    let date: String
    let type: String
    let messageType = "SMS"
    let messageDirection: String
    let read: String
    let seen: String
    let status = "-1"
    let errorCode = "0"
    let replyPathPresent = "0"
    let locked = "0"
    let `protocol` = "0"

    init(_ row: ChatRow, body: String) {
        id = String(row.rowId)
        threadId = String(row.handleId)
        address = row.address
        contactName = row.address
        self.body = body
        date = String(row.epochMs)
        type = row.isFromMe ? "2" : "1"
        messageDirection = row.isFromMe ? "OUTGOING" : "INCOMING"
        read = row.isRead ? "1" : "0"
        seen = read
    }

    public var sentAt: Date { Date(timeIntervalSince1970: (Double(date) ?? 0) / 1000) }
    public var isFromMe: Bool { type == "2" }
    var rowId: Int64 { Int64(id) ?? 0 }
}
