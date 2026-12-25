import AppKit
import BridgeCore
import SwiftUI

/// What's rarely needed: which account and Mac this is, where the server is,
/// and checking every text again.
struct SettingsScreen: View {
    let bridge: Bridge

    @State private var newId = ""
    @State private var isChangingId = false
    @State private var idTrouble: String?
    @State private var isChangingAddress = false
    @State private var address = ""
    @State private var addressTrouble: String?
    @State private var isStartingOver = false
    @State private var isSigningOut = false
    @State private var copied = false
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 28) {
            if let user = bridge.account.user {
                part("Account") {
                    HStack(spacing: 16) {
                        Text([user.email, user.name].compactMap { $0 }.first { !$0.isEmpty } ?? "Signed in").font(.body).lineLimit(1)
                        Spacer(minLength: 0)
                        Button("Sign out") { isSigningOut = true }.buttonStyle(OditButton(kind: .tonal)).disabled(bridge.isBusy)
                    }
                }
            }
            part("Device ID") { deviceId }
            part("Server") { server }
            part("Texts") {
                HStack(spacing: 16) {
                    Text("Odit skips the ones it already has.").font(.body).foregroundStyle(Theme.inkSecondary)
                    Spacer(minLength: 0)
                    Button("Check every text again") { isStartingOver = true }
                        .buttonStyle(OditButton(kind: .tonal)).disabled(bridge.isBusy)
                }
            }
            HStack(spacing: 8) {
                Button("Getting started") { openWindow(id: "start") }.buttonStyle(OditButton(kind: .tonal))
                Button("Log") { openWindow(id: "log") }.buttonStyle(OditButton(kind: .tonal))
            }
        }
        .padding(28)
        .frame(width: 540, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .foregroundStyle(Theme.ink)
        .background(Theme.background)
        .alert("Check every text again?", isPresented: $isStartingOver) {
            Button("Check again") { Task { await bridge.startOver() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Every bank text on this Mac shows up as new, for you to upload again.")
        }
        .signOutAlert(bridge, isPresented: $isSigningOut)
    }

    private func part(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.heading).accessibilityAddTraits(.isHeader)
            content()
        }
    }

    // MARK: Device ID

    @ViewBuilder private var deviceId: some View {
        if isChangingId {
            VStack(alignment: .leading, spacing: 10) {
                TextField("Device ID", text: $newId, prompt: Text("The ID this Mac had before")).fieldBox(mono: true)
                    .onSubmit(changeId)
                Text(idTrouble ?? "For getting back a Mac you had linked already. Every text is checked again.")
                    .font(.small).foregroundStyle(Theme.inkSecondary)
                HStack(spacing: 8) {
                    Button("Change", action: changeId).buttonStyle(OditButton())
                        .disabled(newId.trimmingCharacters(in: .whitespaces).isEmpty || bridge.isBusy)
                    Button("Cancel") {
                        isChangingId = false
                        idTrouble = nil
                        newId = ""
                    }
                    .buttonStyle(OditButton(kind: .plain))
                }
            }
        } else {
            HStack(spacing: 8) {
                Text(bridge.account.deviceId).font(.system(size: 13, design: .monospaced))
                    .foregroundStyle(Theme.inkSecondary).textSelection(.enabled).lineLimit(1)
                Spacer(minLength: 0)
                Button { copy() } label: { Icon(copied ? "check" : "copy.plain") }
                    .buttonStyle(OditButton(kind: .plain)).help("Copy").accessibilityLabel("Copy the device ID")
                Button("Change") { isChangingId = true }.buttonStyle(OditButton(kind: .tonal))
            }
        }
    }

    private func copy() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(bridge.account.deviceId, forType: .string)
        copied = true
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            copied = false
        }
    }

    private func changeId() {
        Task {
            if await bridge.use(deviceId: newId) {
                isChangingId = false
                idTrouble = nil
                newId = ""
            } else {
                idTrouble = "That isn't a device ID. It has 32 letters and digits, with dashes between them."
            }
        }
    }

    // MARK: Server

    private var server: some View {
        let now = bridge.account.server.address.text
        return VStack(alignment: .leading, spacing: 10) {
            if isChangingAddress {
                TextField("Server address", text: $address).fieldBox().onSubmit(changeAddress)
                if let words = addressTrouble
                    ?? (bridge.account.user == nil ? nil : "Another server doesn't know this sign-in, so you'd sign in again.") {
                    Text(words).font(.small).foregroundStyle(Theme.inkSecondary)
                }
                HStack(spacing: 8) {
                    Button("Change", action: changeAddress).buttonStyle(OditButton())
                        .disabled(address.trimmingCharacters(in: .whitespaces) == now || bridge.isBusy)
                    Button("Cancel") {
                        isChangingAddress = false
                        addressTrouble = nil
                    }
                    .buttonStyle(OditButton(kind: .plain))
                }
            } else {
                HStack(spacing: 8) {
                    Text(now).font(.body).foregroundStyle(Theme.inkSecondary).textSelection(.enabled).lineLimit(1)
                    Spacer(minLength: 0)
                    Button("Change") {
                        address = now
                        isChangingAddress = true
                    }
                    .buttonStyle(OditButton(kind: .tonal))
                }
            }
        }
    }

    private func changeAddress() {
        guard let new = ServerAddress(address) else {
            addressTrouble = "That isn't an address Odit can use. It starts with https."
            return
        }
        addressTrouble = nil
        bridge.use(address: new)
        isChangingAddress = false
    }
}

