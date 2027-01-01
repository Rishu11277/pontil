import AppKit
import PontilCore
import SwiftUI
import UniformTypeIdentifiers

/// What can be different on the site of a page. Sits in the panel next to the address.
struct SiteControls: View {
    let tab: Tab
    @Environment(Browser.self) private var browser
    @State private var isOpen = false

    private static let starts: [SharedSettings.Autoplay?] = [nil, .all, .silent, .never]
    private static let agents: [SiteSettings.Agent?] = [nil, .chrome, .firefox, .edge, .iPhone]

    var body: some View {
        let isChanged = browser.settings.isChanged(tab.host)
        VStack(alignment: .leading, spacing: 4) {
            Button { withAnimation(Theme.quick) { isOpen.toggle() } } label: {
                HStack(spacing: Theme.margin) {
                    Text("Settings for this site")
                    Spacer(minLength: 8)
                    if isChanged { Text("Changed").font(Theme.small).foregroundStyle(.secondary) }
                    Image(systemName: isOpen ? "chevron.up" : "chevron.down").font(Theme.small).foregroundStyle(.secondary)
                }
                .padding(.horizontal, Theme.inset).frame(height: Theme.control)
            }
            .buttonStyle(RowButtonStyle(rest: Theme.rest)).accessibilityValue(isOpen ? "Open" : "Closed")
            if isOpen {
                VStack(spacing: 4) {
                    switches
                    choices
                    if isChanged { Button("Reset This Site") { tab.resetSite() }.buttonStyle(.wideStandard).padding(.top, 4) }
                }
                .padding(.top, 4)
            }
        }
    }

    @ViewBuilder private var switches: some View {
        SwitchRow("Block ads", isOn: blocksAds).frame(minHeight: Theme.control).disabled(!browser.settings.blocksAds)
        SwitchRow("JavaScript", isOn: runsJavaScript).frame(minHeight: Theme.control)
        SwitchRow("Open articles in the reader", isOn: opensReader).frame(minHeight: Theme.control)
        SwitchRow("Pop-ups", isOn: allowsPopUps).frame(minHeight: Theme.control)
    }

    @ViewBuilder private var choices: some View {
        SettingRow("Videos start") { Choice("Videos start", autoplay, Self.starts) { SiteText.name(of: $0) } }
        SettingRow("Show this site as") { Choice("Show this site as", agent, Self.agents) { $0?.name ?? "Automatic" } }
    }

    private var site: SiteSettings { browser.settings.site(for: tab.url) }

    private var blocksAds: Binding<Bool> {
        Binding(get: { browser.settings.blocksAds && tab.isBlockingAllowed }, set: { _ in tab.toggleBlockingForSite() })
    }

    // What matches the general setting is not a change, so the site keeps following it.
    private var runsJavaScript: Binding<Bool> {
        let usual = browser.settings.runsJavaScript
        return Binding(get: { site.runsJavaScript ?? usual }, set: { value in tab.changeSite { $0.runsJavaScript = value == usual ? nil : value } })
    }

    private var allowsPopUps: Binding<Bool> {
        let usual = browser.settings.allowsPopUps
        return Binding(get: { site.allowsPopUps ?? usual }, set: { value in tab.changeSite(reloads: false) { $0.allowsPopUps = value == usual ? nil : value } })
    }

    private var opensReader: Binding<Bool> {
        Binding(get: { site.opensReader == true }, set: { value in
            tab.changeSite(reloads: false) { $0.opensReader = value ? true : nil }
            if value, tab.isReadable, tab.reader == nil { tab.toggleReader(isAutomatic: true) }
        })
    }

    private var autoplay: Binding<SharedSettings.Autoplay?> {
        Binding(get: { site.autoplay }, set: { value in tab.changeSite { $0.autoplay = value } })
    }

    private var agent: Binding<SiteSettings.Agent?> {
        Binding(get: { site.agent }, set: { value in tab.changeSite { $0.agent = value } })
    }
}

/// Words for what differs on a site.
enum SiteText {
    static func name(of autoplay: SharedSettings.Autoplay?) -> String {
        switch autoplay {
        case .all: "Always"
        case .silent: "Without sound"
        case .never: "Never"
        case nil: "Automatic"
        }
    }

