import Foundation

/// What this Mac remembers between launches about uploading. The names are
/// 0.2.0's, so an update carries on where that version stopped.
struct Ledger {
    let defaults: UserDefaults

    private static let row = "odit.lastSyncedRowId"
    private static let guid = "odit.lastSyncedGuid"
    private static let date = "odit.lastSyncDate"
    private static let owed = "odit.readingOwed"

    var place: Place {
        get { Place(rowId: Int64(defaults.integer(forKey: Self.row)), guid: defaults.string(forKey: Self.guid)) }
        nonmutating set {
            defaults.set(Int(newValue.rowId), forKey: Self.row)
            defaults.set(newValue.guid, forKey: Self.guid)
        }
    }

    var lastUpload: Date? {
        get { defaults.object(forKey: Self.date) as? Date }
        nonmutating set { defaults.set(newValue, forKey: Self.date) }
    }

    /// Texts went up that the server hasn't said it has read.
    var readingOwed: Bool {
        get { defaults.bool(forKey: Self.owed) }
        nonmutating set { defaults.set(newValue, forKey: Self.owed) }
    }

    func startOver() {
        defaults.removeObject(forKey: Self.row)
        defaults.removeObject(forKey: Self.guid)
    }
}
