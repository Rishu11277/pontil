import PontilCore
import SwiftUI
import UniformTypeIdentifiers

/// The button for downloads. While something arrives, a ring around it fills up.
struct DownloadsButton: View {
    let window: WindowModel
    var isTagged = false
    @Environment(Browser.self) private var browser

    var body: some View {
        let downloads = browser.downloads, active = downloads.active
        if downloads.isInUse {
            Button("Downloads", systemImage: "arrow.down") { window.toggleDownloads() }
                .buttonStyle(QuietButtonStyle(isActive: window.downloadsPanel != nil || !active.isEmpty))
                .overlay {
                    if !active.isEmpty {
                        ZStack {
                            Circle().stroke(.primary.opacity(Theme.pressed), lineWidth: 2)
                            Circle().trim(from: 0, to: max(0.04, downloads.overallFraction ?? 0.25)).stroke(.tint, style: .init(lineWidth: 2, lineCap: .round)).rotationEffect(.degrees(-90))
                        }
                        .padding(2).allowsHitTesting(false).animation(Theme.quick, value: downloads.overallFraction)
                    }
                }
                .symbolEffect(.bounce, value: downloads.startCount)
                .named(active.isEmpty ? "Downloads" : active.count == 1 ? "Downloading \(active[0].name)" : "Downloading \(active.count) files", isTagged: isTagged)
        }
    }
}

/// Opens by itself when a download starts, so it is always clear that one did, what it is and how far along it is.
struct DownloadsPanel: View {
    let window: WindowModel
    @Environment(Browser.self) private var browser
    @State private var isHovered = false

    /// Everything the panel waits for before it closes by itself.
    private struct Rest: Equatable {
        var isQuiet: Bool
        var latest: UUID?
    }

    var body: some View {
        let downloads = browser.downloads
        let items = downloads.items.filter { window.isPrivate || !$0.isPrivate }, active = items.filter(\.isActive).count
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: Theme.inset) {
                ColorTile(symbol: "arrow.down", color: Palette.blue)
                Text(active == 0 ? "Downloads" : active == 1 ? "Downloading" : "Downloading \(active) files").font(Theme.heading)
                Spacer(minLength: 8)
                Button("Close", systemImage: "xmark") { window.hideDownloads() }.buttonStyle(QuietButtonStyle(size: 24)).help("Close")
            }
            .padding(.leading, 4).padding(.bottom, 4)
            if items.isEmpty {
                Text("Nothing here yet").foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 48)
            }
            ForEach(items.prefix(4)) { DownloadRow(item: $0) }
            Button(items.count > 4 ? "Show All \(items.count)" : "Show All") {
                window.hideDownloads()
                window.toggleLibrary(.downloads)
            }
            .buttonStyle(.wideStandard).padding(.top, 4)
        }
        .padding(12).frame(width: 400).floating()
        .onPointer { isHovered = $0 }
        .task(id: Rest(isQuiet: active == 0 && !isHovered, latest: items.first?.id)) {
            // A panel that the person opened stays until they close it.
            guard window.downloadsPanel == .byItself, active == 0, !isHovered else { return }
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { window.hideDownloads() }
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Downloads")
    }
}

/// One file: what it is, how far along, how fast, how long it still takes, and what can be done with it.
struct DownloadRow: View {
    let item: DownloadItem
    @Environment(Browser.self) private var browser
    @State private var isHovered = false

    private var icon: NSImage {
        if item.state == .finished, let file = item.file, item.exists { return NSWorkspace.shared.icon(forFile: file.path(percentEncoded: false)) }
        return NSWorkspace.shared.icon(for: .init(filenameExtension: (item.name as NSString).pathExtension) ?? .data)
    }

