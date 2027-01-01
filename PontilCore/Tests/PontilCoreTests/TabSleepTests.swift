import Testing

@testable import PontilCore

struct TabSleepTests {
    @Test func sleepsAfterTheChosenTime() {
        #expect(TabSleep.due([100, 1_900, 1_700], after: 30) == [1])
        #expect(TabSleep.due([100_000], after: 0).isEmpty)
        #expect(TabSleep.due([], after: 30).isEmpty)
    }

    @Test func manyTabsSleepSooner() {
        // Twelve tabs, each a minute older than the one before. The ten used last keep their time.
        let idle = (1...12).map { Double($0) * 60 }
        #expect(TabSleep.due(idle, after: 30) == [10, 11])
        #expect(TabSleep.due(idle.map { $0 / 10 }, after: 30).isEmpty)
        #expect(TabSleep.due(idle, after: 0).isEmpty)
    }

    @Test func littleMemoryDoesNotWait() {
        #expect(TabSleep.due([10, 30, 5_000], after: 0, isUrgent: true) == [1, 2])
    }
}
