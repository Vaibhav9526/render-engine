import Foundation

/// A model that builds "step by step" sometimes writes a further `stage3d` mark in each later beat with the parts it adds,
/// instead of one stage with `step` values. Only the first stage is drawn, so those parts (and the labels that name them)
/// were silently dropped. Their parts are folded into the first stage, each one stepped by the beat that brought it in.
public enum StageMergeRepair {
    public static func apply(_ beats: [Beat]) -> [Beat] {
        guard let first = beats.firstIndex(where: { $0.marks.contains { $0.kind == "stage3d" } }) else { return beats }
        var out = beats
        guard let mi = out[first].marks.firstIndex(where: { $0.kind == "stage3d" }) else { return beats }
        var stage = out[first].marks[mi]
        var parts = stage.parts ?? []
        var names = Set(parts.compactMap { $0.name?.lowercased() })
        for b in out.indices where b > first {
            for m in out[b].marks where m.kind == "stage3d" {
                for var p in m.parts ?? [] {
                    if let n = p.name?.lowercased() { if names.contains(n) { continue }; names.insert(n) }
                    if (p.step ?? 0) == 0 { p.step = b - first }
                    parts.append(p)
                }
            }
            out[b].marks.removeAll { $0.kind == "stage3d" }
        }
        stage.parts = parts
        out[first].marks[mi] = stage
        return out
    }
}

/// A ring of piers, windows or columns is written as `pos` out at the ring radius with an empty `around.offset`; the copies then
/// turn about that spot and the ring collapses into one part. The radius moves from `pos` into the offset, the part to the axis.
public enum RingRepair {
    public static func apply(_ parts: [StagePartMotion]) -> [StagePartMotion] {
        parts.map { part in
            guard var shape = part.shape, var around = shape.around, var pos = part.pos, pos.count == 3,
                  (around.axis ?? [0, 1, 0]) == [0, 1, 0], (around.offset ?? []).allSatisfy({ $0 == 0 }) else { return part }
            let radius = hypot(pos[0], pos[2])
            guard radius > 0.3 else { return part }
            around.offset = [Float(radius), 0, 0]
            shape.around = around
            pos[0] = 0; pos[2] = 0
            var fixed = part
            fixed.shape = shape
            fixed.pos = pos
            return fixed
        }
    }
}
