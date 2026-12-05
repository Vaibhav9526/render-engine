import OREScene

/// Wires the pure `MarkDrawOn` curves into the ink renderer: which timeline entries use a non-linear draw-on, and the
/// reveal fraction the stroke map is drawn with. The stroke map reveals a stroke along its length (`progress` in the
/// shader), so feeding it the curve value is what makes capsule, underline, ring and marquee draw on exactly.
enum MarkReveal {
    /// Curves by timeline index; linear marks are left out.
    static func curves(_ timeline: [(Mark, InkTiming.Placement)]) -> [Int: MarkDrawOn.Curve] {
        var out: [Int: MarkDrawOn.Curve] = [:]
        for (mark, placement) in timeline {
            let curve = MarkDrawOn.curve(forKind: mark.kind)
            if curve != .linear { out[placement.index] = curve }
        }
        return out
    }

    /// The reveal fraction of a stroke at scene time `time`.
    static func fraction(_ curve: MarkDrawOn.Curve?, time: Double, start: Double, duration: Double) -> Float {
        guard let curve else { return duration > 0 ? Float(min(1, max(0, (time - start) / duration))) : 1 }
        return Float(MarkDrawOn.progress(curve, elapsed: time - start, duration: duration))
    }
}
