import Foundation
import OREScene

/// A sentence that has been synthesized: how long it plays and when each word begins (seconds from the sentence start).
public struct SynthesizedLine: Equatable {
    public var text: String
    public var duration: Double
    public var wordOffsets: [Double]
    public init(text: String, duration: Double, wordOffsets: [Double]) {
        self.text = text; self.duration = duration; self.wordOffsets = wordOffsets
    }
}

public struct ScheduledLine: Equatable {
    public var index: Int
    public var start: Double
    public var end: Double
    /// Silence before this line (0 when its audio was ready before the previous line ended).
    public var gap: Double
    public var wordTimes: [Double]
}

/// Back to back playback. Every sentence is requested the moment its text is known, so a sentence starts at the end of
/// the previous one if its audio is ready by then, and otherwise as soon as it is. No fixed pause between sentences.
public enum Gapless {
    public static func schedule(lines: [SynthesizedLine], readyAt: [Double], firstAllowedStart: Double = 0) -> [ScheduledLine] {
        precondition(lines.count == readyAt.count)
        var out: [ScheduledLine] = []
        var previousEnd = firstAllowedStart
        for (i, line) in lines.enumerated() {
            let start = max(readyAt[i], previousEnd)
            let gap = i == 0 ? 0 : start - previousEnd
            let end = start + line.duration
            out.append(ScheduledLine(index: i, start: start, end: end, gap: gap, wordTimes: line.wordOffsets.map { start + $0 }))
            previousEnd = end
        }
        return out
    }

    /// When a line's audio becomes ready: the time its text arrived plus the synthesis latency.
    public static func readyTimes(textArrivedAt: [Double], synthesisLatency: [Double]) -> [Double] {
        zip(textArrivedAt, synthesisLatency).map { $0 + $1 }
    }

    /// Evenly weighted word starts by character length, for providers that give no word timestamps.
    public static func estimatedWordOffsets(_ text: String, duration: Double) -> [Double] {
        let words = text.split(whereSeparator: { $0.isWhitespace })
        let total = max(1, words.reduce(0) { $0 + $1.count })
        var t = 0.0
        return words.map { w in defer { t += duration * Double(w.count) / Double(total) }; return t }
    }
}
