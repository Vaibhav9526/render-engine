import Foundation

/// A line in the app log (stderr, which the launcher redirects to the assistant log) and, for tests, an in-memory sink.
/// Repeated identical messages are written once, because scenes are rebuilt for every beat.
public enum ORELog {
    private static let lock = NSLock()
    private static var seen: Set<String> = []
    private static var captured: [String]?

    public static func note(_ message: String, once: Bool = true) {
        lock.lock()
        if once, !seen.insert(message).inserted { lock.unlock(); return }
        if captured != nil { captured?.append(message); lock.unlock(); return }
        lock.unlock()
        FileHandle.standardError.write(Data(("ore: " + message + "\n").utf8))
    }

    /// Runs `body` with log lines collected instead of printed, and returns them. Used by tests.
    public static func capture(_ body: () -> Void) -> [String] {
        lock.lock(); captured = []; seen = []; lock.unlock()
        body()
        lock.lock()
        defer { captured = nil; seen = []; lock.unlock() }
        return captured ?? []
    }
}

/// Named instants of one question, in seconds since the key went up: where the time between the person letting go and the
/// first sound and ink actually goes.
public struct TurnTimeline: Equatable {
    public enum Mark: String, CaseIterable {
        case keyUp, sttCommit, modelStart, firstDelta, firstBeat, firstAudio, firstInk
    }

    public private(set) var times: [Mark: Double] = [:]

    public init() {}

    /// Records the first time a mark happens; later calls with the same mark are ignored.
    public mutating func mark(_ mark: Mark, at time: Double) {
        if times[mark] == nil { times[mark] = time }
    }

    public subscript(_ mark: Mark) -> Double? { times[mark] }

    /// Time from one mark to another, when both happened.
    public func gap(from a: Mark, to b: Mark) -> Double? {
        guard let x = times[a], let y = times[b] else { return nil }
        return y - x
    }

    public var summary: String {
        let parts = Mark.allCases.compactMap { mark in times[mark].map { "\(mark.rawValue)=\(Int(($0 * 1000).rounded()))ms" } }
        return "turn timeline: " + parts.joined(separator: " ")
    }

    /// Budgets, in seconds, for the work that is ours (not the model's or the voice's). `ore turn-latency` asserts them against a
    /// model with fake delays.
    public enum Budget {
        /// The model's first text to the first beat being parsed.
        public static let firstDeltaToFirstBeat = 0.060
        /// The first beat to the first ink being scheduled (scene build), with the model and voice faked away.
        public static let firstBeatToFirstInk = 0.150
        /// The key going up to the model call being issued, minus the time speech-to-text itself needs.
        public static let keyUpToModelStartOverhead = 0.050
    }
}

/// A timeline several callbacks can write to (main thread, voice and model tasks).
public final class TurnClock {
    private let lock = NSLock()
    private var timeline = TurnTimeline()
    private var origin: Double
    private let clock: () -> Double

    public init(now: @escaping () -> Double = { ProcessInfo.processInfo.systemUptime }) {
        clock = now
        origin = now()
    }

    public func mark(_ mark: TurnTimeline.Mark) {
        lock.lock()
        let first = timeline[mark] == nil
        timeline.mark(mark, at: clock() - origin)
        let text = timeline.summary
        lock.unlock()
        // One line per turn is enough for the log: print the whole timeline at the first sound and at the first ink.
        if first, mark == .firstInk || mark == .firstAudio { ORELog.note(text, once: false) }
    }

    public var snapshot: TurnTimeline { lock.lock(); defer { lock.unlock() }; return timeline }
}
