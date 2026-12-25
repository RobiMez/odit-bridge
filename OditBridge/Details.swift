import BridgeCore
import SwiftUI

/// One transaction: what the text said, and the three things a person can
/// change about it.
struct Details: View {
    let bridge: Bridge
    let transaction: BridgeCore.Transaction

    @State private var categoryId: Int?
    @State private var reason: String
    @State private var isInternal: Bool
    @State private var isSaving = false
    @State private var trouble: String?
    @FocusState private var isTyping: Bool
    @Environment(\.dismiss) private var dismiss

    init(bridge: Bridge, transaction: BridgeCore.Transaction) {
        self.bridge = bridge
        self.transaction = transaction
        _categoryId = State(initialValue: transaction.categoryId)
        _reason = State(initialValue: transaction.reason ?? "")
        _isInternal = State(initialValue: transaction.isInternal)
    }

    private var typedReason: String { reason.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isChanged: Bool {
        categoryId != transaction.categoryId || typedReason != (transaction.reason ?? "") || isInternal != transaction.isInternal
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    heading
                    facts
                    if let text = transaction.rawBody, !text.isEmpty {
                        Text(text)
                            .font(.body).foregroundStyle(Theme.inkSecondary).textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(16)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Theme.card, in: Theme.corner())
                    }
                    edits
                }
                .padding(24)
            }
            HStack(spacing: 8) {
                if let trouble { Text(trouble).font(.small).foregroundStyle(Theme.inkSecondary) }
                Spacer(minLength: 0)
                Button(isChanged ? "Cancel" : "Close") { dismiss() }
                    .buttonStyle(OditButton(kind: .tonal)).keyboardShortcut(.cancelAction)
                if isChanged {
                    Button("Save") { Task { await save() } }
                        .buttonStyle(OditButton()).keyboardShortcut(.defaultAction).disabled(isSaving)
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
        }
        .foregroundStyle(Theme.ink)
        .background(Theme.background)
        .frame(width: 480, height: 620)
        // A sheet puts the cursor in its first field, with the reason selected.
        .defaultFocus($isTyping, false)
        .task {
            try? await Task.sleep(for: .milliseconds(1))
            isTyping = false
        }
    }

    private var bank: String { bridge.senders.name(for: transaction.rawAddress) ?? transaction.rawAddress }

    private var heading: some View {
        HStack(alignment: .center, spacing: 14) {
            ProviderMark(provider: bridge.senders.provider(for: transaction.rawAddress), name: bank, way: transaction.way)
            VStack(alignment: .leading, spacing: 3) {
                Text(transaction.otherName ?? transaction.typeName).font(.heading)
                if transaction.otherName != nil {
                    Text(transaction.typeName).font(.small).foregroundStyle(Theme.inkSecondary)
                }
            }
            Spacer(minLength: 12)
            if let amount = Words.amount(transaction) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(amount).font(.title).foregroundStyle(transaction.way == .incoming ? Theme.moneyIn : Theme.ink)
                    Text(transaction.currency).font(.small).foregroundStyle(Theme.inkTertiary)
                }
                .monospacedDigit().fixedSize()
            }
        }
    }

    private var facts: some View {
        let (_, date) = Words.day(transaction.date)
        let account = [bank, transaction.ownAccount].compactMap { $0 }.joined(separator: " ")
        // A name on the heading says who; this says which account of theirs.
        let other = transaction.otherSide?.accountIdentifier
        return VStack(spacing: 10) {
            fact("Date", "\(date), \(Words.time(transaction.date))")
            fact("Account", account)
            if let other, !other.isEmpty, other != transaction.otherName {
                fact(transaction.way == .incoming ? "From" : "To", other)
            }
            if let fee = transaction.fee, fee != 0 {
                fact("Fees", "\(Words.exact(fee)) \(transaction.feeCurrency ?? transaction.currency)")
            }
            if let balance = transaction.balanceAfter {
                fact("Balance after", "\(Words.exact(balance)) \(transaction.balanceAfterCurrency ?? transaction.currency)")
            }
            if !transaction.isCounted { fact("Counted", "No") }
        }
    }

    private func fact(_ name: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(name).foregroundStyle(Theme.inkSecondary)
            Spacer(minLength: 0)
            Text(value).monospacedDigit().multilineTextAlignment(.trailing).textSelection(.enabled)
        }
        .font(.body)
    }

    // MARK: Changing it

    private var edits: some View {
        VStack(alignment: .leading, spacing: 16) {
            labeled("Category") { CategoryMenu(categories: bridge.categories, selection: $categoryId) }
            labeled("Reason") {
                TextField("Reason", text: $reason, prompt: Text("What it was for")).focused($isTyping).fieldBox()
            }
            Toggle(isOn: $isInternal) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Between your accounts").font(.body)
                    Text("Counts as neither money in nor money out.").font(.small).foregroundStyle(Theme.inkSecondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch)
            .tint(Theme.primary)
        }
        .disabled(isSaving)
    }

    private func labeled(_ name: String, @ViewBuilder _ input: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(name).font(.small).foregroundStyle(Theme.inkSecondary)
            input()
        }
    }

    private func save() async {
        isSaving = true
        trouble = nil
        defer { isSaving = false }
        do {
            // One at a time, so a change that went through stays even if the next one fails.
            // This one first: the server files it under a category, and a picked one wins.
            if isInternal != transaction.isInternal { try await bridge.setInternal(isInternal, of: transaction.id) }
            if categoryId != transaction.categoryId { try await bridge.setCategory(categoryId, of: transaction.id) }
            if typedReason != (transaction.reason ?? "") {
                try await bridge.setReason(typedReason.isEmpty ? nil : typedReason, of: transaction.id)
            }
            dismiss()
        } catch {
            trouble = switch error as? Problem {
            case .offline: "No connection, so this isn't saved."
            case .needsSignIn: "Sign in again to save this."
            default: "Odit's server is having trouble, so this isn't saved."
            }
        }
    }
}

