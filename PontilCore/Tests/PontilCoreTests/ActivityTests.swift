import Foundation
import Testing

@testable import PontilCore

struct ActivityTests {
    private let megabyte: Int64 = 1_048_576

    private func report(pages: [ActivityReport.Page], isEveryProcessKnown: Bool = true, graphics: Int64? = 41_943_040) -> ActivityReport {
        ActivityReport(
            date: Date(timeIntervalSince1970: 1_798_761_600), version: "1.0.0", system: "26.2", parts: [.init(kind: .app, memory: 150 * megabyte, processor: 0.012), .init(kind: .graphics, memory: graphics)],
            isEveryProcessKnown: isEveryProcessKnown, pages: pages, blocksAds: true, lists: [.init("EasyList", 60), .init("EasyPrivacy", 40), .init("Your own rules", nil)], compiledLists: 4, blockedSinceStart: 12,
            servers: [.init("ads.example", 9), .init("track.example", 3)])
    }

    @Test func sharedProcessesCountOnce() {
        let report = report(pages: [
            .init(title: "One", site: "example.com", isAwake: true, process: 7, memory: 100 * megabyte, processor: 0.5, blocked: 3),
            .init(title: "Two", site: "example.com", isAwake: true, process: 7, memory: 100 * megabyte, blocked: 4),
            .init(title: "Three", site: "example.org", isAwake: true, process: 8, memory: 50 * megabyte),
            .init(title: "Four", site: "example.net", isAwake: false),
        ])
        #expect(report.pageProcessCount == 2 && report.pageMemory == 150 * megabyte)
        #expect(report.totalMemory == 340 * megabyte)
        #expect(report.awake.count == 3 && report.asleep.count == 1)
        #expect(report.blockedOnPages == 7 && report.rules == 100)
        #expect(!report.isIncomplete && !report.coverage.contains("higher"))
    }

    /// A gap must never look like a zero.
    @Test func saysWhatIsMissing() {
        let page = ActivityReport.Page(title: "One", site: "example.com", isAwake: true)
        let gap = report(pages: [page], isEveryProcessKnown: false, graphics: nil)
        #expect(gap.isIncomplete && gap.pageMemory == nil && gap.totalMemory == 150 * megabyte)
        #expect(gap.coverage.contains("higher") && gap.coverage.contains("not included"))
        #expect(gap.text().contains("Not measured") && gap.text().contains("Not counted yet"))
        // Without an open page there is nothing to miss.
        let empty = report(pages: [])
        #expect(empty.pageMemory == 0 && !empty.isIncomplete && !empty.text().contains("Open pages"))
    }

    @Test func writesAReceipt() throws {
        let long = String(repeating: "A very long title ", count: 9)
        let text = report(pages: [
            .init(title: long, site: "example.com", isAwake: true, process: 7, memory: 100 * megabyte, processor: 0.5, blocked: 3),
            .init(title: "My bank", site: "bank.example", isPrivate: true, isAwake: true, process: 8, memory: 50 * megabyte),
        ]).text(timeZone: try #require(TimeZone(identifier: "UTC")))
        #expect(text.contains("Pontil 1.0.0 on macOS 26.2") && text.contains("EasyList") && text.contains("ads.example") && text.contains("2027"))
        // Names from private windows stay out.
        #expect(text.contains("Private tab") && !text.contains("My bank") && !text.contains("bank.example"))
        #expect(text.split(separator: "\n").allSatisfy { $0.count <= 72 })
        let total = try #require(text.split(separator: "\n").first { $0.hasPrefix("Total") })
        #expect(total.count == 72 && total.contains("340"))
    }
}
