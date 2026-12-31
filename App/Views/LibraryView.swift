import PontilCore
import SwiftUI

enum LibrarySection: String, CaseIterable, Identifiable {
    case history, bookmarks, downloads, macs
    var id: Self { self }
    var title: String {
        switch self {
        case .history: "History"
        case .bookmarks: "Bookmarks"
        case .downloads: "Downloads"
        case .macs: "Other Macs"
        }
    }
}

struct LibraryView: View {
    let window: WindowModel
    let section: LibrarySection
    @State private var query = ""

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                let sections = Picker("Section", selection: Binding(get: { section }, set: { window.library = $0 })) {
                    ForEach(LibrarySection.allCases) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                ViewThatFits(in: .horizontal) {
                    sections.pickerStyle(.segmented).fixedSize()
                    sections.pickerStyle(.menu).fixedSize()
                }
                Spacer(minLength: 0)
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search \(section.title.lowercased())", text: $query).textFieldStyle(.plain)
                }
                .padding(.horizontal, 12).frame(minWidth: 110, maxWidth: 210).frame(height: 32).background(.primary.opacity(0.06), in: .capsule)
                Button("Close", systemImage: "xmark") { withAnimation(Theme.quick) { window.library = nil } }.buttonStyle(QuietButtonStyle())
            }
            .padding(.horizontal, 24).padding(.top, 20).padding(.bottom, 12)
            Group {
                switch section {
                case .history: HistoryList(window: window, query: query)
                case .bookmarks: BookmarkList(window: window, query: query)
                case .downloads: DownloadList(query: query)
                case .macs: MacList(window: window, query: query)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onChange(of: section) { query = "" }
    }
}

private struct PageRow: View {
    let icon: URL
    let title: String
    let detail: String
    var trailing = ""
    let open: (OpenTarget) -> Void
    let delete: (() -> Void)?

    var body: some View {
        Button { open(NSEvent.modifierFlags.contains(.command) ? .background : .newTab) } label: {
            HStack(spacing: 12) {
                AddressIcon(url: icon, size: 18)
                Text(title).lineLimit(1)
                Text(detail).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                Text(trailing).font(.callout).foregroundStyle(.secondary).monospacedDigit()
            }
            .padding(.horizontal, 12).frame(height: 36).contentShape(.rect)
        }
        .buttonStyle(RowButtonStyle())
        .contextMenu {
            Button("Open in New Tab") { open(.newTab) }
            Button("Open in Background") { open(.background) }
            Button("Peek") { open(.peek) }
            Button("Copy Link") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(icon.absoluteString, forType: .string)
            }
            if let delete {
                Divider()
                Button("Delete", role: .destructive, action: delete)
            }
        }
    }
}

private struct HistoryList: View {
    let window: WindowModel
    let query: String
    @Environment(Browser.self) private var browser
    @State private var entries: [HistoryEntry]?
    @State private var reachedEnd = false

    private var days: [(day: Date, entries: [HistoryEntry])] {
        Dictionary(grouping: entries ?? []) { Calendar.current.startOfDay(for: $0.lastVisit) }.sorted { $0.key > $1.key }.map { ($0.key, $0.value) }
    }

    var body: some View {
        Group {
            if entries?.isEmpty == true {
                ContentUnavailableView(
                    query.isEmpty ? "No history yet" : "No matches", systemImage: "clock",
                    description: Text(query.isEmpty ? "Pages you visit appear here." : "Try fewer or different words."))
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0, pinnedViews: []) {
                        ForEach(days, id: \.day) { group in
                            Text(Self.name(of: group.day))
                                .font(.headline).padding(.horizontal, 12).padding(.top, 18).padding(.bottom, 6)
                            ForEach(group.entries) { entry in
                                PageRow(
                                    icon: entry.url, title: entry.title.isEmpty ? entry.url.displayHost : entry.title, detail: entry.url.displayHost,
                                    trailing: entry.lastVisit.formatted(date: .omitted, time: .shortened)
                                ) { window.open(entry.url, in: $0) } delete: {
                                    entries?.removeAll { $0.url == entry.url }
                                    Task { await browser.removeHistory(entry.url) }
                                }
                            }
                        }
                        if !reachedEnd, query.isEmpty, entries != nil { ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding().task { await loadMore() } }
                    }
                    .padding(.horizontal, 14).padding(.bottom, 24)
                }
            }
        }
        .task(id: query) {
            reachedEnd = false
            let found = query.isEmpty ? try? await browser.database.recentHistory(limit: 150) : try? await browser.database.searchHistory(query, limit: 300)
            guard !Task.isCancelled else { return }
            entries = (found ?? []).sorted { $0.lastVisit > $1.lastVisit }
            reachedEnd = (found?.count ?? 0) < 150
        }
    }

    private static func name(of day: Date) -> String {
        if Calendar.current.isDateInToday(day) { return "Today" }
        if Calendar.current.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(date: .complete, time: .omitted)
    }

    private func loadMore() async {
        guard let last = entries?.last else { return }
        let more = (try? await browser.database.recentHistory(limit: 150, before: last.lastVisit)) ?? []
        entries?.append(contentsOf: more)
        reachedEnd = more.isEmpty
    }
}