    var body: some View {
        let downloads = browser.downloads, canOpen = item.state == .finished && item.exists
        HStack(spacing: Theme.inset) {
            Image(nsImage: icon).resizable().frame(width: 32, height: 32).opacity(item.state == .finished && !canOpen ? 0.4 : 1)
            VStack(alignment: .leading, spacing: 4) {
                Text(item.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle).strikethrough(item.state == .cancelled)
                if item.isActive || item.state == .paused { Bar(fraction: item.fraction, isPaused: item.state == .paused) }
                Text(item.status).font(Theme.small).foregroundStyle(item.hasFailed ? AnyShapeStyle(Careful()) : AnyShapeStyle(.secondary)).monospacedDigit().lineLimit(item.hasFailed ? 2 : 1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 0) {
                switch item.state {
                case .running:
                    if item.canPause { Button("Pause", systemImage: "pause.fill") { downloads.pause(item) }.help("Pause") }
                    Button("Cancel", systemImage: "xmark") { downloads.cancel(item) }.help("Cancel")
                case .paused:
                    Button("Resume", systemImage: "play.fill") { downloads.resume(item) }.help("Resume")
                    Button("Cancel", systemImage: "xmark") { downloads.cancel(item) }.help("Cancel")
                case .finished:
                    if canOpen { Button("Show in Finder", systemImage: "folder") { downloads.reveal(item) }.help("Show in Finder") }
                case .failed, .cancelled:
                    if item.canRetry { Button("Try Again", systemImage: "arrow.clockwise") { downloads.retry(item) }.help("Try again") }
                }
                if !item.isActive, item.state != .paused, isHovered {
                    Button("Remove From List", systemImage: "xmark") { withAnimation(Theme.quick) { downloads.remove(item) } }.help("Remove from this list")
                }
            }
            .buttonStyle(QuietButtonStyle())
        }
        .padding(.horizontal, Theme.inset).frame(minHeight: 56).rowBackground(isHovered: isHovered && canOpen)
        .contentShape(.rect).onPointer { isHovered = $0 }
        .onTapGesture { if canOpen { downloads.open(item) } }
        .onDrag { item.file.flatMap { canOpen ? NSItemProvider(contentsOf: $0) : nil } ?? NSItemProvider() }
        .help(canOpen ? "Open \(item.name)" : item.source?.absoluteString ?? item.name)
        .contextMenu {
            if canOpen {
                Button("Open") { downloads.open(item) }
                Button("Show in Finder") { downloads.reveal(item) }
                Divider()
            }
            if let source = item.source, source.isWeb {
                Button("Copy Download Link") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(source.absoluteString, forType: .string)
                }
            }
            if !item.isActive { Button("Remove From List") { downloads.remove(item) } }
            if canOpen { Button("Move to Trash") { downloads.trash(item) } }
        }
        .accessibilityElement(children: .contain).accessibilityLabel("\(item.name), \(item.status)")
    }

    /// Fills up as the file arrives. Without a known size, a piece of it moves along instead.
    private struct Bar: View {
        let fraction: Double?
        let isPaused: Bool

        var body: some View {
            Capsule().fill(.primary.opacity(Theme.pressed)).frame(height: 4)
                .overlay(alignment: .leading) {
                    GeometryReader { proxy in
                        if let fraction {
                            Capsule().fill(isPaused ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint)).frame(width: max(4, proxy.size.width * fraction)).animation(.linear(duration: 0.3), value: fraction)
                        } else if !isPaused {
                            PhaseAnimator([0.0, 1.0]) { phase in
                                Capsule().fill(.tint).frame(width: proxy.size.width * 0.3).offset(x: proxy.size.width * 0.7 * phase)
                            } animation: { _ in .easeInOut(duration: 1.1) }
                        }
                    }
                }
        }
    }
}

struct DownloadList: View {
    let window: WindowModel
    let query: String
    @Environment(Browser.self) private var browser

    var body: some View {
        let items = browser.downloads.items.filter { (window.isPrivate || !$0.isPrivate) && (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query)) }
        if items.isEmpty {
            Notice(symbol: "arrow.down", title: query.isEmpty ? "No downloads yet" : "No matches", text: query.isEmpty ? "Files you download appear here." : "No file has that name.")
        } else {
            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(items) { item in DownloadRow(item: item) }
                    Button("Clear List") { withAnimation(Theme.quick) { browser.downloads.clearFinished() } }.buttonStyle(.standard).padding(.top, 16).help("The files stay where they are")
                        .disabled(items.allSatisfy { $0.isActive || $0.state == .paused })
                }
                .padding(.horizontal, Theme.margin).padding(.bottom, 24)
            }
        }
    }
}
