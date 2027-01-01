import AppKit
import PontilCore
import SwiftUI

/// What Pontil uses and blocks right now. It measures only while it can be seen.
enum ActivityWindow {
    private static var window: PlainWindow?
    private static let delegate = Delegate()

    private final class Delegate: NSObject, NSWindowDelegate {
        func windowDidResize(_ notification: Notification) { (notification.object as? PlainWindow)?.placeControls() }
        func windowDidExitFullScreen(_ notification: Notification) { (notification.object as? PlainWindow)?.placeControls() }
        func windowWillClose(_ notification: Notification) { Activity.shared.stop() }
        func windowDidChangeOcclusionState(_ notification: Notification) {
            guard let window = notification.object as? NSWindow else { return }
            if window.isVisible, window.occlusionState.contains(.visible) { Activity.shared.start() } else { Activity.shared.stop() }
        }
    }

    static func show() {
        if window == nil {
            let new = PlainWindow(size: NSSize(width: 680, height: 720))
            let host = NSHostingView(rootView: ActivityRoot().environment(Browser.shared))
            host.sizingOptions = []
            host.safeAreaRegions = []
            new.contentView = host
            new.title = "Activity"
            new.minSize = NSSize(width: 560, height: 420)
            new.delegate = delegate
            new.center()
            new.placeControls()
            window = new
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
        Activity.shared.start()
    }

    static func print(_ text: String) { Activity.print(text, from: window) }
}

struct ActivityRoot: View {
    @Environment(Browser.self) private var browser

