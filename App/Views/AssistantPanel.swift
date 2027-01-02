import AppKit
import PontilCore
import SwiftUI
import UniformTypeIdentifiers

/// The conversation with the assistant, and the field to write in with the menu of models.
struct AssistantPanel: View {
    static let width: CGFloat = 352
    let window: WindowModel
    let tab: Tab?
    @State private var position = ScrollPosition(edge: .bottom)
    private var hub: ModelHub { ModelHub.shared }

    private static let ideas = [
        "Group my tabs by topic", "What's in the news today?", "Compare the three best-rated desk lamps and make a table", "Ask my team on Teams when they're free, then email everyone a summary",
    ]

    /// A message, or the steps between two messages.
    private struct Row: Identifiable {
        let id: UUID
        var message: Assistant.Message?
        var steps: [Assistant.Message] = []
    }

    private var rows: [Row] {
        window.assistant.messages.reduce(into: []) { rows, message in
            if message.role != .step { return rows.append(Row(id: message.id, message: message)) }
            if let last = rows.indices.last, rows[last].message == nil { rows[last].steps.append(message) } else { rows.append(Row(id: message.id, steps: [message])) }
        }
    }

    var body: some View {
        let assistant = window.assistant, isBusy = assistant.isAnswering && assistant.question == nil
        VStack(spacing: 12) {
            HStack(spacing: Theme.inset) {
                ColorTile(symbol: "sparkles", color: Palette.indigo)
                Text("Assistant").font(Theme.heading)
                Spacer()
                HStack(spacing: 0) {
                    if !assistant.messages.isEmpty { Button("Start Over", systemImage: "arrow.counterclockwise") { assistant.reset() }.help("Start over") }
                    Button("Close", systemImage: "xmark") { window.toggleAssistant() }.help("Close")
                }
                .buttonStyle(QuietButtonStyle())
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if assistant.messages.isEmpty { welcome }
                    let rows = rows
                    ForEach(rows) { row in
                        if let message = row.message {
                            MessageView(window: window, message: message)
                        } else {
                            StepList(steps: row.steps, isCurrent: isBusy && row.id == rows.last?.id)
                        }
                    }
                    if let request = assistant.loginRequest {
                        LoginCard(request: request) { assistant.give($0) }.id(request.id)
                    } else if let approval = assistant.approval {
                        ApprovalCard(approval: approval) { assistant.decide($0) }.id(approval.id)
                    } else if isBusy, assistant.messages.last?.role != .model || assistant.messages.last?.text.isEmpty == true {
                        HStack(spacing: Theme.inset) {
                            ProgressView().controlSize(.small).frame(width: Theme.icon)
                            Text("Thinking…").foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollPosition($position).scrollIndicators(.never)
            // The newest words, and above all a question with its buttons, are never cut off.
            .onChange(of: assistant.messages) { position.scrollTo(edge: .bottom) }
            .onChange(of: assistant.approval?.id) { position.scrollTo(edge: .bottom) }
            .onChange(of: assistant.loginRequest?.id) { position.scrollTo(edge: .bottom) }
            if !assistant.isAnswering, let problem = hub.problem { ProblemCard(window: window, text: problem) }
            Composer(window: window, isBusy: isBusy)
        }
        .padding(16).frame(width: Self.width).frame(maxHeight: .infinity)
        .floating()
        .environment(\.openURL, OpenURLAction { url in
            window.open(url, in: .newTab)
            return .handled
        })
        .task { if hub.choice.source != .apple { await hub.look() } }
    }

    @ViewBuilder private var welcome: some View {
        Text(hub.choice.source == .apple
            ? "Ask me anything, or tell me what to do in the browser. I run on your Mac with Apple's model, which is best at short jobs. For long ones, choose a larger model below."
            : "Ask me anything, or tell me what to do: on websites, with your tabs and Spaces, or in Pontil's settings. I ask before I send, buy or delete anything.")
            .foregroundStyle(.secondary)
        VStack(spacing: 4) {
            if tab?.url?.isWeb == true { idea("Summarize this page") }
            ForEach(Self.ideas, id: \.self) { idea($0) }
        }
    }

    private func idea(_ words: String) -> some View {
        Button { window.assistant.take(words, in: window) } label: {
            Text(words).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Theme.inset).padding(.vertical, 8)
        }
        .buttonStyle(RowButtonStyle(rest: Theme.rest)).disabled(hub.problem != nil)
    }
}

// MARK: Writing

/// Where the person writes, adds files, and chooses who answers.
private struct Composer: View {
    let window: WindowModel
    let isBusy: Bool
    @State private var text = ""
    @FocusState private var isFocused: Bool

    private var isReady: Bool { !text.allSatisfy(\.isWhitespace) && !isBusy && (window.assistant.question != nil || ModelHub.shared.problem == nil) }

    var body: some View {
        let assistant = window.assistant
        VStack(alignment: .leading, spacing: 4) {
            if let files = assistant.toolbox?.files, !files.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 4) { ForEach(files, id: \.url) { file in chip(file) } }
                }
                .scrollIndicators(.never).padding(.horizontal, 4).padding(.top, 4)
            }
            TextField(assistant.question == nil ? "Ask, or say what to do" : "Your answer", text: $text, axis: .vertical)
                .textFieldStyle(.plain).lineLimit(1...8).focused($isFocused).onSubmit(send)
                .padding(.horizontal, Theme.inset).padding(.top, 8).padding(.bottom, 4)
            HStack(spacing: 0) {
                Button("Add Files", systemImage: "paperclip", action: pick).buttonStyle(QuietButtonStyle()).help("Add files that the assistant may upload")
                ModelMenu()
                Spacer(minLength: 8)
                if assistant.isAnswering {
                    Button { assistant.stop() } label: { round("stop.fill", isOn: true) }.buttonStyle(.plain).help("Stop").accessibilityLabel("Stop")
                }
                if !isBusy {
                    Button(action: send) { round("arrow.up", isOn: isReady) }.buttonStyle(.plain).disabled(!isReady).help("Send").accessibilityLabel("Send").padding(.leading, assistant.isAnswering ? 4 : 0)
                }
            }
            .padding(4)
        }
        .background(.primary.opacity(Theme.rest), in: .rect(cornerRadius: Theme.controlRadius + 4))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.controlRadius + 4).strokeBorder(isFocused ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary.opacity(Theme.pressed)), lineWidth: isFocused ? 1.5 : 1)
                .allowsHitTesting(false)
        }
        .onDrop(of: [.fileURL], isTargeted: nil) { items in
            for item in items { _ = item.loadObject(ofClass: URL.self) { url, _ in if let url { Task { @MainActor in assistant.tools().add([url]) } } } }
            return true
        }
        .onAppear { isFocused = true }
        .onChange(of: isBusy) { _, isBusy in if !isBusy { isFocused = true } }
    }

    private func round(_ symbol: String, isOn: Bool) -> some View {
        Image(systemName: symbol).font(.system(size: 12, weight: .bold)).foregroundStyle(isOn ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary)).frame(width: 28, height: 28)
            .background(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary.opacity(Theme.hover)), in: .circle).contentShape(.circle)
    }

    private func chip(_ file: Toolbox.File) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "doc").font(Theme.small)
            Text(file.name).font(Theme.small).lineLimit(1).truncationMode(.middle).frame(maxWidth: 140).fixedSize()
            Button("Remove", systemImage: "xmark") { window.assistant.removeFile(file.url) }.buttonStyle(QuietButtonStyle(size: 18)).help("Remove")
        }
        .padding(.leading, 8).padding(.trailing, 2).frame(height: 24).background(.primary.opacity(Theme.hover), in: .rect(cornerRadius: Theme.tileRadius))
    }

    private func pick() {
        guard let host = window.controller?.window else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        Task { if await panel.beginSheetModal(for: host) == .OK { window.assistant.addFiles(panel.urls) } }
    }

    private func send() {
        guard isReady else { return }
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        text = ""
        isFocused = true
        window.assistant.take(words, in: window)
    }
}

