import AppKit
import BridgeCore
import SwiftUI

/// The app's one list: texts that haven't gone up yet on top, and under them
/// what Odit made of the ones that have.
struct MainScreen: View {
    let bridge: Bridge
    let google: GoogleSignIn
    @State private var isSigningOut = false
    /// The list's width without its scroll bar, so the header lines up with it.
    @State private var listWidth: CGFloat?

    static let width: CGFloat = 780

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    UploadCard(bridge: bridge)
                    TransactionList(bridge: bridge, google: google)
                }
                .frame(maxWidth: Self.width, alignment: .leading)
                .padding(.horizontal, 32)
                .padding(.top, 8)
                .padding(.bottom, 40)
                .frame(maxWidth: .infinity)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { listWidth = $0 }
            }
        }
        .foregroundStyle(Theme.ink)
        .background(Theme.background)
        .frame(minWidth: 620, minHeight: 440)
        .alert("Sign out?", isPresented: $isSigningOut) {
            Button("Sign out", role: .destructive) { Task { await bridge.signOut() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("New texts won't upload from this Mac until someone signs in again.")
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Transactions").font(.title).accessibilityAddTraits(.isHeader)
                if let status { Text(status).font(.small).foregroundStyle(Theme.inkSecondary) }
            }
            Spacer(minLength: 16)
            Button { Task { await refresh() } } label: { Icon("sync", size: 20) }
                .buttonStyle(OditButton(kind: .plain))
                .disabled(bridge.isBusy)
                .help("Check for new texts")
                .accessibilityLabel("Check for new texts")
            if !bridge.transactions.isEmpty {
                Button { Export.csv(bridge) } label: { Icon("export", size: 20) }
                    .buttonStyle(OditButton(kind: .plain))
                    .help("Export as CSV")
                    .accessibilityLabel("Export as CSV")
            }
            if let user = bridge.account.user { account(user) }
        }
        .frame(maxWidth: Self.width)
        .padding(.horizontal, 32)
        .padding(.top, 44)
        .padding(.bottom, 16)
        .frame(maxWidth: listWidth ?? .infinity)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func refresh() async {
        await bridge.look()
        await bridge.reload()
    }

    /// Whether everything is up there, when no card says so.
    private var status: String? {
        let last = bridge.lastUpload.map { "Last upload \(Words.moment($0))" }
        if bridge.readingOwed, bridge.work == .idle { return "Odit hasn't read the last upload yet" }
        guard bridge.waiting?.texts.isEmpty == true, bridge.problem == nil else { return last }
        return ["No new texts", last].compactMap { $0 }.joined(separator: ". ")
    }

    private func account(_ user: Account.User) -> some View {
        let name = [user.name, user.email].compactMap { $0 }.first { !$0.isEmpty } ?? "Account"
        return Menu {
            if let email = user.email { Text(email) }
            Button("Sign out") { isSigningOut = true }
        } label: {
            HStack(spacing: 8) {
                Text(name.prefix(1).uppercased())
                    .font(.small)
                    .foregroundStyle(Theme.onPrimaryContainer)
                    .frame(width: 28, height: 28)
                    .background(Theme.primaryContainer, in: Theme.corner(8))
                Text(name).font(.body).lineLimit(1)
                Icon("caret.down", size: 12).foregroundStyle(Theme.inkSecondary)
            }
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(OditButton(kind: .plain))
        .menuIndicator(.hidden)
        .fixedSize()
    }
}

enum Export {
    @MainActor
    static func csv(_ bridge: Bridge) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "odit-transactions-\(Date.now.formatted(.iso8601.year().month().day())).csv"
        guard panel.runModal() == .OK, let file = panel.url else { return }
        do {
            try Data(CSV.text(bridge.transactions, categories: bridge.categories).utf8).write(to: file, options: .atomic)
        } catch {
            NSAlert(error: error).runModal()
        }
    }
}
