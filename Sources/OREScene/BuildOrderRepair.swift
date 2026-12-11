import Foundation

/// Clicky builds a model in the open, big to small: the body first, then the main parts, then details, then what moves
/// (decoded from the recordings: tower core, wings, tiers, crown, needle; clock backboard, drum, gears, pendulum). A model that
/// arrives with no `step` values at all appears in one piece, so its parts are given steps here, in the order the model listed
/// them (it lists the base first), with every moving part last. The steps are capped by the beats left to narrate them.
public enum BuildOrderRepair {
    public static let maxSteps = 3

    /// `labelSteps` holds the step of every part the narration labels (the beat that labels it, counted from the stage beat), so
    /// a labelled part appears exactly when it is named.
    public static func apply(_ parts: [StagePartMotion], beatsAfterStage: Int, labelSteps: [String: Int] = [:]) -> [StagePartMotion] {
        guard parts.count >= 8, beatsAfterStage >= 1, !parts.contains(where: { ($0.step ?? 0) > 0 }) else { return parts }
        func moves(_ p: StagePartMotion) -> Bool {
            (p.spin?.contains { $0 != 0 } ?? false) || (p.bob ?? 0) != 0 || !(p.loop ?? []).isEmpty || !(p.pose ?? []).isEmpty
        }
        let steps = min(maxSteps, beatsAfterStage)
        func labelled(_ p: StagePartMotion) -> Int? { p.name.flatMap { labelSteps[$0.lowercased()] } }
        let still = parts.indices.filter { !moves(parts[$0]) && labelled(parts[$0]) == nil }
        let moving = parts.indices.filter { moves(parts[$0]) && labelled(parts[$0]) == nil }
        var out = parts
        for index in parts.indices { if let k = labelled(parts[index]) { out[index].step = min(max(k, 0), steps) } }
        // The first 40 percent of the still parts is the body (step 0); the rest is spread over steps 1... in order.
        let body = max(1, Int((Double(still.count) * 0.4).rounded(.up)))
        let later = max(1, steps - (moving.isEmpty ? 0 : 1))
        for (rank, index) in still.enumerated() where rank >= body {
            out[index].step = min(later, 1 + (rank - body) * later / max(1, still.count - body))
        }
        for index in moving { out[index].step = steps }
        return out
    }
}
