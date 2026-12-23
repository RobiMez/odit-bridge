import AppKit
import AuthenticationServices
import BridgeCore
import SwiftUI

/// In the list's place until someone signs in.
struct SignInPanel: View {
    let bridge: Bridge
    let google: GoogleSignIn

    @State private var usesEmail = false
    @State private var email = ""
    @State private var password = ""
    @State private var isBusy = false
    @State private var trouble: String?
    @FocusState private var focus: Field?

    private enum Field { case email, password }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 4) {
                Text(bridge.account.expired ? "Sign in again to see your transactions" : "Sign in to see your transactions")
                    .font(.heading)
                Text("Use the account you have on your phone or on odit.et.")
                    .font(.body).foregroundStyle(Theme.inkSecondary)
            }
            if usesEmail { form } else {
                HStack(spacing: 8) {
                    Button("Continue with Google") {
                        signIn { try await bridge.signIn(google: google, window: SignInBrowser.shared) }
                    }
                    .buttonStyle(OditButton())
                    Button("Sign in with email") {
                        usesEmail = true
                        trouble = nil
                        focus = .email
                    }
                    .buttonStyle(OditButton(kind: .plain))
                }
            }
            if let trouble { Text(trouble).font(.small).foregroundStyle(Theme.inkSecondary) }
        }
        .disabled(isBusy)
        .padding(.top, 8)
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 12) {
            field("Email") {
                TextField("", text: $email).textContentType(.username).focused($focus, equals: .email)
                    .onSubmit { focus = .password }
            }
            field("Password") {
                SecureField("", text: $password).textContentType(.password).focused($focus, equals: .password)
                    .onSubmit(submit)
            }
            HStack(spacing: 8) {
                Button("Sign in", action: submit).buttonStyle(OditButton()).disabled(email.isEmpty || password.isEmpty)
                Button("Back") {
                    usesEmail = false
                    password = ""
                    trouble = nil
                }
                .buttonStyle(OditButton(kind: .plain))
            }
            .padding(.top, 4)
        }
    }

    private func field(_ label: String, @ViewBuilder _ input: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.small).foregroundStyle(Theme.inkSecondary)
            input()
                .textFieldStyle(.plain)
                .font(.body)
                .labelsHidden()
                .accessibilityLabel(label)
                .padding(.horizontal, 12)
                .frame(width: 300, height: 38)
                .background(Theme.card, in: Theme.corner(10))
        }
    }

    private func submit() {
        guard !email.isEmpty, !password.isEmpty else { return }
        signIn {
            defer { password = "" }
            try await bridge.signIn(email: email.trimmingCharacters(in: .whitespaces), password: password)
        }
    }

    private func signIn(_ call: @escaping () async throws -> Void) {
        isBusy = true
        trouble = nil
        Task {
            defer { isBusy = false }
            do {
                try await call()
            } catch SignInError.closed {
                // They closed the window themselves.
            } catch {
                trouble = switch error as? Problem {
                case .needsSignIn: usesEmail ? "That email and password don't match." : "Odit didn't accept that Google account."
                case .offline: "No connection."
                case .other(let why): why
                default: "Odit's server is having trouble. Try again in a minute."
                }
            }
        }
    }
}

/// macOS's own sign-in window, which shares Safari's cookies: a Google
/// account already signed in there takes one click.
@MainActor
final class SignInBrowser: NSObject, SignInWindow, ASWebAuthenticationPresentationContextProviding {
    static let shared = SignInBrowser()
    private var session: ASWebAuthenticationSession?

    func open(_ url: URL, returningTo scheme: String) async throws -> URL {
        defer { session = nil }
        return try await withCheckedThrowingContinuation { waiting in
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: scheme) { back, error in
                if let back {
                    waiting.resume(returning: back)
                } else if (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin {
                    waiting.resume(throwing: SignInError.closed)
                } else {
                    waiting.resume(throwing: SignInError.google(error?.localizedDescription ?? "The sign-in window didn't open"))
                }
            }
            session.presentationContextProvider = self
            self.session = session
            // A start that fails calls the handler too, so nothing waits forever.
            session.start()
        }
    }

    nonisolated func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated { NSApp.keyWindow ?? NSApp.windows.first ?? ASPresentationAnchor() }
    }
}
