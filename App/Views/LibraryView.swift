import PontilCore
import SwiftUI

enum LibrarySection: String, CaseIterable, Identifiable {
    case history, bookmarks, reading, downloads, macs
    var id: Self { self }
    var title: String {
        switch self {
        case .history: "History"
        case .bookmarks: "Bookmarks"
        case .reading: "Reading List"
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
            HStack(spacing: 16) {
                let chosen = Binding(get: { section }, set: { window.library = $0 })
                ViewThatFits(in: .horizontal) {
                    Segments("Section", chosen, LibrarySection.allCases) { $0.title }.fixedSize()
                    Choice("Section", chosen, LibrarySection.allCases) { $0.title }
                }
                Spacer(minLength: 0)
                SearchField(prompt: "Search \(section == .macs ? section.title : section.title.lowercased())", text: $query).frame(minWidth: 120, maxWidth: 224)
                Button("Close", systemImage: "xmark") { withAnimation(Theme.quick) { window.library = nil } }.buttonStyle(QuietButtonStyle()).help("Close (⎋)")
            }
            .padding(.horizontal, 16).padding(.vertical, 16)
            Group {
                switch section {
                case .history: HistoryList(window: window, query: query)
                case .bookmarks: BookmarkList(window: window, query: query)
                case .reading: ReadingList(window: window, query: query)
                case .downloads: DownloadList(window: window, query: query)
                case .macs: MacList(window: window, query: query)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onChange(of: section) { query = "" }
    }
}

private struct GroupTitle: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { Text(text).font(Theme.label).foregroundStyle(.secondary).padding(.horizontal, Theme.inset).padding(.top, 16).padding(.bottom, 8) }
}

private struct PageRow: View {
    let icon: URL
    let title: String
    let detail: String
    var trailing = ""
    /// More for the menu that opens on the row.
    var extras: [(name: String, run: () -> Void)] = []
    let open: (OpenTarget) -> Void
    let delete: (() -> Void)?

    var body: some View {
        Button { open(NSEvent.modifierFlags.contains(.command) ? .background : .newTab) } label: {
            HStack(spacing: Theme.inset) {
                AddressIcon(url: icon)
                Text(title).fontWeight(.medium).lineLimit(1)
                Text(detail).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                Text(trailing).foregroundStyle(.secondary).monospacedDigit()
            }
            .padding(.horizontal, Theme.inset).frame(height: Theme.rowHeight)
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
            ForEach(extras, id: \.name) { extra in Button(extra.name, action: extra.run) }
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
                Notice(symbol: "clock", title: query.isEmpty ? "No history yet" : "No matches", text: query.isEmpty ? "Pages you visit appear here." : "Try fewer or different words.")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0, pinnedViews: []) {
                        ForEach(days, id: \.day) { group in
                            GroupTitle(Self.name(of: group.day))
                            ForEach(Self.merged(group.entries), id: \.entry.url) { row in
                                let entry = row.entry
                                PageRow(
                                    icon: entry.url, title: entry.title.isEmpty ? entry.url.displayHost : entry.title, detail: entry.url.displayHost,
                                    trailing: entry.lastVisit.formatted(date: .omitted, time: .shortened)
                                ) { window.open(entry.url, in: $0) } delete: {
                                    entries?.removeAll { row.addresses.contains($0.url) }
                                    Task { for address in row.addresses { await browser.removeHistory(address) } }
                                }
                            }
                        }
                        if !reachedEnd, query.isEmpty, entries != nil { ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding().task { await loadMore() } }
                    }
                    .padding(.horizontal, Theme.margin).padding(.bottom, 24)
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

    /// Some sites change their address with everything the person does there. What looks the same in a row is shown once.
    private static func merged(_ entries: [HistoryEntry]) -> [(entry: HistoryEntry, addresses: [URL])] {
        var result: [(entry: HistoryEntry, addresses: [URL])] = []
        for entry in entries {
            if let last = result.last, !entry.title.isEmpty, last.entry.title == entry.title, last.entry.url.host() == entry.url.host() {
                result[result.count - 1].addresses.append(entry.url)
            } else {
                result.append((entry, [entry.url]))
            }
        }
        return result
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
            Notice(
                symbol: "bookmark", title: query.isEmpty ? "No bookmarks yet" : "No matches",
                text: query.isEmpty ? "Press \(Command.bookmark.combo?.symbols ?? "⌘D") on a page you want to keep." : "Try fewer or different words.")
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(folders, id: \.name) { folder in
                        GroupTitle(folder.name ?? "Bookmarks")
                        ForEach(folder.items) { bookmark in
                            PageRow(icon: bookmark.url, title: bookmark.title, detail: bookmark.url.displayHost) { window.open(bookmark.url, in: $0) } delete: { browser.remove(bookmark) }
                        }
                    }
                }
                .padding(.horizontal, Theme.margin).padding(.bottom, 24)
            }
        }
    }
}

