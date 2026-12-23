import Foundation

/// Texts found on this Mac and not uploaded yet, for the person to look over.
public struct Waiting: Equatable, Sendable {
    public var texts: [OutgoingText]
    /// The last message this look covered, uploaded or not.
    let through: Place
    /// Left on this Mac: from a person's number.
    public let personal: Int
    /// Messages kept these in a form this app can't read.
    public let unreadable: Int
    /// Messages rebuilt its database, so this look began at the first text.
    public let startedOver: Bool
}

/// Where uploading got to: the message's row, and its own ID to tell a
/// rebuilt database, whose rows start again, from the one we knew.
struct Place: Equatable, Sendable {
    var rowId: Int64 = 0
    var guid: String?
}

struct Inbox: Sendable {
    let chat: ChatDB
    var page = 1000

    func look(after last: Place, senders: Senders) throws -> Waiting {
        let messages = try chat.open()
        let startedOver = try last.rowId > 0 && isRebuilt(messages, since: last)
        let through = try messages.highestRowId()

        var texts: [OutgoingText] = []
        var personal = 0, unreadable = 0
        var at = startedOver ? 0 : last.rowId
        while true {
            let rows = try messages.sms(after: at, through: through, limit: page)
            guard let end = rows.last else { break }
            for row in rows {
                if senders.isPersonal(row.address) {
                    personal += 1
                } else if let body = row.body, !body.isEmpty {
                    texts.append(OutgoingText(row, body: body))
                } else {
                    unreadable += 1
                }
            }
            at = end.rowId
        }
        return Waiting(texts: texts, through: Place(rowId: through, guid: try messages.guid(at: through)),
                       personal: personal, unreadable: unreadable, startedOver: startedOver)
    }

    private func isRebuilt(_ messages: ChatDB.Connection, since last: Place) throws -> Bool {
        if try messages.highestRowIdEver() < last.rowId { return true }
        // A deleted message says nothing either way.
        guard let known = last.guid, let now = try messages.guid(at: last.rowId) else { return false }
        return known != now
    }
}