/// All models, sorted by who provides them.
struct ModelMenu: View {
    /// Settings show it as a button, the assistant as plain words.
    var isButton = false
    private var hub: ModelHub { ModelHub.shared }

    var body: some View {
        Menu {
            pick(.init(source: .apple), "Apple Models (On This Mac)")
            Menu("ChatGPT Login") {
                if hub.login.isSignedIn || !hub.chatGPTModels.isEmpty {
                    ForEach(hub.chatGPTModels) { model in pick(.init(source: .chatGPT, model: model.id, name: model.name), model.name) }
                } else {
                    Button("Sign In with ChatGPT…") { hub.signIn() }
                }
            }
            harness(hub.claude, .claude)
            harness(hub.codex, .codex)
            Menu("API Key") {
                ForEach(hub.connections) { connection in
                    Menu(connection.name) {
                        ForEach(connection.all.prefix(80)) { model in pick(.init(source: .key, model: model.id, name: model.name, connection: connection.id), model.name) }
                        if connection.all.isEmpty { Text("No models yet") }
                    }
                }
                if !hub.connections.isEmpty { Divider() }
                Button("Add a Key…") { SettingsWindow.show(.assistant) }
            }
            Divider()
            Button("Assistant Settings…") { SettingsWindow.show(.assistant) }
        } label: {
            HStack(spacing: 4) {
                Text(hub.choice.title).font(.system(size: isButton ? 13 : 12, weight: .medium)).lineLimit(1).truncationMode(.middle)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: isButton ? 9 : 8, weight: .semibold)).foregroundStyle(.secondary)
            }
            .foregroundStyle(isButton ? .primary : .secondary).padding(.horizontal, isButton ? 16 : 8).frame(height: isButton ? Theme.control : 28)
            .background(.primary.opacity(isButton ? Theme.rest : 0), in: .rect(cornerRadius: Theme.controlRadius)).contentShape(.rect)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize(horizontal: isButton, vertical: true)
        .help("Choose the model").accessibilityLabel("Model").accessibilityValue(hub.choice.title)
        .onPointer { if $0 { Task { await hub.look() } } }
    }

    private func pick(_ choice: ModelHub.Choice, _ name: String) -> some View {
        Toggle(name, isOn: Binding(get: { hub.choice == choice }, set: { _ in hub.choice = choice }))
    }

    @ViewBuilder private func harness(_ host: HarnessHost, _ source: ModelHub.Source) -> some View {
        Menu(source.name) {
            switch host.state {
            case .ready:
                pick(.init(source: source), "Standard")
                ForEach(host.models) { model in pick(.init(source: source, model: model.id, name: model.name), model.name) }
            case .signedOut:
                Button("Sign In to \(host.harness.name)…") {
                    hub.choice = .init(source: source)
                    host.signIn()
                }
            case .signingIn: Text("Finish signing in in your browser")
            case .installing: Text("Installing…")
            case .missing, .failed:
                Button("Install \(host.harness.name)…") {
                    hub.choice = .init(source: source)
                    host.install()
                }
            case .unknown: Text("Looking for \(host.harness.name)…")
            }
        }
    }
}

