import PontilCore
import SwiftUI

struct AccountSettings: View {
    @Environment(Browser.self) private var browser
    @State private var newRecoveryKey: String?

    var body: some View {
        let sync = browser.sync
        if let newRecoveryKey {
            RecoveryKeyCard(key: newRecoveryKey) { self.newRecoveryKey = nil }
        } else if let account = sync.account {
            SignedIn(account: account)
        } else {
            SignIn { newRecoveryKey = $0 }
        }
    }
}

/// Shown once, right after an account is made.
private struct RecoveryKeyCard: View {
    let key: String
    let done: () -> Void
    @State private var isSaved = false

    var body: some View {
        Groups {
            Section {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: Theme.inset) {
                        ColorTile(symbol: "key", color: Palette.amber)
                        Text("Save your recovery key").font(Theme.heading)
                    }
                    Text("This is the only way back in if you forget your password. Nobody can reset it for you, because nobody else can read your data. Pontil won't show it again.")
                        .fixedSize(horizontal: false, vertical: true)
                    Text(key).font(.system(size: 13, weight: .medium, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity).frame(height: 48)
                        .background(.primary.opacity(Theme.rest), in: .rect(cornerRadius: Theme.controlRadius))
                    HStack(spacing: Theme.margin) {
                        Button("Copy") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(key, forType: .string)
                            isSaved = true
                        }
                        .buttonStyle(.standard)
                        Button("Save as File…") {
                            let panel = NSSavePanel()
                            panel.nameFieldStringValue = "Pontil recovery key.txt"
                            if panel.runModal() == .OK, let url = panel.url, (try? "Pontil recovery key\n\n\(key)\n".write(to: url, atomically: true, encoding: .utf8)) != nil { isSaved = true }
                        }
                        .buttonStyle(.standard)
                        Spacer()
                        Button("Done", action: done).buttonStyle(.main).disabled(!isSaved)
                    }
                }
                .padding(.vertical, 6)
            }
        }
    }
}

private struct SignIn: View {
    let created: (String) -> Void
    @Environment(Browser.self) private var browser
    @State private var mode = Mode.create
    @State private var username = ""
    @State private var password = ""
    @State private var repeated = ""
    @State private var recoveryKey = ""
    @State private var server = Links.syncServer.absoluteString
    @State private var invite = ""
    @State private var problem: String?
    @State private var isWorking = false

    private enum Mode: String, CaseIterable { case create = "Create Account", signIn = "Sign In", recover = "Forgot Password" }

    var body: some View {
        Groups {
            Section {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Sync Spaces, pins, bookmarks, history, tabs, passwords, extensions and settings. Everything is encrypted on your Mac before it leaves, so the server can't read any of it.")
                        .fixedSize(horizontal: false, vertical: true)
                    Segments("Mode", $mode, Mode.allCases) { $0.rawValue }
                }
                .padding(.vertical, 6)
                SettingRow("Username") { TextField("Username", text: $username).textContentType(.username).field().frame(width: 256) }
                if mode == .recover { SettingRow("Recovery key") { TextField("Recovery key", text: $recoveryKey).field().frame(width: 256) } }
                SettingRow(mode == .recover ? "New password" : "Password") { SecureField("Password", text: $password).textContentType(mode == .signIn ? .password : .newPassword).field().frame(width: 256) }
                if mode != .signIn { SettingRow("Repeat password") { SecureField("Repeat password", text: $repeated).field().frame(width: 256) } }
                HStack(spacing: Theme.margin) {
                    if let text = problem ?? (username.isEmpty && password.isEmpty ? nil : hint) {
                        Text(text).font(Theme.small).foregroundStyle(problem == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(Careful())).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 16)
                    if isWorking { ProgressView().controlSize(.small) }
                    Button(mode == .recover ? "Set New Password" : mode.rawValue, action: run).buttonStyle(.main).keyboardShortcut(.defaultAction).disabled(isWorking || hint != nil)
                }
            }
            Section("Server") {
                SettingRow("Address") { TextField("Address", text: $server).field().frame(width: 256) }
                if mode == .create { SettingRow("Invite code", "Only if the server asks for one") { TextField("Invite code", text: $invite).field().frame(width: 256) } }
                if server != Links.syncServer.absoluteString { SettingRow("Use the Pontil server") { Button("Use It") { server = Links.syncServer.absoluteString }.buttonStyle(.standard) } }
            }
        }
        .onChange(of: mode) { problem = nil }
    }

    private var hint: String? {
        if !Account.isValid(username: username) { return "Use 3 to 32 letters, numbers, dots, dashes or underscores." }
        if password.count < (mode == .signIn ? 1 : 10) { return mode == .signIn ? "Enter your password." : "Use at least 10 characters. A few random words work well." }
        if mode != .signIn, password != repeated { return "The passwords don't match yet." }
        if mode == .recover, recoveryKey.isEmpty { return "Enter your recovery key." }
        return nil
    }

    private func run() {
        guard let address = URL(string: server.trimmingCharacters(in: .whitespaces)), address.host() != nil else { return problem = "That server address doesn't work." }
        problem = nil
        isWorking = true
        Task {
            do {
                switch mode {
                case .create: created(try await browser.sync.create(username: username, password: password, server: address, invite: invite.isEmpty ? nil : invite))
                case .signIn: try await browser.sync.signIn(username: username, password: password, server: address)
                case .recover: try await browser.sync.recover(username: username, recoveryKey: recoveryKey, newPassword: password, server: address)
                }
            } catch {
                problem = SyncService.describe(error)
            }
            isWorking = false
        }
    }
}