/// Every category with its colour, the smaller ones under the one they belong to.
struct CategoryMenu: View {
    let categories: [BridgeCore.Category]
    @Binding var selection: Int?

    var body: some View {
        let chosen = categories.first { $0.id == selection }
        Menu {
            Button("None") { selection = nil }
            Divider()
            ForEach(ordered) { category in
                Button {
                    selection = category.id
                } label: {
                    Label {
                        Text(category.parentId == nil ? category.name : "    \(category.name)")
                    } icon: {
                        Image(nsImage: Self.dot(category.color))
                    }
                }
            }
        } label: {
            HStack(spacing: 8) {
                if let chosen { CategoryDot(hex: chosen.color) }
                Text(chosen?.name ?? "None").font(.body).foregroundStyle(chosen == nil ? Theme.inkSecondary : Theme.ink)
                Spacer(minLength: 8)
                Icon("caret.down", size: 12).foregroundStyle(Theme.inkSecondary)
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: 38)
            .background(Theme.card, in: Theme.corner(10))
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .accessibilityLabel("Category")
        .accessibilityValue(chosen?.name ?? "None")
    }

    private var ordered: [BridgeCore.Category] {
        let ids = Set(categories.map(\.id))
        let children = Dictionary(grouping: categories) { $0.parentId.flatMap { ids.contains($0) ? $0 : nil } }
        return (children[nil] ?? []).flatMap { [$0] + (children[$0.id] ?? []) }
    }

    /// macOS menus draw images, not views.
    private static func dot(_ hex: String?) -> NSImage {
        let color = Color(hex: hex).map { NSColor($0) } ?? .tertiaryLabelColor
        return NSImage(size: NSSize(width: 10, height: 10), flipped: false) { box in
            color.setFill()
            NSBezierPath(roundedRect: box, xRadius: 3, yRadius: 3).fill()
            return true
        }
    }
}