    static func summary(of host: String, in settings: SharedSettings) -> String {
        let site = settings.sites[host] ?? SiteSettings()
        var parts: [String] = []
        if let zoom = settings.zoomBySite[host] { parts.append("Zoom \(zoom.formatted(.percent.precision(.fractionLength(0))))") }
        if settings.allowedSites.contains(host) { parts.append("Ads allowed") }
        if let runs = site.runsJavaScript { parts.append(runs ? "JavaScript on" : "JavaScript off") }
        if site.opensReader == true { parts.append("Opens in the reader") }
        if let allows = site.allowsPopUps { parts.append(allows ? "Pop-ups allowed" : "No pop-ups") }
        switch site.autoplay {
        case .all: parts.append("Videos start by themselves")
        case .silent: parts.append("Videos start without sound")
        case .never: parts.append("Videos wait for a click")
        case nil: break
        }
        if let agent = site.agent { parts.append("Shown as \(agent.name)") }
        return parts.joined(separator: ", ")
    }
}

extension Snippet.Kind {
    var name: String { self == .css ? "Style (CSS)" : "Script (JavaScript)" }
    var symbol: String { self == .css ? "paintbrush" : "curlybraces" }
    var color: Color { self == .css ? Palette.rose : Palette.indigo }
}

extension Snippet {
    var title: String { name.isEmpty ? (kind == .css ? "Style" : "Script") : name }
    var places: String {
        let found = hosts
        return found == ["*"] ? "Every site" : found.isEmpty ? "No sites yet" : found.joined(separator: ", ")
    }
}

/// Settings for single sites, and the person's own styles and scripts.
struct SiteSettingsView: View {
    @Environment(Browser.self) private var browser
    @State private var editing: Snippet?
    @State private var problem: String?

    var body: some View {
        let sites = browser.settings.changedSites
        Groups {
            Section {
                if sites.isEmpty { Text("Every site uses your general settings").foregroundStyle(.secondary) }
                ForEach(sites, id: \.self) { host in ChangedSite(host: host) }
            } header: { Text("Sites with their own settings") } footer: {
                Text("To change a site, open it and click the sliders next to its address.")
            }
            Section {
                ForEach(browser.snippets) { snippet in
                    SnippetRow(snippet: snippet, edit: { editing = snippet }, export: { export(snippet) })
                }
                SettingRow("Add your own", problem ?? "Changes how a site looks or works, without an extension") {
                    Button("Import…") { importFile() }.buttonStyle(.standard)
                    Button("New Style") { add(.css) }.buttonStyle(.standard)
                    Button("New Script") { add(.js) }.buttonStyle(.standard)
                }
            } header: { Text("Your styles and scripts") } footer: { Text("Styles apply at once. Scripts run the next time a page loads.") }
        }
        .sheet(item: $editing) { snippet in SnippetEditor(snippet: snippet).tint(browser.accent) }
    }

    /// Starts with the site that is open, which is usually the one it is for.
    private func add(_ kind: Snippet.Kind) {
        problem = nil
        let tab = browser.regularWindow?.currentTab
        editing = Snippet(kind: kind, sites: tab?.url?.isWeb == true ? tab?.host ?? "" : "")
    }

    private func importFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.javaScript, UTType(filenameExtension: "css") ?? .plainText]
        guard panel.runModal() == .OK, let file = panel.url else { return }
        guard let text = try? String(contentsOf: file, encoding: .utf8) else {
            problem = "That file couldn't be read."
            return
        }
        problem = nil
        editing = Snippet(file: file.lastPathComponent, text: text)
    }

    private func export(_ snippet: Snippet) {
        let panel = NSSavePanel()
        let name = snippet.title.replacing("/", with: "-").replacing(":", with: "-")
        panel.nameFieldStringValue = "\(name).\(snippet.kind.rawValue)"
        guard panel.runModal() == .OK, let file = panel.url else { return }
        do {
            try snippet.code.write(to: file, atomically: true, encoding: .utf8)
            problem = nil
        } catch {
            problem = "The file couldn't be saved."
        }
    }
}

private struct ChangedSite: View {
    let host: String
    @Environment(Browser.self) private var browser

    var body: some View {
        HStack(spacing: Theme.inset) {
            if let url = URL(string: "https://\(host)") { AddressIcon(url: url, size: 24) }
            SettingRow(host, SiteText.summary(of: host, in: browser.settings)) {
                Button("Reset") { withAnimation(Theme.quick) { reset() } }.buttonStyle(.standard).help("Use the general settings again")
            }
        }
    }

    private func reset() {
        var settings = browser.settings
        settings.resetSite(host)
        browser.settings = settings
    }
}

private struct SnippetRow: View {
    let snippet: Snippet
    let edit: () -> Void
    let export: () -> Void
    @Environment(Browser.self) private var browser
    @State private var asks = false