private struct BookmarkList: View {
    let window: WindowModel
    let query: String
    @Environment(Browser.self) private var browser

    private var folders: [(name: String?, items: [Bookmark])] {
        let found = query.isEmpty ? browser.bookmarks : browser.bookmarks.filter { bookmark in
            [bookmark.title, bookmark.url.absoluteString, bookmark.folder ?? ""].contains { $0.localizedCaseInsensitiveContains(query) }
        }
        return Dictionary(grouping: found, by: \.folder).sorted { ($0.key ?? "") .localizedStandardCompare($1.key ?? "") == .orderedAscending }.map { ($0.key, $0.value) }
    }

    var body: some View {
        if folders.isEmpty {
            ContentUnavailableView(
                query.isEmpty ? "No bookmarks yet" : "No matches", systemImage: "bookmark",
                description: Text(query.isEmpty ? "Press \(Command.bookmark.combo?.symbols ?? "⌘D") on a page you want to keep." : "Try fewer or different words."))
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(folders, id: \.name) { folder in
                        Text(folder.name ?? "Bookmarks").font(.headline).padding(.horizontal, 12).padding(.top, 18).padding(.bottom, 6)
                        ForEach(folder.items) { bookmark in
                            PageRow(icon: bookmark.url, title: bookmark.title, detail: bookmark.url.displayHost) { window.open(bookmark.url, in: $0) } delete: { browser.remove(bookmark) }
                        }
                    }
                }
                .padding(.horizontal, 14).padding(.bottom, 24)
            }
        }
    }
}

private struct MacList: View {
    let window: WindowModel
    let query: String
    @Environment(Browser.self) private var browser

    var body: some View {
        if browser.otherMacs.isEmpty {
            ContentUnavailableView(
                "No other Macs", systemImage: "laptopcomputer.and.arrow.down",
                description: Text(browser.sync.account == nil ? "Sign in under Settings › Account to see tabs from your other Macs." : "Open Pontil on another Mac and sign in with the same account."))
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(browser.otherMacs) { mac in
                        Label(mac.name, systemImage: "laptopcomputer").font(.headline).padding(.horizontal, 12).padding(.top, 18).padding(.bottom, 6)
                        ForEach(mac.tabs.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) || $0.url.absoluteString.localizedCaseInsensitiveContains(query) }, id: \.self) { item in
                            PageRow(icon: item.url, title: item.title, detail: item.url.displayHost, open: { window.open(item.url, in: $0) }, delete: nil)
                        }
                    }
                }
                .padding(.horizontal, 14).padding(.bottom, 24)
            }
        }
    }
}

private struct DownloadList: View {
    let query: String
    @Environment(Browser.self) private var browser

    var body: some View {
        let items = browser.downloads.items.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
        if items.isEmpty {
            ContentUnavailableView("No downloads", systemImage: "arrow.down.circle", description: Text("Files you download in this session appear here."))
        } else {
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(items) { item in DownloadRow(item: item) }
                    Button("Clear Finished") { withAnimation(Theme.quick) { browser.downloads.clearFinished() } }.buttonStyle(.glass).padding(.top, 14)
                        .disabled(items.allSatisfy(\.isActive))
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
            }
        }
    }
}

private struct DownloadRow: View {
    let item: DownloadItem
    @Environment(Browser.self) private var browser

    var body: some View {
        HStack(spacing: 12) {
            Image(nsImage: NSWorkspace.shared.icon(for: .init(filenameExtension: (item.name as NSString).pathExtension) ?? .data)).resizable().frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.name).lineLimit(1).truncationMode(.middle)
                if item.isActive { ProgressView(value: item.fraction).progressViewStyle(.linear).frame(maxWidth: 320) }
                Text(item.status).font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            Spacer()
            switch item.state {
            case .running: Button("Stop", systemImage: "xmark") { browser.downloads.cancel(item) }.help("Stop")
            case .finished: Button("Show in Finder", systemImage: "magnifyingglass") { browser.downloads.reveal(item) }.help("Show in Finder")
            case .failed, .cancelled:
                if item.canResume { Button("Resume", systemImage: "arrow.clockwise") { browser.downloads.resume(item) }.help("Resume") }
            }
        }
        .buttonStyle(QuietButtonStyle())
        .padding(.horizontal, 12).frame(height: 58).contentShape(.rect)
        .onTapGesture(count: 2) { if item.state == .finished { browser.downloads.open(item) } }
        .contextMenu {
            if item.state == .finished {
                Button("Open") { browser.downloads.open(item) }
                Button("Show in Finder") { browser.downloads.reveal(item) }
            }
            if !item.isActive { Button("Remove From List") { browser.downloads.remove(item) } }
        }
    }
}
