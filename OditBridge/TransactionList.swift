import BridgeCore
import SwiftUI

/// What Odit made of the uploaded texts, by day; or why it isn't here.
struct TransactionList: View {
    let bridge: Bridge
    let google: GoogleSignIn
    /// One day alone, picked on the charts.
    @Binding var only: Date?
    @State private var opened: BridgeCore.Transaction?

    var body: some View {
        if bridge.account.user == nil {
            SignInPanel(bridge: bridge, google: google)
        } else {
            switch bridge.list {
            case .notLoaded, .loading: Skeleton()
            case .failed(let problem): failed(problem)
            case .loaded:
                if bridge.days.isEmpty {
                    empty("No transactions yet", bridge.waiting?.texts.isEmpty == false
                        ? "They show up here once your texts are uploaded."
                        : "Bank texts reach this Mac from your iPhone. There, open Settings, Messages, Text Message Forwarding, and turn on this Mac.")
                } else {
                    days
                }
            }
        }
    }

    private var days: some View {
        let categories = Dictionary(bridge.categories.map { ($0.id, $0) }) { first, _ in first }
        return LazyVStack(alignment: .leading, spacing: 0, pinnedViews: .sectionHeaders) {
            if only != nil {
                Button { only = nil } label: {
                    HStack(spacing: 8) {
                        Text("Show every day")
                        Icon("x.plain", size: 12)
                    }
                }
                .buttonStyle(OditButton(kind: .tonal))
                .padding(.bottom, 12)
            }
            ForEach(only.map { day in bridge.days.filter { $0.start == day } } ?? bridge.days) { day in
                Section {
                    ForEach(day.transactions) { row in
                        Button { opened = row } label: {
                            TransactionRow(transaction: row, senders: bridge.senders,
                                           category: row.categoryId.flatMap { categories[$0] })
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    Color.clear.frame(height: 20)
                } header: {
                    DayHeading(day: day)
                }
            }
        }
        .sheet(item: $opened) { Details(bridge: bridge, transaction: $0) }
        #if DEBUG
        .onAppear { if Demo.opensFirst { opened = bridge.transactions.first } }
        #endif
    }

    private func failed(_ problem: Problem) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            switch problem {
            case .anotherAccount:
                empty("This Mac is linked to another account",
                      "Sign in with that one, or remove this Mac from it on odit.et, under Devices.")
            default:
                empty("Couldn't load your transactions",
                      problem == .offline ? "There's no connection." : "Odit's server is having trouble.")
                Button { Task { await bridge.reload() } } label: {
                    HStack(spacing: 8) {
                        Icon("sync")
                        Text("Try again")
                    }
                }
                .buttonStyle(OditButton())
            }
        }
    }

    private func empty(_ title: String, _ words: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.heading)
            if let words {
                Text(words).font(.body).foregroundStyle(Theme.inkSecondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.top, 8)
    }
}

private struct DayHeading: View {
    let day: Day

    var body: some View {
        let (name, date) = Words.day(day.start)
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(name).font(.body)
            Text(date).font(.small).foregroundStyle(Theme.inkTertiary)
            Spacer(minLength: 16)
            if let net = Words.net(day.flow) {
                Text(net).font(.small).monospacedDigit().foregroundStyle(Theme.inkSecondary)
            }
        }
        .lineLimit(1)
        .padding(.vertical, 8)
        .background(Theme.background)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// One transaction, as the phones show it, laid out for a wide window: who
/// over what it was and which account, the category over the reason, the
/// amount over the time.
struct TransactionRow: View {
    let transaction: BridgeCore.Transaction
    let senders: Senders
    let category: BridgeCore.Category?

    static let height: CGFloat = 60
    static let categoryWidth: CGFloat = 170
    static let amountWidth: CGFloat = 136

    private var bank: String { senders.name(for: transaction.rawAddress) ?? transaction.rawAddress }

    var body: some View {
        // The server made nothing of it: the text itself is all there is to say.
        let isUnread = transaction.isUnread || (transaction.amount == nil && transaction.messageType == nil)
        let name = transaction.otherName
        let account = [bank, transaction.ownAccount].compactMap { $0 }.joined(separator: " ")
        HStack(spacing: 14) {
            ProviderMark(provider: senders.provider(for: transaction.rawAddress), name: bank, way: transaction.way)
            VStack(alignment: .leading, spacing: 3) {
                Text(isUnread ? "Odit couldn't read this text" : name ?? transaction.typeName).font(.body)
                Group {
                    if isUnread {
                        Text((transaction.rawBody ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " "))
                    } else {
                        Text(name == nil ? account : "\(transaction.typeName) · \(account)")
                    }
                }
                .font(.small).foregroundStyle(Theme.inkSecondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .leading, spacing: 3) {
                if let category {
                    HStack(spacing: 6) {
                        CategoryDot(hex: category.color)
                        Text(category.name).font(.small)
                    }
                } else if transaction.isInternal {
                    // Why the day's total leaves it out.
                    Text("Between your accounts").font(.small)
                }
                if let reason = transaction.reason, !reason.isEmpty {
                    Text(reason).font(.small).foregroundStyle(Theme.inkTertiary)
                }
            }
            .frame(width: Self.categoryWidth, alignment: .leading)

            VStack(alignment: .trailing, spacing: 3) {
                if let amount = Words.amount(transaction) {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(amount).font(.body).foregroundStyle(transaction.way == .incoming ? Theme.moneyIn : Theme.ink)
                        Text(transaction.currency).font(.small).foregroundStyle(Theme.inkTertiary)
                    }
                    .monospacedDigit()
                }
                Text(transaction.isCounted ? Words.time(transaction.date) : "Not counted, \(Words.time(transaction.date))")
                    .font(.small).foregroundStyle(Theme.inkTertiary)
            }
            .fixedSize()
            // Wide enough for hundreds of thousands, so the columns line up.
            .frame(minWidth: Self.amountWidth, alignment: .trailing)
        }
        .lineLimit(1)
        .frame(height: Self.height)
        .opacity(transaction.isCounted ? 1 : 0.5)
        .accessibilityElement(children: .combine)
    }
}

/// The list while it loads: the same rows, with bars for words.
private struct Skeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                bone(96, 12)
                Spacer()
                bone(72, 10)
            }
            .frame(height: 34)
            ForEach(0..<6) { i in
                HStack(spacing: 14) {
                    Theme.corner(11).fill(Theme.card).frame(width: 40, height: 40)
                    VStack(alignment: .leading, spacing: 9) {
                        bone([140, 104, 168][i % 3], 12)
                        bone([190, 220, 150][i % 3], 10)
                    }
                    Spacer()
                    HStack { bone([64, 84, 52][i % 3], 10) }.frame(width: TransactionRow.categoryWidth, alignment: .leading)
                    VStack(alignment: .trailing, spacing: 9) {
                        bone(88, 12)
                        bone(48, 10)
                    }
                    .frame(width: TransactionRow.amountWidth, alignment: .trailing)
                }
                .frame(height: TransactionRow.height)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Loading your transactions")
    }

    private func bone(_ width: CGFloat, _ height: CGFloat) -> some View {
        Theme.corner(4).fill(Theme.card).frame(width: width, height: height)
    }
}
