import Foundation

/// A label written before its part has grown in points at nothing for a few seconds (seen in 3 of 44 policy-eval answers): the
/// model labels a step-2 part in the beat after the stage. The label moves to the beat that brings its part in (part `step` k
/// appears with the k-th beat after the stage beat), or to the last beat when the answer is shorter than that.
public enum LabelStepRepair {
    public static func apply(_ beats: [Beat], stageBeat: Int, parts: [StagePartMotion]) -> [Beat] {
        var step: [String: Int] = [:]
        for part in parts { if let name = part.name?.lowercased(), let k = part.step, k > 0 { step[name] = k } }
        guard !step.isEmpty, stageBeat < beats.count else { return beats }
        var out = beats
        for b in beats.indices where b > stageBeat || b == stageBeat {
            var kept: [Mark] = []
            for mark in out[b].marks {
                guard mark.kind == "label3d", let name = mark.partName?.lowercased(), let k = step[name] else { kept.append(mark); continue }
                let target = min(stageBeat + k, beats.count - 1)
                if target > b { out[target].marks.append(mark) } else { kept.append(mark) }
            }
            out[b].marks = kept
        }
        return out
    }
}
