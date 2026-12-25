import BridgeCore
import SwiftUI

@main
struct OditBridgeApp: App {
    @State private var bridge = Setup.bridge()
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        Window("OditBridge", id: "main") {
            MainScreen(bridge: bridge, google: Setup.google)
                .task {
                    Setup.appearance()
                    #if DEBUG
                    if let id = Demo.window { id == "settings" ? openSettings() : openWindow(id: id) }
                    #endif
                    await bridge.start()
                }
                .onChange(of: phase) { _, now in
                    // Back from Full Disk Access, or after new texts came in.
                    if now == .active { Task { await bridge.look() } }
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 980, height: 760)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Check for new texts") { Task { await bridge.look() } }
                    .keyboardShortcut("l")
                    .disabled(bridge.isBusy)
                Button("Upload") { Task { await bridge.upload() } }
                    .keyboardShortcut("r")
                    .disabled(bridge.isBusy || !bridge.canUpload || bridge.waiting?.texts.isEmpty != false)
                Divider()
                Button("Export as CSV") { Export.csv(bridge) }
                    .disabled(bridge.transactions.isEmpty)
            }
            CommandGroup(replacing: .help) {
                Button("Getting started") { openWindow(id: "start") }
                Button("Log") { openWindow(id: "log") }
            }
        }

        Settings { SettingsScreen(bridge: bridge) }

        Window("Log", id: "log") { LogScreen(bridge: bridge) }
            .windowStyle(.hiddenTitleBar)
            .defaultSize(width: 620, height: 460)

        Window("Getting started", id: "start") { GettingStarted() }
            .windowStyle(.hiddenTitleBar)
            .windowResizability(.contentSize)
    }
}

/// The real Mac behind the app: its Messages, Keychain and preferences.
@MainActor
enum Setup {
    static let google = GoogleSignIn(clientId: info("OditGoogleClientID"), audience: info("OditGoogleAudience"))

    static func bridge() -> Bridge {
        #if DEBUG
        if Demo.isOn { return Demo.bridge() }
        #endif
        let defaults = UserDefaults.standard
        let secrets = Keychain(service: "com.robi.OditBridge")
        let device = DeviceID(defaults: defaults, secrets: secrets, oldSecrets: Keychain(service: "com.ayautomate.OditBridge"),
                              library: URL.libraryDirectory)
        let address = ServerAddress.saved(in: defaults, otherwise: ServerAddress(info("OditServer"))!)
        let account = Account(server: Server(address: address, transport: LiveTransport()), device: device,
                              secrets: secrets, defaults: defaults)
        return Bridge(account: account, chat: ChatDB(), defaults: defaults)
    }

    static func appearance() {
        #if DEBUG
        Demo.appearance()
        #endif
    }

    private static func info(_ key: String) -> String { Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "" }
}