private struct ReadingList: View {
    let window: WindowModel
    let query: String
    @Environment(Browser.self) private var browser

    var body: some View {
        let found = browser.savedPages.filter { page in
            query.isEmpty || [page.title, page.url.absoluteString].contains { $0.localizedCaseInsensitiveContains(query) }
        }
        if found.isEmpty {
            Notice(
                symbol: "book", title: query.isEmpty ? "Nothing to read yet" : "No matches",
                text: query.isEmpty ? "Press \(Command.saveForLater.combo?.symbols ?? "⌥⌘S") on a page to read it later, even without a connection." : "Try fewer or different words.")
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    group("To Read", found.filter { !$0.isRead })
                    group("Read", found.filter(\.isRead))
                }
                .padding(.horizontal, Theme.margin).padding(.bottom, 24)
            }
        }
    }

    @ViewBuilder private func group(_ title: String, _ pages: [SavedPage]) -> some View {
        if !pages.isEmpty {
            GroupTitle(title)
            ForEach(pages) { page in
                let hasCopy = browser.copies.ids.contains(page.id)
                PageRow(icon: page.url, title: page.title, detail: page.url.displayHost, trailing: hasCopy ? "Saved offline" : "", extras: extras(page, hasCopy)) { target in
                    window.open(page.url, in: target)
                    browser.mark(page, isRead: true)
                } delete: {
                    browser.remove(page)
                }
            }
        }
    }

    private func extras(_ page: SavedPage, _ hasCopy: Bool) -> [(name: String, run: () -> Void)] {
        var items: [(name: String, run: () -> Void)] = [(page.isRead ? "Mark as Unread" : "Mark as Read", { browser.mark(page, isRead: !page.isRead) })]
        if hasCopy {
            items.append(("Open the Saved Copy", {
                let tab = window.open(page.url, in: .newTab)
                browser.mark(page, isRead: true)
                Task { await tab.openSavedCopy() }
            }))
        }
        return items
    }
}

private struct MacList: View {
    let window: WindowModel
    let query: String
    @Environment(Browser.self) private var browser

    var body: some View {
        if browser.otherMacs.isEmpty {
            Notice(
                symbol: "laptopcomputer", title: "No other Macs",
                text: browser.sync.account == nil ? "Sign in under Settings › Account and Sync to see tabs from your other Macs." : "Open Pontil on another Mac and sign in with the same account.")
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(browser.otherMacs) { mac in
                        GroupTitle(mac.name)
                        ForEach(mac.tabs.filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) || $0.url.absoluteString.localizedCaseInsensitiveContains(query) }, id: \.self) { item in
                            PageRow(icon: item.url, title: item.title, detail: item.url.displayHost, open: { window.open(item.url, in: $0) }, delete: nil)
                        }
                    }
                }
                .padding(.horizontal, Theme.margin).padding(.bottom, 24)
            }
        }
    }
}