    var body: some View {
        HStack(spacing: Theme.inset) {
            ColorTile(symbol: snippet.kind.symbol, color: snippet.kind.color)
            SettingRow(snippet.title, snippet.places) {
                HStack(spacing: 0) {
                    Button("Edit", systemImage: "pencil", action: edit).help("Edit")
                    Button("Export", systemImage: "square.and.arrow.up", action: export).help("Save as a file")
                    Button("Delete", systemImage: "trash") { asks = true }.help("Delete")
                }
                .buttonStyle(QuietButtonStyle())
                Toggle(snippet.title, isOn: isOn).labelsHidden().toggleStyle(.switch)
            }
        }
        .confirmationDialog("Delete “\(snippet.title)”?", isPresented: $asks) {
            Button("Delete", role: .destructive) { withAnimation(Theme.quick) { browser.remove(snippet) } }
        } message: { Text("This can't be undone.") }
    }

    private var isOn: Binding<Bool> {
        Binding(get: { snippet.isOn }, set: { value in
            var changed = snippet
            changed.isOn = value
            browser.save(changed)
        })
    }
}

private struct SnippetEditor: View {
    @State var snippet: Snippet
    @Environment(Browser.self) private var browser
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 16) {
                ColorTile(symbol: snippet.kind.symbol, color: snippet.kind.color, size: 48)
                TextField("Name", text: $snippet.name, prompt: Text("Name")).textFieldStyle(.plain).font(Theme.title)
            }
            Segments("Kind", $snippet.kind, Snippet.Kind.allCases) { $0.name }
            VStack(alignment: .leading, spacing: 4) {
                TextField("Sites", text: $snippet.sites, prompt: Text("example.com, example.org")).field()
                Text("Separate sites with commas. Each one includes its subdomains, and * means every site.").font(Theme.small).foregroundStyle(.secondary)
            }
            CodeEditor(text: $snippet.code, label: "Code").frame(height: 280)
                .background(.primary.opacity(Theme.rest), in: .rect(cornerRadius: Theme.controlRadius))
                .clipShape(.rect(cornerRadius: Theme.controlRadius))
            if snippet.kind == .js { warning }
            HStack(spacing: Theme.margin) {
                if let hint { Text(hint).font(Theme.small).foregroundStyle(snippet.isTooLong ? AnyShapeStyle(Careful()) : AnyShapeStyle(.secondary)) }
                Spacer(minLength: 16)
                Button("Cancel", role: .cancel) { dismiss() }.buttonStyle(.standard).keyboardShortcut(.cancelAction)
                Button("Save", action: save).buttonStyle(.main).disabled(!isReady)
            }
        }
        .padding(24).frame(width: 560)
    }

    private var warning: some View {
        HStack(alignment: .top, spacing: Theme.inset) {
            ColorTile(symbol: "exclamationmark", color: Palette.orange)
            Text("A script can read and change everything on these sites, including what you type there. Only paste code that you understand.")
                .font(Theme.small).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var isReady: Bool { !snippet.hosts.isEmpty && !snippet.code.isEmpty && !snippet.isTooLong }

    private var hint: String? {
        if snippet.isTooLong { return "Too long. The most is about \(Snippet.longest.formatted()) characters." }
        if snippet.kind == .css, snippet.code.contains("@-moz-document") { return "Take out the @-moz-document line. The sites go in the field above." }
        return snippet.hosts.isEmpty ? "Add at least one site." : nil
    }

    private func save() {
        snippet.name = snippet.name.trimmingCharacters(in: .whitespacesAndNewlines)
        browser.save(snippet)
        dismiss()
    }
}

/// A plain editor for code. SwiftUI's own turns straight quotes into curly ones, which breaks code.
struct CodeEditor: NSViewRepresentable {
    @Binding var text: String
    let label: String

    final class Coordinator: NSObject, NSTextViewDelegate {
        var text: Binding<String>
        init(_ text: Binding<String>) { self.text = text }
        func textDidChange(_ notification: Notification) {
            if let view = notification.object as? NSTextView { text.wrappedValue = view.string }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator($text) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        scroll.drawsBackground = false
        scroll.autohidesScrollers = true
        guard let view = scroll.documentView as? NSTextView else { return scroll }
        view.drawsBackground = false
        view.isRichText = false
        view.allowsUndo = true
        view.font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
        view.textContainerInset = NSSize(width: 4, height: 8)
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isAutomaticSpellingCorrectionEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        view.string = text
        view.delegate = context.coordinator
        view.setAccessibilityLabel(label)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.text = $text
        guard let view = scroll.documentView as? NSTextView, view.string != text else { return }
        view.string = text
    }
}
