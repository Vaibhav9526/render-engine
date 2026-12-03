import Foundation

public struct PacingRules {
    public var slowest = 0.8      // pace below this only when the voice is shorter than the drawing (rushing)
    public var fastest = 1.4      // never draw slower than 1.4x natural; spare time becomes a rest
    public var floor = 0.3        // even when rushing, never collapse strokes into pop-ins
    public init() {}
}

public struct PlannedMark: Equatable {
    public var index: Int
    public var start: Double      // seconds from the start of the line
    public var duration: Double   // scaled drawing time
}

public struct LinePlan: Equatable {
    public var marks: [PlannedMark]
    public var pace: Double
    /// Time left at the end of the line after the last mark finishes (a rest, not stretched strokes).
    public var rest: Double
}

/// Spreads a beat's marks across its spoken line. No word anchoring: only the line's start and end matter.
public enum LinePlanner {
    public static func plan(_ marks: [Mark], lineDuration: Double, rules: PacingRules = PacingRules()) -> LinePlan {
        guard !marks.isEmpty else { return LinePlan(marks: [], pace: 1, rest: max(0, lineDuration)) }
        var natural = 0.0
        for (i, m) in marks.enumerated() { natural += i == marks.count - 1 ? m.duration : m.advance }
        natural = max(natural, 0.001)
        let ratio = lineDuration / natural
        let pace = ratio >= rules.slowest ? min(ratio, rules.fastest) : max(ratio, rules.floor)
        var t = 0.0
        var planned: [PlannedMark] = []
        for (i, m) in marks.enumerated() {
            planned.append(PlannedMark(index: i, start: t, duration: m.duration * pace))
            t += m.advance * pace
        }
        let end = (planned.last?.start ?? 0) + (planned.last?.duration ?? 0)
        return LinePlan(marks: planned, pace: pace, rest: max(0, lineDuration - end))
    }
}
