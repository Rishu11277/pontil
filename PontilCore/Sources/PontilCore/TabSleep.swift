import Foundation

/// Decides which tabs go to sleep.
public enum TabSleep {
    /// This many hidden tabs may stay awake for as long as the person chose. Older ones sleep sooner.
    public static let recent = 10
    static let soon: TimeInterval = 300
    static let urgent: TimeInterval = 20

    /// `idle` says how long each hidden tab has been out of sight, in seconds. The result names their places in it.
    public static func due(_ idle: [TimeInterval], after minutes: Int, isUrgent: Bool = false) -> [Int] {
        if isUrgent { return idle.indices.filter { idle[$0] > urgent } }
        guard minutes > 0 else { return [] }
        let limit = TimeInterval(minutes) * 60
        let newestFirst = idle.indices.sorted { idle[$0] < idle[$1] }
        return newestFirst.enumerated().filter { idle[$0.element] > ($0.offset < recent ? limit : min(limit, soon)) }.map(\.element)
    }
}
