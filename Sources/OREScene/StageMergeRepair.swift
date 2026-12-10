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
        /// The outer radius of the round bodies (cylinders, tubes) at height `y`: where a ring of piers or windows belongs.
        func bodyRadius(at y: Float) -> Float? {
            parts.compactMap { part -> Float? in
                guard ["cyl", "tube"].contains(part.kind), part.shape?.around == nil, let r = part.shape?.r, let pos = part.pos, pos.count == 3 else { return nil }
                let half = (part.shape?.h ?? 0) / 2
                return abs(Float(pos[1]) - y) <= half + 0.01 ? r : nil
            }.max()
        }
        return parts.map { part in
            guard var shape = part.shape, var around = shape.around, var pos = part.pos, pos.count == 3,
                  (around.axis ?? [0, 1, 0]) == [0, 1, 0], (around.offset ?? []).allSatisfy({ $0 == 0 }) else { return part }
            var radius = Float(hypot(pos[0], pos[2]))
            // At the axis with no offset every copy lands on the same spot: put the ring on the body it belongs to.
            if radius <= 0.3 { guard let body = bodyRadius(at: Float(pos[1])) else { return part }; radius = body }
            around.offset = [radius, 0, 0]
            shape.around = around
            pos[0] = 0; pos[2] = 0
            var fixed = part
            fixed.shape = shape
            fixed.pos = pos
            return fixed
        }
    }
}
