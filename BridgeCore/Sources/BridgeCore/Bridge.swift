import Foundation
import Observation

/// What stops something, in terms a screen can say.
public enum Problem: Error, Equatable, Sendable {
    /// No Full Disk Access.
    case noAccess
    /// Messages has never been set up on this Mac.
    case noMessages
    case needsSignIn
    case anotherAccount
    case offline
    case serverTrouble
    case other(String)

    init(_ error: Error) {
        self = switch error {
        case let problem as Problem: problem
        case ChatDBError.noAccess: .noAccess
        case ChatDBError.notFound: .noMessages
        case ChatDBError.unreadable(let why): .other(why)
        case UploadError.needsSignIn, ServerError.signedOut: .needsSignIn
        case UploadError.anotherAccount: .anotherAccount
        case ServerError.offline: .offline
        case ServerError.unavailable, ServerError.unexpectedAnswer: .serverTrouble
        case ServerError.refused(let status, _, let message): .other(message ?? "The server answered \(status)")
        case SignInError.google(let why): .other(why)
        default: .other(error.localizedDescription)
        }
    }
}

extension Problem: CustomStringConvertible {
    /// For the log. The screens have their own words.
    public var description: String {
        switch self {
        case .noAccess: "no Full Disk Access"
        case .noMessages: "no Messages database on this Mac"
        case .needsSignIn: "needs a signed-in account"
        case .anotherAccount: "this Mac is linked to another account"
        case .offline: "no connection"
        case .serverTrouble: "the server is having trouble"
        case .other(let why): why
        }
    }
}

public struct LogEntry: Identifiable, Equatable, Sendable {
    public enum Level: Sendable { case info, warning, error }
    public let id = UUID()
    public let date: Date
    public let level: Level
    public let text: String
}

/// The whole app behind the screens: they show what is here and call these
/// actions. Nothing uploads unless `upload` is called.
@MainActor
@Observable
public final class Bridge {
    public enum Work: Equatable, Sendable {
        case idle
        case looking
        case sending(Int, of: Int)
        /// The server is turning the texts into transactions.
        case reading
    }

    public enum List: Equatable, Sendable {
        case notLoaded
        case loading
        case loaded
        case failed(Problem)
    }

    public let account: Account
    public private(set) var senders = Senders.bundled
    /// Texts to look over, or nil before the first look.
    public private(set) var waiting: Waiting?
    public private(set) var work = Work.idle
    /// What stopped the last look or upload.
    public private(set) var problem: Problem?
    /// Texts are on the server that it hasn't turned into transactions yet.
    public private(set) var readingOwed: Bool

    public private(set) var list = List.notLoaded
    public private(set) var transactions: [Transaction] = [] {
        didSet { days = Day.group(transactions) }
    }
    public private(set) var days: [Day] = []
    public private(set) var categories: [Category] = []
    public private(set) var summary: ChartSummary?
    public private(set) var log: [LogEntry] = []

    private let ledger: Ledger
    private let inbox: Inbox

    public init(account: Account, chat: ChatDB, defaults: UserDefaults) {
        self.account = account
        ledger = Ledger(defaults: defaults)
        readingOwed = ledger.readingOwed
        inbox = Inbox(chat: chat)
    }

    public var lastUpload: Date? { ledger.lastUpload }
    public var isBusy: Bool { work != .idle }
    /// False once someone has signed out, on another account's Mac, and on a
    /// Mac that has never uploaded: nobody is known to own it until they sign in.
    public var canUpload: Bool {
        switch account.uploading {
        case nil, .some(.none): false
        case .session: true
        case .device: ledger.lastUpload != nil || ledger.place.rowId > 0
        }
    }

    /// Opening the app: look at Messages, load the list, finish what a closed
    /// app left behind. None of it uploads a text.
    public func start() async {
        await look()
        await account.refresh()
        if let fresh = try? await OditData.senders(account.server), !fresh.providers.isEmpty { senders = fresh }
        if ledger.readingOwed, account.uploading != nil { await finishReading() }
        await reload()
    }

    // MARK: Uploading

    public func look() async {
        guard !isBusy else { return }
        work = .looking
        defer { work = .idle }
        await lookNow()
    }

    private func lookNow() async {
        let inbox = inbox, place = ledger.place, senders = senders
        do {
            let found = try await Task.detached { try inbox.look(after: place, senders: senders) }.value
            let isNews = found != waiting
            waiting = found
            if problem == .noAccess || problem == .noMessages { problem = nil }
            if found.startedOver { note("Messages rebuilt its database, so every text is checked again", .warning) }
            // The app looks every time it comes to the front.
            guard isNews else { return }
            note("Found \(found.texts.count) new texts. Left alone: \(found.personal) from people, \(found.unreadable) unreadable")
        } catch {
            fail(error, "Couldn't read Messages")
        }
    }

    /// Sends the texts the person has just looked over.
    public func upload() async {
        guard !isBusy, let looked = waiting, !looked.texts.isEmpty else { return }
        let total = looked.texts.count
        problem = nil
        work = .sending(0, of: total)
        defer { work = .idle }

        let uploader = Uploader(account: account, ledger: ledger)
        do {
            let result = try await uploader.send(looked) { sent in
                waiting?.texts = Array(looked.texts.dropFirst(sent))
                work = .sending(sent, of: total)
            }
            note("Uploaded \(result.sent) texts: \(result.new) new, \(result.already) already there, \(result.unusable) unusable")
        } catch {
            // What did arrive is read by the next upload, or the next launch.
            readingOwed = ledger.readingOwed
            fail(error, "The upload stopped")
            return
        }
        work = .reading
        await read(uploader)
        await lookNow()
        await reload()
    }

