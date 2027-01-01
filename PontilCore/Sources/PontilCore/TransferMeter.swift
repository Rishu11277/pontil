import Foundation

/// Works out how fast a download runs and how long it still takes. Feed it the size a few times a second.
public struct TransferMeter: Sendable {
    private struct Sample: Sendable {
        var time: Double
        var bytes: Int64
    }

    private var samples: [Sample] = []
    /// Long enough to stay calm on a shaky connection, short enough to notice a change.
    private static let span = 6.0

    public init() {}

    public mutating func add(_ bytes: Int64, at time: Double) {
        // Starting over, or a clock that was set back, makes the old samples useless.
        if let last = samples.last, bytes < last.bytes || time < last.time { samples = [] }
        samples.append(Sample(time: time, bytes: bytes))
        while samples.count > 2, samples[1].time <= time - Self.span { samples.removeFirst() }
    }

    /// Bytes each second.
    public var speed: Double {
        guard let first = samples.first, let last = samples.last, last.time - first.time >= 0.4 else { return 0 }
        return Double(last.bytes - first.bytes) / (last.time - first.time)
    }

    /// Nothing has arrived for a few seconds.
    public var isStalled: Bool {
        guard let first = samples.first, let last = samples.last else { return false }
        return last.time - first.time >= 4 && last.bytes == first.bytes
    }

    public func secondsLeft(received: Int64, expected: Int64) -> Double? {
        let speed = speed
        return speed > 0 && expected > received ? Double(expected - received) / speed : nil
    }

    /// “9 seconds left”, “3 minutes left”, “2 hours left”.
    public static func timeLeft(_ seconds: Double) -> String {
        func text(_ count: Int, _ unit: String) -> String { "\(count) \(unit)\(count == 1 ? "" : "s") left" }
        let seconds = Int(min(max(seconds, 1), 1_000_000_000).rounded(.up))
        if seconds < 60 { return text(seconds, "second") }
        if seconds < 3_570 { return text(max(1, Int((Double(seconds) / 60).rounded())), "minute") }
        if seconds < 84_600 { return text(max(1, Int((Double(seconds) / 3_600).rounded())), "hour") }
        return text(max(1, Int((Double(seconds) / 86_400).rounded())), "day")
    }
}
