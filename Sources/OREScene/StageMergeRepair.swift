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
            // A rim with no orientation inherits the axis of spokes that meet its radius.
            if part.kind == "torus", part.rot == nil, part.shape?.axis == nil,
               let center = part.pos, let radius = part.shape?.r {
                for spoke in parts where spoke.pos == center && spoke.kind == "cyl" && spoke.rot == nil {
                    guard let radial = spoke.shape?.around, radial.n >= 3, let axis = radial.axis,
                          let offset = radial.offset, offset.count == 3, let height = spoke.shape?.h else { continue }
                    let distance = sqrt(offset.reduce(Float.zero) { $0 + $1 * $1 })
                    if abs(abs(radius - distance) - height / 2) < 0.001 {
                        var rim = part
                        rim.shape?.axis = axis
                        return rim
                    }
                }
            }
            // A thin rod whose two ends match concentric surfaces runs radially, even if given the array axis.
            if part.kind == "cyl", part.rot == nil, let shape = part.shape, let ring = shape.around,
               ring.n >= 3, let axis = ring.axis, axis.count == 3, shape.axis == axis,
               let offset = ring.offset, offset.count == 3, let height = shape.h, let width = shape.r,
               height > width * 8, let center = part.pos,
               abs(zip(axis, offset).reduce(Float.zero) { $0 + $1.0 * $1.1 }) < 0.001 {
                let distance = sqrt(offset.reduce(Float.zero) { $0 + $1 * $1 })
                let inner = distance - height / 2, outer = distance + height / 2
                let peers = parts.filter { $0.pos == center && $0.shape?.around == nil && $0.shape?.axis == axis }
                if inner > 0, peers.contains(where: { $0.kind == "cyl" && abs(($0.shape?.r ?? 0) - inner) <= width }),
                   peers.contains(where: { ($0.kind == "torus" || $0.kind == "tube") && abs(($0.shape?.inner ?? $0.shape?.r ?? 0) - outer) <= outer * 0.05 }) {
                    var fixed = part
                    fixed.shape?.axis = offset.map { $0 / distance }
                    return fixed
                }
            }
            guard var shape = part.shape, var around = shape.around, var pos = part.pos, pos.count == 3,
                  (around.offset ?? []).allSatisfy({ $0 == 0 }) else { return part }
            // A radial rod written at its midpoint must turn about the matching rim, not about itself.
            let axis = around.axis ?? [0, 1, 0]
            if part.kind == "cyl", around.n >= 3, let h = shape.h, h > 0, axis.count == 3,
               let axial = axis.firstIndex(where: { abs($0) == 1 }), axis.filter({ $0 != 0 }).count == 1 {
                for rim in parts where rim.kind == "tube" || rim.kind == "torus" {
                    guard let center = rim.pos, center.count == 3, let shell = rim.shape,
                          (shell.axis ?? [0, 1, 0]) == axis, let r = shell.inner ?? shell.r, r > 0 else { continue }
                    var offset = zip(pos, center).map { Float($0 - $1) }
                    let depth = offset[axial]
                    offset[axial] = 0
                    let distance = sqrt(offset.reduce(Float.zero) { $0 + $1 * $1 })
                    guard distance > 0, abs(depth) < r * 0.25,
                          abs(distance + h / 2 - r) <= r * 0.06 else { continue }
                    let direction = shape.axis ?? [0, 1, 0]
                    guard direction.count == 3, abs(zip(direction, offset).reduce(Float.zero) { $0 + $1.0 * $1.1 }) >= distance * 0.99 else { continue }
                    // Anchor the inner end at its original depth and the outer end at the rim's midplane.
                    let span = r - (distance - h / 2)
                    var rod = offset.map { $0 * span / distance }
                    rod[axial] = -depth
                    shape.axis = rod
                    shape.h = hypot(span, depth)
                    around.offset = offset.map { $0 * (r - span / 2) / distance }
                    around.offset?[axial] = depth / 2
                    shape.around = around
                    var fixed = part
                    fixed.pos = center
                    fixed.shape = shape
                    return fixed
                }
            }
            guard axis == [0, 1, 0] else { return part }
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