    private func finishReading() async {
        guard !isBusy else { return }
        work = .reading
        defer { work = .idle }
        await read(Uploader(account: account, ledger: ledger))
    }

    private func read(_ uploader: Uploader) async {
        defer { readingOwed = ledger.readingOwed }
        do {
            guard try await !uploader.read() else { return }
            note("The server hasn't finished reading the texts. The app asks again next time", .warning)
        } catch {
            note("The server couldn't read the texts yet: \(Problem(error))", .warning)
        }
    }

    /// Looks at every text again, from the first. The server skips the ones it has.
    public func startOver() async {
        guard !isBusy else { return }
        ledger.startOver()
        note("Starting over from the first text")
        await look()
    }

    // MARK: The list

    private var data: OditData {
        OditData(server: account.server, credential: account.reading, deviceId: account.deviceId)
    }

    public func reload() async {
        guard account.user != nil else {
            forgetList()
            return
        }
        if account.link == .anotherAccount {
            forgetList()
            list = .failed(.anotherAccount)
            return
        }
        let data = data
        // A list already on screen stays there while a fresh one loads.
        if list != .loaded { list = .loading }
        do {
            async let transactions = data.transactions()
            async let categories = data.categories()
            let (rows, kinds) = try await (transactions, categories)
            guard data.credential == account.reading, data.deviceId == account.deviceId else { return }
            self.categories = kinds
            self.transactions = rows
            list = .loaded
            note("Loaded \(rows.count) transactions")
        } catch let error as ServerError where error.isAboutSession {
            await account.refresh()
            if account.user == nil { forgetList() } else { list = .failed(.serverTrouble) }
        } catch {
            guard data.credential == account.reading else { return }
            note("Couldn't load the list: \(Problem(error))", .error)
            if list != .loaded { list = .failed(Problem(error)) }
        }
    }

    public func loadSummary() async {
        guard account.user != nil else { return }
        let data = data
        do {
            let summary = try await data.summary(minutes: TimeZone.current.secondsFromGMT() / 60)
            if data.credential == account.reading { self.summary = summary }
        } catch {
            note("Couldn't load the charts: \(Problem(error))", .error)
        }
    }

    public func setCategory(_ categoryId: Int?, of id: Int) async throws {
        replace(try await said { try await data.change(id, categoryId: .some(categoryId)) })
    }

    public func setReason(_ reason: String?, of id: Int) async throws {
        replace(try await said { try await data.change(id, reason: .some(reason)) })
    }

    public func setInternal(_ isInternal: Bool, of id: Int) async throws {
        try await said { try await data.markInternal(id, isInternal) }
        guard let i = transactions.firstIndex(where: { $0.id == id }) else { return }
        transactions[i].isInternalTransfer = isInternal
    }

    private func said<T>(_ call: () async throws -> T) async throws -> T {
        do { return try await call() } catch { throw Problem(error) }
    }

    /// The answer to a change may leave out what the list joins on, such as
    /// the names on both sides, so only what was changed is taken from it.
    private func replace(_ changed: Transaction) {
        guard let i = transactions.firstIndex(where: { $0.id == changed.id }) else { return }
        transactions[i].categoryId = changed.categoryId
        transactions[i].reason = changed.reason
        transactions[i].isInternalTransfer = changed.isInternalTransfer ?? transactions[i].isInternalTransfer
    }

    private func forgetList() {
        transactions = []
        categories = []
        summary = nil
        list = .notLoaded
    }

    // MARK: The account

    /// Throws a `Problem`, or `SignInError.closed` when the person backed out.
    public func signIn(google: GoogleSignIn, window: SignInWindow) async throws {
        try await signIn { try await account.signIn(google: google, window: window) }
    }

    public func signIn(email: String, password: String) async throws {
        try await signIn { try await account.signIn(email: email, password: password) }
    }

    private func signIn(_ call: () async throws -> Void) async throws {
        do {
            try await call()
        } catch SignInError.closed {
            throw SignInError.closed
        } catch where account.user == nil {
            note("Couldn't sign in: \(Problem(error))", .error)
            throw Problem(error)
        } catch {
            // Signed in, and this Mac gets linked on the next refresh.
            note("Signed in, but couldn't link this Mac yet: \(Problem(error))", .warning)
        }
        if problem == .needsSignIn || problem == .anotherAccount { problem = nil }
        note("Signed in")
        await reload()
    }

    public func signOut() async {
        forgetList()
        await account.signOut()
        note("Signed out")
    }

    /// False when it isn't a device ID.
    public func use(deviceId: String) async -> Bool {
        guard !isBusy, await account.use(deviceId: deviceId) else { return false }
        // Another ID has none of this Mac's texts yet.
        ledger.startOver()
        forgetList()
        await look()
        await reload()
        return true
    }

    public func use(address: ServerAddress) {
        guard !isBusy, address != account.server.address else { return }
        account.use(address: address)
        forgetList()
        note("Server: \(address.text)")
    }

    // MARK: The log

    private func fail(_ error: Error, _ what: String) {
        problem = Problem(error)
        note("\(what): \(Problem(error))", .error)
    }

    /// Counts and causes only. Never a text, a name or an amount: people send
    /// this log along with bug reports.
    private func note(_ text: String, _ level: LogEntry.Level = .info) {
        log.insert(LogEntry(date: Date(), level: level, text: text), at: 0)
        if log.count > 500 { log.removeLast(log.count - 500) }
    }
}
