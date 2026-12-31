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
        Section {
            VStack(alignment: .leading, spacing: 14) {
                Label("Save your recovery key", systemImage: "key.horizontal.fill").font(.title3.weight(.semibold))
                Text("This is the only way back in if you forget your password. Nobody can reset it for you, because nobody else can read your data. Pontil won't show it again.")
                    .fixedSize(horizontal: false, vertical: true)
                Text(key).font(.system(.title3, design: .monospaced)).textSelection(.enabled).padding(14).frame(maxWidth: .infinity)
                    .background(.primary.opacity(0.06), in: .rect(cornerRadius: 12))
                HStack {
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(key, forType: .string)
                        isSaved = true
                    }
                    Button("Save as File…") {
                        let panel = NSSavePanel()
                        panel.nameFieldStringValue = "Pontil recovery key.txt"
                        if panel.runModal() == .OK, let url = panel.url, (try? "Pontil recovery key\n\n\(key)\n".write(to: url, atomically: true, encoding: .utf8)) != nil { isSaved = true }
                    }
                    Spacer()
                    Button("Done", action: done).buttonStyle(.borderedProminent).disabled(!isSaved)
                }
            }
            .padding(.vertical, 6)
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
        Section {
            Explained2("The same browser on every Mac", "Spaces, pins, bookmarks, history, open tabs, passwords, extensions and settings. Everything is encrypted on your Mac before it leaves, so the server can't read any of it.")
            Picker("Mode", selection: $mode) { ForEach(Mode.allCases, id: \.self) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented).labelsHidden()
        }
        Section {
            TextField("Username", text: $username).textContentType(.username)
            if mode == .recover { TextField("Recovery key", text: $recoveryKey) }
            SecureField(mode == .recover ? "New password" : "Password", text: $password).textContentType(mode == .signIn ? .password : .newPassword)
            if mode != .signIn { SecureField("Repeat password", text: $repeated) }
            DisclosureGroup("Server") {
                TextField("Address", text: $server)
                if mode == .create { TextField("Invite code", text: $invite, prompt: Text("Only if the server asks for one")) }
                if server != Links.syncServer.absoluteString { Button("Use the Pontil Server") { server = Links.syncServer.absoluteString } }
            }
            HStack {
                Button(mode == .recover ? "Set New Password" : mode.rawValue, action: run).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(isWorking || hint != nil)
                if isWorking { ProgressView().controlSize(.small) }
                if let text = problem ?? (username.isEmpty && password.isEmpty ? nil : hint) { Text(text).font(.callout).foregroundStyle(problem == nil ? Color.secondary : .red).fixedSize(horizontal: false, vertical: true) }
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
        Section {
            LabeledContent {
                HStack {
                    if sync.phase == .syncing { ProgressView().controlSize(.small) }
                    Button("Sync Now") { Task { await sync.syncNow() } }.disabled(sync.phase == .syncing)
                }
            } label: {
                HStack(spacing: 12) {
                    Text(account.username.prefix(1).uppercased()).font(.title2.weight(.semibold)).foregroundStyle(.white).frame(width: 40, height: 40).background(.tint, in: .circle)
                    Explained2(account.username, status)
                }
            }
        }
        Section("What syncs") {
            ForEach([("Spaces and pins", "circle.hexagongrid"), ("Bookmarks", "bookmark"), ("History", "clock"), ("Open tabs", "square.on.square"), ("Passwords", "key"), ("Extensions", "puzzlepiece.extension"), ("Settings and shortcuts", "gearshape")], id: \.0) { name, symbol in
                Label(name, systemImage: symbol)
            }
        }
        Section {
            Button("Change Password…") { dialog = .change }
            Button("Sign Out of This Mac") { Task { await sync.signOut() } }
            Button("Delete Account…", role: .destructive) { dialog = .delete }
        } footer: { Text("Signing out keeps everything on this Mac. Server: \(account.server.host() ?? "")").foregroundStyle(.secondary) }
        .sheet(item: $dialog) { which in
            VStack(alignment: .leading, spacing: 14) {
                Text(which == .change ? "Change password" : "Delete your account?").font(.title3.weight(.semibold))
                Text(which == .change ? "Your other Macs are signed out and need the new password. Your recovery key stays the same." : "This erases your data from the server for good. What's on your Macs stays. Enter your password to confirm.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                SecureField(which == .change ? "New password" : "Password", text: $password).textFieldStyle(.roundedBorder)
                if let problem { Text(problem).foregroundStyle(.red).font(.callout) }
                HStack {
                    if isWorking { ProgressView().controlSize(.small) }
                    Spacer()
                    Button("Cancel", role: .cancel) { close() }.keyboardShortcut(.cancelAction)
                    Button(which == .change ? "Change Password" : "Delete Account", role: which == .delete ? .destructive : nil) { run(which) }
                        .keyboardShortcut(.defaultAction).disabled(isWorking || password.count < (which == .change ? 10 : 1))
                }
            }
            .padding(22).frame(width: 400)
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

private struct Explained2: View {
    let title: String
    let detail: String
    init(_ title: String, _ detail: String) {
        self.title = title
        self.detail = detail
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).fontWeight(.medium)
            Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}
