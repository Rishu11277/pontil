import AppKit
import PontilCore
import Testing

@testable import Pontil

extension BrowserTests {
    @Test func activityMeasuresRealProcesses() async throws {
        let window = try await newWindow(), hidden = try await newWindow(isPrivate: true)
        defer {
            close(hidden)
            close(window)
        }
        let first = window.open(page("notes.html"), in: .newTab)
        try await loaded(first, "Notes")
        let second = window.open(page("calendar.html"), in: .newTab)
        try await loaded(second, "Calendar")
        let secret = hidden.open(page("basic.html"), in: .newTab)
        try await loaded(secret, "Basic")

        let activity = Activity.shared
        await activity.refresh()
        try await Task.sleep(for: .milliseconds(200))
        await activity.refresh()
        let report = try #require(activity.report)
        let app = try #require(report.parts.first { $0.kind == .app })
        #expect((app.memory ?? 0) > 10_000_000 && app.processor != nil)
        let open = try #require(report.pages.first { $0.id == first.id })
        #expect(open.isAwake && open.process != nil && (open.memory ?? 0) > 1_000_000)
        #expect(report.totalMemory > (app.memory ?? 0))
        let unnamed = try #require(report.pages.first { $0.id == secret.id })
        #expect(unnamed.title.isEmpty && unnamed.site.isEmpty && unnamed.name == "Private tab")
        #expect(!report.text().contains("Basic") && report.text().contains("Notes"))

        first.sleep()
        await activity.refresh()
        let asleep = try #require(activity.report?.pages.first { $0.id == first.id })
        #expect(!asleep.isAwake && asleep.memory == nil && asleep.process == nil)

        // It only measures while its window is open.
        ActivityWindow.show()
        let panel = try #require(NSApp.windows.first { $0.title == "Activity" })
        let before = activity.report?.date
        try await until("the numbers move") { activity.report?.date != before }
        panel.close()
        try await Task.sleep(for: .milliseconds(300))
        let last = activity.report?.date
        try await Task.sleep(for: .milliseconds(2_500))
        #expect(activity.report?.date == last)
    }
}