/// What is missing before the chosen model can answer, with the button that solves it.
private struct ProblemCard: View {
    let window: WindowModel
    let text: String
    private var hub: ModelHub { ModelHub.shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(hub.choice.source == .apple ? text + " Or choose another model below." : text).fixedSize(horizontal: false, vertical: true)
            if hub.choice.source != .apple { buttons }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading).card()
    }

    private var buttons: some View {
        HStack {
            switch hub.choice.source {
            case .apple: EmptyView()
            case .chatGPT: Button("Sign In") { hub.signIn() }.buttonStyle(.main)
            case .key: Button("Open Settings") { SettingsWindow.show(.assistant) }.buttonStyle(.main)
            case .claude, .codex: if let host = hub.harness(hub.choice.source) { HarnessButton(host: host) }
            }
            Button("Use Apple's Model") { hub.choice = .init(source: .apple) }.buttonStyle(.standard)
        }
    }
}

/// The next thing to do for Claude Code or Codex: install it, sign in, or wait.
struct HarnessButton: View {
    let host: HarnessHost

    var body: some View {
        switch host.state {
        case .unknown: ProgressView().controlSize(.small)
        case .missing: Button("Install") { host.install() }.buttonStyle(.main)
        case .failed: Button("Install Again") { host.install() }.buttonStyle(.main)
        case .installing(let share):
            HStack(spacing: 8) {
                if let share { ProgressView(value: share).frame(width: 72) } else { ProgressView().controlSize(.small) }
                Button("Cancel") { host.cancelInstall() }.buttonStyle(.standard)
            }
        case .signedOut: Button("Sign In") { host.signIn() }.buttonStyle(.main)
        case .signingIn:
            HStack(spacing: 8) {
                if let page = host.loginPage { Button("Open Page") { Browser.shared.regularWindow?.open(page, in: .newTab) }.buttonStyle(.standard).help("If the sign-in page didn't open by itself") }
                Button("Cancel") { host.cancelSignIn() }.buttonStyle(.standard)
            }
        case .ready: EmptyView()
        }
    }
}

// MARK: Reading

private struct MessageView: View {
    let window: WindowModel
    let message: Assistant.Message