extension View {
    func signOutAlert(_ bridge: Bridge, isPresented: Binding<Bool>) -> some View {
        alert("Sign out?", isPresented: isPresented) {
            Button("Sign out", role: .destructive) { Task { await bridge.signOut() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("New texts won't upload from this Mac until someone signs in again.")
        }
    }
}

/// What the app did, to look at or send along with a problem.
struct LogScreen: View {
    let bridge: Bridge

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Log").font(.title).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Copy") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(bridge.log.map(Self.line).joined(separator: "\n"), forType: .string)
                }
                .buttonStyle(OditButton(kind: .tonal))
                .disabled(bridge.log.isEmpty)
            }
            .padding(.horizontal, 24)
            .padding(.top, 36)
            .padding(.bottom, 12)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(bridge.log) { entry in
                        HStack(alignment: .firstTextBaseline, spacing: 12) {
                            Text(entry.date.formatted(.dateTime.hour().minute().second()))
                                .monospacedDigit().foregroundStyle(Theme.inkTertiary).frame(width: 92, alignment: .leading)
                            if entry.level != .info {
                                Icon("warning", size: 14).foregroundStyle(entry.level == .error ? Theme.outBadge : Theme.inkSecondary)
                                    .alignmentGuide(.firstTextBaseline) { $0[.bottom] - 2 }
                            }
                            Text(entry.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        }
                        .font(.small)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
            }
        }
        .foregroundStyle(Theme.ink)
        .background(Theme.background)
        .frame(minWidth: 480, minHeight: 320)
    }

    private static func line(_ entry: LogEntry) -> String {
        let level = switch entry.level {
        case .info: ""
        case .warning: "warning: "
        case .error: "error: "
        }
        return "\(entry.date.formatted(.iso8601)) \(level)\(entry.text)"
    }
}

/// The three things that have to be on before a text can go up.
struct GettingStarted: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Text("Getting started").font(.title).accessibilityAddTraits(.isHeader)
            step(1, "Send your texts to this Mac",
                 "On your iPhone, open Settings, Messages, Text Message Forwarding, and turn on this Mac. With Advanced Data Protection on, older texts may not reach it.")
            step(2, "Let OditBridge read Messages", "Turn on OditBridge under Full Disk Access, then open it again.") {
                Button("Open Full Disk Access") { FullDiskAccess.open() }.buttonStyle(OditButton(kind: .tonal))
            }
            step(3, "Sign in", "Use the account you have on your phone or on odit.et, so the texts land beside the rest.")
            step(4, "Upload", "Look over the new texts first. None of them goes up before you choose Upload.")
        }
        .padding(.horizontal, 28)
        .padding(.top, 44)
        .padding(.bottom, 32)
        .frame(width: 520, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .foregroundStyle(Theme.ink)
        .background(Theme.background)
    }

    private func step(_ number: Int, _ title: String, _ words: String,
                      @ViewBuilder action: () -> some View = { EmptyView() }) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Text(number.formatted())
                .font(.body).foregroundStyle(Theme.onPrimaryContainer)
                .frame(width: 28, height: 28)
                .background(Theme.primaryContainer, in: Theme.corner(8))
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.heading)
                Text(words).font(.body).foregroundStyle(Theme.inkSecondary).fixedSize(horizontal: false, vertical: true)
                action().padding(.top, 4)
            }
            .padding(.top, 3)
        }
    }
}

enum FullDiskAccess {
    static func open() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
    }
}