private struct SignedIn: View {
    let account: Account
    @Environment(Browser.self) private var browser
    @State private var dialog: Dialog?
    @State private var password = ""
    @State private var problem: String?
    @State private var isWorking = false

    private enum Dialog: String, Identifiable {
        case change, delete
        var id: Self { self }
    }

    var body: some View {
        let sync = browser.sync
        Groups {
            Section {
                HStack(spacing: Theme.inset) {
                    Text(account.username.prefix(1).uppercased()).font(Theme.heading).foregroundStyle(.white).frame(width: 32, height: 32).background(.tint, in: .circle)
                    SettingRow(account.username, status) {
                        if sync.phase == .syncing { ProgressView().controlSize(.small) }
                        Button("Sync Now") { Task { await sync.syncNow() } }.buttonStyle(.standard).disabled(sync.phase == .syncing)
                    }
                }
            }
            Section("What syncs") {
                ForEach([("Spaces and pins", "square.grid.2x2", Palette.rose), ("Bookmarks", "bookmark", Palette.orange), ("History", "clock", Palette.teal), ("Open tabs", "square.on.square", Palette.blue), ("Passwords", "key", Palette.amber), ("Extensions", "puzzlepiece.extension", Palette.purple), ("Settings and shortcuts", "gearshape", Palette.gray)], id: \.0) { name, symbol, color in
                    HStack(spacing: Theme.inset) {
                        ColorTile(symbol: symbol, color: color)
                        Text(name).fontWeight(.medium)
                    }
                }
            }
            Section {
                SettingRow("Password", "Your other Macs will need the new one") { Button("Change…") { dialog = .change }.buttonStyle(.standard) }
                SettingRow("Sign out", "Everything stays on this Mac") { Button("Sign Out") { Task { await sync.signOut() } }.buttonStyle(.standard) }
                SettingRow("Delete account", "Erases your data from the server for good") { Button("Delete…") { dialog = .delete }.buttonStyle(.careful) }
            } header: { Text("Account") } footer: { Text("Server: \(account.server.host() ?? "")") }
        }
        .sheet(item: $dialog) { which in
            VStack(alignment: .leading, spacing: 16) {
                Text(which == .change ? "Change password" : "Delete your account?").font(Theme.title)
                Text(which == .change ? "Your other Macs are signed out and need the new password. Your recovery key stays the same." : "This erases your data from the server for good. What's on your Macs stays. Enter your password to confirm.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                SecureField(which == .change ? "New password" : "Password", text: $password).field()
                if let problem { Text(problem).font(Theme.small).foregroundStyle(Careful()) }
                HStack(spacing: Theme.margin) {
                    if isWorking { ProgressView().controlSize(.small) }
                    Spacer()
                    Button("Cancel", role: .cancel) { close() }.buttonStyle(.standard).keyboardShortcut(.cancelAction)
                    Button(which == .change ? "Change Password" : "Delete Account") { run(which) }
                        .buttonStyle(which == .change ? .main : .careful).keyboardShortcut(.defaultAction).disabled(isWorking || password.count < (which == .change ? 10 : 1))
                }
            }
            .padding(24).frame(width: 400).tint(browser.accent)
        }
    }

    private var status: String {
        switch browser.sync.phase {
        case .syncing: "Syncing…"
        case .idle: browser.sync.lastSync.map { "Up to date, synced \($0.formatted(.relative(presentation: .named)))" } ?? "Ready"
        case .offline: "Offline. Changes sync when you're back."
        case .signedOutElsewhere: "The password was changed on another Mac. Sign out, then sign in again."
        case .failed(let reason): reason
        }
    }

    private func close() {
        dialog = nil
        password = ""
        problem = nil
    }

    private func run(_ which: Dialog) {
        isWorking = true
        problem = nil
        Task {
            do {
                if which == .change { try await browser.sync.changePassword(to: password) } else { try await browser.sync.deleteAccount(password: password) }
                close()
            } catch {
                problem = SyncService.describe(error)
            }
            isWorking = false
        }
    }
}