    var body: some View {
        switch message.role {
        case .person:
            Text(message.text).textSelection(.enabled).padding(.horizontal, 12).padding(.vertical, 8).background(.tint.opacity(0.14), in: .rect(cornerRadius: Theme.controlRadius))
                .frame(maxWidth: .infinity, alignment: .trailing)
        case .model: answer
        case .step: EmptyView()
        case .plan: PlanView(steps: message.steps, done: message.done, isRunning: window.assistant.isAnswering)
        case .changes:
            HStack(spacing: Theme.inset) {
                Image(systemName: "arrow.uturn.backward").font(Theme.symbol).foregroundStyle(.secondary).frame(width: Theme.icon)
                Text(message.text).lineLimit(2)
                Spacer(minLength: 8)
                Button("Undo") { withAnimation(Theme.spring) { window.assistant.undo() } }.buttonStyle(.standard).disabled(window.assistant.changes.isEmpty)
            }
            .padding(.leading, 12).padding(8).card()
        case .note: Text(message.text).foregroundStyle(.secondary).textSelection(.enabled)
        }
    }

    private var answer: some View {
        VStack(alignment: .leading, spacing: 8) {
            ProseView(text: message.text)
            ForEach(message.sources, id: \.self) { source in
                Button { window.open(source.url, in: .newTab) } label: {
                    HStack(spacing: Theme.inset) {
                        AddressIcon(url: URL(string: "https://\(source.site)") ?? source.url)
                        Text(source.site).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, Theme.inset).frame(height: Theme.control)
                }
                .buttonStyle(RowButtonStyle(rest: Theme.rest)).help(source.site)
            }
            let isLast = message.id == window.assistant.messages.last?.id
            if isLast, window.assistant.question != nil {
                ForEach(message.choices, id: \.self) { choice in
                    Button { window.assistant.take(choice, in: window) } label: {
                        Text(choice).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Theme.inset).padding(.vertical, 8)
                    }
                    .buttonStyle(RowButtonStyle(rest: Theme.rest))
                }
            }
            if let request = message.unchecked, isLast, !window.assistant.isAnswering {
                Button("Look It Up", systemImage: "magnifyingglass") { window.assistant.lookUp(request, in: window) }.buttonStyle(.standard)
                    .help("This answer comes from Apple's model alone. Check it on the web.")
            }
        }
    }
}

/// An answer with its lists, headings and code.
private struct ProseView: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Prose(text).blocks) { block in
                switch block.kind {
                case .paragraph: words(block.text)
                case .heading: words(block.text).font(Theme.heading).padding(.top, 4)
                case .line: Rectangle().fill(.primary.opacity(Theme.line)).frame(height: 1)
                case .point(let mark, let depth):
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(mark).foregroundStyle(.secondary).monospacedDigit()
                        words(block.text)
                    }
                    .padding(.leading, CGFloat(depth) * 14)
                case .code:
                    ScrollView(.horizontal) { Text(block.text).font(.system(size: 12, design: .monospaced)).textSelection(.enabled).fixedSize().padding(Theme.inset) }
                        .scrollIndicators(.never).frame(maxWidth: .infinity, alignment: .leading).background(.primary.opacity(Theme.rest), in: .rect(cornerRadius: Theme.controlRadius))
                }
            }
        }
    }

    private func words(_ text: String) -> some View {
        let styled = (try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text)
        return Text(styled).textSelection(.enabled).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
    }
}

/// What the assistant did, folded away once it is done.
private struct StepList: View {
    let steps: [Assistant.Message]
    /// Whether it is still at it. Then the newest steps show.
    let isCurrent: Bool
    @State private var isOpen = false

    var body: some View {
        let shown = isOpen || steps.count <= 3 ? steps : isCurrent ? Array(steps.suffix(3)) : []
        VStack(alignment: .leading, spacing: 8) {
            if steps.count > 3 {
                Button { withAnimation(Theme.spring) { isOpen.toggle() } } label: {
                    HStack(spacing: Theme.inset) {
                        Image(systemName: "chevron.right").font(Theme.label).rotationEffect(.degrees(isOpen ? 90 : 0)).frame(width: Theme.icon)
                        Text(isOpen || !isCurrent ? "\(steps.count) steps" : "\(steps.count - 3) earlier steps")
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(.secondary).contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            ForEach(shown) { step in
                HStack(alignment: .firstTextBaseline, spacing: Theme.inset) {
                    Image(systemName: step.symbol).font(Theme.small).frame(width: Theme.icon)
                    Text(step.text)
                }
                .foregroundStyle(.secondary)
            }
        }
    }
}

private struct PlanView: View {
    let steps: [String]
    let done: Int
    let isRunning: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                let isDone = index < done, isNow = index == done && isRunning
                HStack(alignment: .firstTextBaseline, spacing: Theme.inset) {
                    Image(systemName: isDone ? "checkmark.circle.fill" : isNow ? "circle.dotted" : "circle").font(Theme.symbol)
                        .foregroundStyle(isDone ? AnyShapeStyle(Palette.green) : isNow ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary)).frame(width: Theme.icon)
                    Text(step).foregroundStyle(isDone ? .secondary : .primary).fontWeight(isNow ? .medium : .regular)
                }
                .accessibilityElement(children: .combine).accessibilityValue(isDone ? "Done" : isNow ? "In progress" : "Not started")
            }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading).card()
    }
}

