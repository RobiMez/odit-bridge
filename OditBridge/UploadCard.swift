import AppKit
import BridgeCore
import SwiftUI

/// The texts waiting to go up, to look over first, and how the upload goes.
/// Also where the app says it can't read Messages. Gone when there is
/// nothing to upload.
struct UploadCard: View {
    let bridge: Bridge
    @State private var showsAll = false
    @State private var open: Set<String> = []

    private static let few = 4

    var body: some View {
        switch bridge.work {
        case .sending(let sent, let total):
            card {
                Text("Uploading \(sent.formatted()) of \(total.formatted())").font(.heading).monospacedDigit()
                Bar(part: Double(sent) / Double(max(total, 1)))
            }
        case .reading:
            card {
                Text("Odit is reading your texts").font(.heading)
                Bar(part: nil)
            }
        case .idle, .looking:
            if bridge.problem == .noAccess {
                noAccess
            } else if bridge.problem == .noMessages {
                notice("tray.up", "No texts on this Mac yet",
                       "On your iPhone, open Settings, Messages, Text Message Forwarding, and turn on this Mac.")
            } else if let texts = bridge.waiting?.texts, !texts.isEmpty {
                waiting(texts)
            }
        }
    }

    private func card(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 16) { content() }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.card, in: Theme.corner())
    }

    // MARK: Waiting

    private func waiting(_ texts: [OutgoingText]) -> some View {
        // Newest first to read; they go up oldest first.
        let shown = Array(showsAll ? texts.reversed() : texts.suffix(texts.count <= Self.few + 1 ? texts.count : Self.few).reversed())
        return card {
            HStack(alignment: .center, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(Words.count(texts.count, "new text", "new texts")).font(.heading)
                    Text(from(texts)).font(.small).foregroundStyle(Theme.inkSecondary)
                }
                Spacer(minLength: 0)
                if bridge.canUpload {
                    Button { Task { await bridge.upload() } } label: {
                        HStack(spacing: 8) {
                            Icon("tray.up")
                            Text(bridge.problem == nil ? "Upload" : "Try again")
                        }
                    }
                    .buttonStyle(OditButton())
                    .disabled(bridge.isBusy)
                } else {
                    Text(bridge.account.user == nil ? "Sign in to upload" : "Linked to another account")
                        .font(.body).foregroundStyle(Theme.inkSecondary)
                }
            }
            if let words = trouble {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Icon("warning", size: 14).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 2 }
                    Text(words).font(.small)
                }
                .foregroundStyle(Theme.inkSecondary)
            }
            LazyVStack(spacing: 0) {
                ForEach(shown) { text in
                    row(text)
                    if text.id != shown.last?.id { Theme.divider.frame(height: 1).padding(.leading, 40) }
                }
            }
            if texts.count > shown.count || showsAll {
                Button(showsAll ? "Show fewer" : "Show all \(texts.count.formatted())") { showsAll.toggle() }
                    .buttonStyle(OditButton(kind: .tonal))
            }
        }
    }

    /// "From CBE, telebirr and 2 more"
    private func from(_ texts: [OutgoingText]) -> String {
        let counts = Dictionary(grouping: texts) { bridge.senders.name(for: $0.address) ?? $0.address }.mapValues(\.count)
        let names = counts.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map(\.key)
        guard names.count > 3 else { return "From " + names.formatted(.list(type: .and).locale(Locale(identifier: "en_US"))) }
        return "From \(names[0]), \(names[1]) and \(names.count - 2) more"
    }

    private func row(_ text: OutgoingText) -> some View {
        let isOpen = open.contains(text.id)
        let name = bridge.senders.name(for: text.address) ?? text.address
        return Button {
            if isOpen { open.remove(text.id) } else { open.insert(text.id) }
        } label: {
            HStack(alignment: isOpen ? .top : .center, spacing: 12) {
                ProviderMark(provider: bridge.senders.provider(for: text.address), name: name, size: 28)
                Text(name).font(.body).lineLimit(1).frame(width: 116, alignment: .leading)
                Text(isOpen ? text.body : text.body.split(whereSeparator: \.isWhitespace).joined(separator: " "))
                    .font(.body)
                    .foregroundStyle(Theme.inkSecondary)
                    .lineLimit(isOpen ? nil : 1)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(Words.moment(text.sentAt).capitalizedFirst)
                    .font(.small).foregroundStyle(Theme.inkTertiary).lineLimit(1).fixedSize()
            }
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(isOpen ? "Open" : "Closed")
    }

    // MARK: What stops it

    private var trouble: String? {
        switch bridge.problem {
        case nil, .noAccess, .noMessages: nil
        case .needsSignIn: "Sign in first, then upload."
        case .anotherAccount:
            "This Mac is linked to another account. Sign in with that one, or remove this Mac from it on odit.et."
        case .offline: "No connection. These texts haven't uploaded."
        case .serverTrouble: "Odit's server is having trouble. These texts haven't uploaded."
        case .other(let why): why
        }
    }

    private var noAccess: some View {
        notice("lock", "OditBridge can't read Messages yet",
               "Turn on OditBridge under Full Disk Access, then open it again.") {
            Button("Open Full Disk Access") {
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
            }
            .buttonStyle(OditButton())
        }
    }

    private func notice(_ icon: String, _ title: String, _ words: String,
                        @ViewBuilder action: () -> some View = { EmptyView() }) -> some View {
        card {
            HStack(alignment: .center, spacing: 16) {
                Icon(icon, size: 28).foregroundStyle(Theme.inkSecondary)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.heading)
                    Text(words).font(.body).foregroundStyle(Theme.inkSecondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                action()
            }
        }
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

/// How far along; without a part, that something is going on.
private struct Bar: View {
    let part: Double?
    @State private var isOver = false
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        GeometryReader { space in
            let width = space.size.width
            Theme.corner(3).fill(Theme.primary)
                .frame(width: part.map { width * $0 } ?? width * 0.3)
                .offset(x: part != nil || still ? 0 : isOver ? width * 0.7 : 0)
                .animation(.easeInOut(duration: 0.3), value: part)
        }
        .frame(height: 6)
        .background(Theme.cardHigh, in: Theme.corner(3))
        .clipShape(Theme.corner(3))
        .onAppear {
            guard part == nil, !still else { return }
            withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) { isOver = true }
        }
        .accessibilityHidden(true)
    }
}