    var body: some View {
        let report = Activity.shared.report
        VStack(spacing: 0) {
            ActivityHeader(report: report)
            ScrollView {
                if let report {
                    ActivityContent(report: report).padding(.horizontal, 24).padding(.top, 8).padding(.bottom, 32)
                } else {
                    ProgressView().controlSize(.small).frame(maxWidth: .infinity, minHeight: 240)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { Backdrop(tint: browser.accent) }
        .ignoresSafeArea().tint(browser.accent)
    }
}

private struct ActivityHeader: View {
    let report: ActivityReport?
    @State private var isCopied = false

    var body: some View {
        HStack(spacing: 16) {
            ColorTile(symbol: "waveform.path.ecg", color: Palette.teal, size: 48)
            VStack(alignment: .leading, spacing: 4) {
                Text("Activity").font(Theme.title).accessibilityAddTraits(.isHeader)
                Text("Measured live on this Mac. Nothing is stored or sent.").foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            HStack(spacing: 0) {
                Button("Copy as Text", systemImage: isCopied ? "checkmark" : "doc.on.doc", action: copy).help("Copy as text")
                Button("Save…", systemImage: "square.and.arrow.down") { if let report { Activity.save(report.text()) } }.help("Save as a text file")
                Button("Print…", systemImage: "printer") { if let report { ActivityWindow.print(report.text()) } }.help("Print")
            }
            .buttonStyle(QuietButtonStyle()).disabled(report == nil)
        }
        .padding(.horizontal, 40).padding(.top, 48).padding(.bottom, 16)
        .background { Color.clear.contentShape(.rect).gesture(WindowDragGesture()).allowsWindowActivationEvents() }
    }

    private func copy() {
        guard let report else { return }
        Activity.copy(report.text())
        isCopied = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            isCopied = false
        }
    }
}

private struct ActivityContent: View {
    let report: ActivityReport
    @State private var showsAsleep = false
    @State private var showsLists = false

    var body: some View {
        Groups {
            memory
            tabs
            blocking
            Section {
                SettingRow("Servers Pontil connects to", "The full list, with a reason for each one") { Button("Show List") { SettingsWindow.show(.privacy) }.buttonStyle(.standard) }
            }
        }
    }

    private var memory: some View {
        Section {
            SettingRow("Total") { Text(ActivityReport.size(report.totalMemory)).font(Theme.title).monospacedDigit().contentTransition(.numericText()) }
            ForEach(report.parts) { part in
                UseRow(name: part.count > 1 ? "\(part.name) (\(part.count))" : part.name, processor: part.processor, memory: part.memory)
            }
            if !report.awake.isEmpty { UseRow(name: pagesTitle, processor: nil, memory: report.pageMemory, hidesProcessor: true) }
        } header: { Text("Memory") } footer: { Text(report.coverage) }
    }

    private var pagesTitle: String { report.pageProcessCount == 1 ? "Open pages (1 process)" : "Open pages (\(report.pageProcessCount) processes)" }

    private var tabs: some View {
        Section {
            if report.pages.isEmpty { Text("No open tabs").foregroundStyle(.secondary) }
            ForEach(report.awake) { page in PageRow(page: page) }
            if !report.asleep.isEmpty {
                SettingRow(report.asleep.count == 1 ? "1 tab asleep" : "\(report.asleep.count) tabs asleep", "No process of their own. Pontil only remembers where they were.") {
                    DisclosureButton(name: "the sleeping tabs", isOpen: $showsAsleep)
                }
                if showsAsleep { ForEach(report.asleep) { page in PageRow(page: page) } }
            }
        } header: { Text("Tabs") } footer: {
            Text("The percentage is how much of one processor core a page used in the last two seconds. Tabs of the same site can share a process, and then show the same numbers.")
        }
    }

    private var blocking: some View {
        Section("Blocking") {
            VStack(alignment: .leading, spacing: 8) {
                SettingRow("Rules", report.blocksAds ? "In \(report.compiledLists.formatted()) sets that WebKit runs outside the page" : "Ad blocking is off in Settings") {
                    Number(report.rules)
                    DisclosureButton(name: "the lists", isOpen: $showsLists)
                }
                if showsLists { CountList(items: report.lists, missing: "Not counted yet") }
            }
            SettingRow("Blocked on the open pages") { Number(report.blockedOnPages) }
            VStack(alignment: .leading, spacing: 8) {
                SettingRow("Blocked since Pontil opened", report.servers.isEmpty ? nil : "Most often:") { Number(report.blockedSinceStart) }
                if !report.servers.isEmpty { CountList(items: report.servers, missing: "") }
            }
        }
    }
}

private struct Number: View {
    let value: Int
    init(_ value: Int) { self.value = value }
    var body: some View { Text(value.formatted()).fontWeight(.medium).monospacedDigit().contentTransition(.numericText()) }
}

private struct DisclosureButton: View {
    let name: String
    @Binding var isOpen: Bool

    var body: some View {
        Button(isOpen ? "Hide \(name)" : "Show \(name)", systemImage: isOpen ? "chevron.up" : "chevron.down") { withAnimation(Theme.quick) { isOpen.toggle() } }
            .buttonStyle(QuietButtonStyle()).help(isOpen ? "Hide \(name)" : "Show \(name)")
    }
}

/// Small rows of names and numbers.
private struct CountList: View {
    let items: [ActivityReport.Count]
    let missing: String

    var body: some View {
        VStack(spacing: 0) {
            ForEach(items) { item in
                HStack {
                    Text(item.name).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Text(item.count?.formatted() ?? missing).monospacedDigit().foregroundStyle(.secondary)
                }
                .font(Theme.small).padding(.horizontal, Theme.inset).frame(height: 24)
            }
        }
        .padding(.vertical, 4).background(.primary.opacity(Theme.rest), in: .rect(cornerRadius: Theme.controlRadius))
    }
}

/// Processor and memory in columns that line up from row to row.
private struct Use: View {
    let processor: Double?
    let memory: Int64?
    var hidesProcessor = false

    var body: some View {
        HStack(spacing: 8) {
            if !hidesProcessor {
                Text(processor.map { ActivityReport.share($0) } ?? "–").foregroundStyle(.secondary).frame(width: 56, alignment: .trailing).help("Processor")
                    .accessibilityLabel("Processor, \(ActivityReport.share(processor))")
            }
            Text(ActivityReport.size(memory)).foregroundStyle(memory == nil ? .secondary : .primary).frame(width: 96, alignment: .trailing).help("Memory")
        }
        .monospacedDigit().lineLimit(1)
    }
}

private struct UseRow: View {
    let name: String
    let processor: Double?
    let memory: Int64?
    var hidesProcessor = false

    var body: some View { SettingRow(name) { Use(processor: processor, memory: memory, hidesProcessor: hidesProcessor) } }
}

private struct PageRow: View {
    let page: ActivityReport.Page
    @State private var note: String?

    private var detail: String {
        if let note { return note }
        let blocked = page.blocked > 0 ? "\(page.blocked.formatted()) blocked" : nil
        return [page.isPrivate ? "In a private window" : page.site, blocked].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// A page on screen can't sleep, and neither can one that plays sound or is still loading.
    private func canSleep(_ tab: Tab) -> Bool { tab.canSleep && tab.window?.visibleTabs.contains(where: { $0 === tab }) != true }

    var body: some View {
        let tab = Activity.shared.tab(page.id)
        HStack(spacing: Theme.inset) {
            Button { Activity.shared.show(page.id) } label: {
                HStack(spacing: Theme.inset) {
                    SiteIcon(image: page.isPrivate ? nil : tab?.icon, title: page.isPrivate ? "" : page.site, size: 24)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(page.name).fontWeight(.medium).lineLimit(1)
                        Text(detail).font(Theme.small).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain).help("Go to this tab").disabled(tab == nil)
            if page.isAwake {
                Use(processor: page.processor, memory: page.memory)
                Button("Sleep", systemImage: "moon") { if let tab { sleep(tab) } }
                    .buttonStyle(QuietButtonStyle()).disabled(tab.map { !canSleep($0) } ?? true).help("Put this tab to sleep")
            }
        }
    }

    private func sleep(_ tab: Tab) {
        Task {
            await tab.sleepIfSafe()
            // A page with words typed into it stays awake, so they aren't lost.
            note = tab.isAsleep ? nil : "Stays awake, because something on it isn't saved"
            await Activity.shared.refresh()
        }
    }
}