// MARK: Questions

/// What the assistant may not do without the person. Pontil writes this from what the page really has, not from what the model says.
private struct ApprovalCard: View {
    let approval: Assistant.Approval
    let decide: (Assistant.Approval.Answer) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: Theme.inset) {
                ColorTile(symbol: "hand.raised.fill", color: Palette.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(approval.question).font(Theme.heading)
                    ScrollView { Text(approval.detail).foregroundStyle(.secondary).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                        .frame(maxHeight: 280).fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack {
                Button(approval.yes) { decide(.yes) }.buttonStyle(.main)
                Button(approval.no) { decide(.no) }.buttonStyle(.standard)
            }
            if let always = approval.always { Button(always) { decide(.always) }.buttonStyle(.wideStandard) }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading).card()
    }
}

/// Takes a login or a code. What is typed here goes to the site, and the model only ever gets a name for it.
private struct LoginCard: View {
    let request: Assistant.LoginRequest
    let give: (Assistant.LoginAnswer?) -> Void
    @Environment(Browser.self) private var browser
    @State private var username = ""
    @State private var password = ""
    @State private var isTyping = false
    @State private var saves = false
    @FocusState private var isFocused: Bool

    private var isCode: Bool { request.kind == .code }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: Theme.inset) {
                ColorTile(symbol: isCode ? "number" : "key.fill", color: Palette.amber)
                VStack(alignment: .leading, spacing: 2) {
                    Text(isCode ? "Your code for \(request.site)" : "Sign in to \(request.site)?").font(Theme.heading)
                    Text("The model never sees \(isCode ? "it" : "this"). Pontil types it into \(request.site), and forgets it when the task ends.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            if !request.saved.isEmpty, !isTyping {
                VStack(spacing: 4) {
                    ForEach(request.saved) { login in
                        Button { use(login) } label: {
                            HStack(spacing: Theme.inset) {
                                Image(systemName: "touchid").font(Theme.symbol).foregroundStyle(.tint)
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(login.title).lineLimit(1)
                                    if login.title != login.host { Text(login.host).font(Theme.small).foregroundStyle(.secondary).lineLimit(1) }
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, Theme.inset).frame(height: 40)
                        }
                        .buttonStyle(RowButtonStyle(rest: Theme.rest))
                    }
                }
                HStack {
                    Button(isCode ? "Type a Code" : "Type Another") { isTyping = true }.buttonStyle(.standard)
                    Button("Not Now") { give(nil) }.buttonStyle(.standard)
                }
            } else {
                VStack(spacing: 8) {
                    if isCode {
                        TextField("Code", text: $password).textContentType(.oneTimeCode).focused($isFocused).field().onSubmit(send)
                    } else {
                        TextField("User name or email", text: $username).focused($isFocused).autocorrectionDisabled().field()
                        SecureField("Password", text: $password).field().onSubmit(send)
                        if browser.settings.savesPasswords { Toggle("Save in Pontil", isOn: $saves).toggleStyle(.checkbox).frame(maxWidth: .infinity, alignment: .leading) }
                    }
                }
                HStack {
                    Button("Continue", action: send).buttonStyle(.main).disabled(password.isEmpty && username.isEmpty)
                    Button("Not Now") { give(nil) }.buttonStyle(.standard)
                }
                .onAppear { isFocused = true }
            }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading).card()
    }

    private func use(_ login: SavedLogin) {
        Task {
            guard let full = await browser.passwords.openForAssistant(login) else { return }
            if !isCode { return give(.init(username: full.username, password: full.password)) }
            guard let key = full.codeKey, let code = OneTimeCode(key) else { return isTyping = true }
            give(.init(username: "", password: code.code()))
        }
    }

    private func send() {
        let code = password.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !(isCode ? code.isEmpty : password.isEmpty && username.isEmpty) else { return }
        if saves, !isCode, !password.isEmpty {
            let login = PendingLogin(site: LoginSite(host: request.site), username: username, password: password)
            Task { _ = await browser.passwords.save(login) }
        }
        give(.init(username: isCode ? "" : username.trimmingCharacters(in: .whitespacesAndNewlines), password: isCode ? code : password))
    }
}
