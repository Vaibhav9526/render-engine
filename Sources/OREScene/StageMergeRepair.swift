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

/// Models often write `pos` as the BASE of a stacked part while the renderer uses its CENTRE, so a ring meant to sit on a wall
/// floats half a height above it (the live Colosseum: attic at y 4.8 over a wall centred at 0, 4.8 tall). A plain upright part
/// (no rotation, no motion) whose bottom hangs above the top of a part it overlaps from above, by less than its own height, is
/// lowered onto that part. Parts that float on purpose (planets, electrons, particles, anything moving) are left alone.
public enum ContactRepair {
    /// Height and horizontal half extents of simple upright shapes, or nil when the shape is not simple.
    static func extent(_ p: StagePartMotion) -> (half: Float, rx: Float, rz: Float)? {
        guard (p.rot ?? []).allSatisfy({ $0 == 0 }), p.shape?.axis == nil, p.shape?.copies == nil else { return nil }
        let s = p.shape, st = p.shape?.stretch ?? [1, 1, 1]
        let sx = st.count > 0 ? st[0] : 1, sy = st.count > 1 ? st[1] : 1, sz = st.count > 2 ? st[2] : 1
        if let around = s?.around {   // a ring of copies round the vertical axis: its height is one copy's, its reach the ring's
            guard (around.axis ?? [0, 1, 0]) == [0, 1, 0], let off = around.offset, off.count == 3, let h = RingStackRepair.height(p) else { return nil }
            let reach = hypot(off[0], off[2]) + (s?.d ?? 0)
            return (h * sy / 2, reach * sx, reach * sz)
        }
        switch p.kind {
        case "cyl", "cylinder", "cone", "frustum", "tube":
            guard let r = s?.r, let h = s?.h else { return nil }
            let wide = max(r, s?.top ?? r)
            return (h * sy / 2, wide * sx, wide * sz)
        case "box", "roundedbox":
            if let v = s?.size, v.count >= 3 { return (v[1] * sy / 2, v[0] * sx / 2, v[2] * sz / 2) }
            guard let w = s?.w, let h = s?.h, let d = s?.d else { return nil }
            return (h * sy / 2, w * sx / 2, d * sz / 2)
        default: return nil
        }
    }

    public static func apply(_ parts: [StagePartMotion]) -> (parts: [StagePartMotion], moved: [String]) {
        var out = parts, moved: [String] = []
        func moves(_ p: StagePartMotion) -> Bool {
            (p.spin?.contains { $0 != 0 } ?? false) || (p.bob ?? 0) != 0 || !(p.loop ?? []).isEmpty || !(p.pose ?? []).isEmpty
        }
        // Lowest first, so a part's support has already been seated when the part is checked.
        for i in out.indices.sorted(by: { (out[$0].pos?[1] ?? 0) < (out[$1].pos?[1] ?? 0) }) {
            guard !moves(out[i]), let e = extent(out[i]), let pos = out[i].pos, pos.count == 3 else { continue }
            let bottom = Float(pos[1]) - e.half
            // The highest top among parts below it that it overlaps horizontally and does not already touch.
            var support: Float?
            for j in out.indices where j != i {
                guard let f = extent(out[j]), let q = out[j].pos, q.count == 3 else { continue }
                let overlap = abs(Float(pos[0] - q[0])) < e.rx + f.rx && abs(Float(pos[2] - q[2])) < e.rz + f.rz
                let top = Float(q[1]) + f.half
                guard overlap, top <= bottom + 1e-4, Float(q[1]) < Float(pos[1]) else { continue }
                support = max(support ?? -.infinity, top)
            }
            guard let top = support else { continue }
            let gap = bottom - top
            if gap > 0.02 * e.half * 2, gap <= 2 * e.half {
                out[i].pos![1] -= Double(gap)
                moved.append(out[i].name ?? "part \(i + 1)")
            }
        }
        return (out, moved)
    }
}


/// Storeys written as rings of the same bay (arcades, window rows, colonnades) often all come without a height of their own, so they
/// pile up in one band. Parts that share a ring (same count and radius round the vertical axis) and the same height are stacked
/// upward in the order written, each resting on the one before.
public enum RingStackRepair {
    static func height(_ p: StagePartMotion) -> Float? {
        if let pts = p.shape?.points, pts.count >= 3 {
            let ys = pts.compactMap { $0.count > 1 ? $0[1] : nil }
            return (ys.max() ?? 0) - (ys.min() ?? 0)
        }
        if let v = p.shape?.size, v.count >= 3 { return v[1] }
        return p.shape?.h
    }

    public static func apply(_ parts: [StagePartMotion]) -> (parts: [StagePartMotion], stacked: [String]) {
        var out = parts, stacked: [String] = []
        func ring(_ p: StagePartMotion) -> String? {
            guard let a = p.shape?.around, (a.axis ?? [0, 1, 0]) == [0, 1, 0], let o = a.offset, o.count == 3 else { return nil }
            return "\(a.n)|\(Int((hypot(o[0], o[2]) * 100).rounded()))"
        }
        var groups: [String: [Int]] = [:]
        for i in out.indices { if let key = ring(out[i]), height(out[i]) != nil { groups[key, default: []].append(i) } }
        for (_, members) in groups where members.count >= 2 {
            let ys = members.map { out[$0].pos?[1] ?? 0 }
            guard Set(ys.map { Int(($0 * 100).rounded()) }).count == 1 else { continue }   // they already have heights of their own
            var floor = Float(ys[0]) - (height(out[members[0]]) ?? 0) / 2
            for i in members {
                let st = out[i].shape?.stretch, sy = (st?.count ?? 0) > 1 ? st![1] : 1
                let h = (height(out[i]) ?? 0) * sy
                var pos = out[i].pos ?? [0, 0, 0]
                pos[1] = Double(floor + h / 2)
                out[i].pos = pos
                floor += h
                stacked.append(out[i].name ?? "part \(i + 1)")
            }
        }
        return (out, stacked)
    }
}
