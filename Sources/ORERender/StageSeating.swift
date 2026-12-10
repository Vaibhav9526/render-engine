import Foundation
import OREScene
import simd

/// No unexplained floating pieces: a still part whose real built bounds touch nothing is moved onto the part it plainly belongs to.
/// Measured on the built meshes (blobs, lathes, rings of copies, extrusions), not on the numbers the model wrote: the live held-out
/// run left a snail's head beside its body, a pineapple above its leaves and a grinder's crank over its body. Moving, parented and
/// purposely separate parts (anything with a motion, or far from everything) are left where the model put them.
enum StageSeating {
    struct Box { var low: SIMD3<Float>; var high: SIMD3<Float> }

    static func bounds(_ part: StagePart) -> Box? {
        let source = StageRepair.apply(part).part
        let built = StageGenerators.build(source)
        guard built.mesh.vertices.count >= 18 else { return nil }
        let transform = Mat.translation(source.pos ?? .zero) * Mat.rotation((source.rot ?? .zero) * (.pi / 180)) * Mat.scale(StageGenerators.uniform(source))
        var low = SIMD3<Float>(repeating: .infinity), high = -low
        let v = built.mesh.vertices
        for i in stride(from: 0, to: v.count, by: 6) {
            let p = transform * SIMD4(v[i], v[i + 1], v[i + 2], 1)
            low = simd_min(low, SIMD3(p.x, p.y, p.z)); high = simd_max(high, SIMD3(p.x, p.y, p.z))
        }
        return low.x.isFinite ? Box(low: low, high: high) : nil
    }

    /// Gap between two boxes along each axis (0 where they overlap on that axis).
    static func gap(_ a: Box, _ b: Box) -> SIMD3<Float> { simd_max(simd_max(b.low - a.high, a.low - b.high), .zero) }

    static func seat(_ parts: [StagePart]) -> (parts: [StagePart], moved: [String]) {
        guard parts.count >= 2 else { return (parts, []) }
        var out = parts
        var boxes = parts.map(bounds)
        let all = boxes.compactMap { $0 }
        guard let first = all.first else { return (parts, []) }
        let model = all.dropFirst().reduce(first) { Box(low: simd_min($0.low, $1.low), high: simd_max($0.high, $1.high)) }
        let size = simd_length(model.high - model.low)
        let touch = 0.03 * size   // a sliver of air (a bird on its perch) is not floating; only a visible gap is
        func still(_ p: StagePart) -> Bool {
            let quiet = (p.actions ?? []).isEmpty && (p.loops ?? []).isEmpty
            return p.parent == nil && quiet && (p.pose ?? []).isEmpty
        }
        var moved: [String] = []
        let order = out.indices.sorted { (boxes[$0]?.low.y ?? 0) < (boxes[$1]?.low.y ?? 0) }
        for i in order {
            guard still(out[i]), let me = boxes[i] else { continue }
            let others = out.indices.filter { $0 != i }.compactMap { j in boxes[j].map { (j, $0) } }
            if others.contains(where: { simd_reduce_max(gap(me, $0.1)) <= touch }) { continue }   // already touching something
            let own = simd_reduce_max(me.high - me.low)
            var shift: SIMD3<Float>?
            // 1. Resting on something below it (overlapping it from above): drop straight down.
            let below = others.filter { _, b in b.high.y <= me.low.y + touch && gap(me, b).x <= touch && gap(me, b).z <= touch }
            if let top = below.map({ $0.1.high.y }).max(), me.low.y - top <= max(own, 0.25 * (model.high.y - model.low.y)) {
                shift = SIMD3(0, top - me.low.y, 0)
            } else if ["blob", "sphere", "capsule"].contains(out[i].kind),
                      let (_, near) = others.min(by: { simd_length(gap(me, $0.1)) < simd_length(gap(me, $1.1)) }),
                      own < simd_reduce_max(near.high - near.low) {
                // 2. A small round or soft part just beside a bigger one (a head off a body): close the gap toward it.
                let g = gap(me, near)
                if simd_length(g) <= own {   // within one of its own sizes: it belongs to that neighbour
                    let sx: Float = me.low.x > near.high.x ? -1 : 1
                    let sy: Float = me.low.y > near.high.y ? -1 : 1
                    let sz: Float = me.low.z > near.high.z ? -1 : 1
                    shift = g * SIMD3<Float>(sx, sy, sz)
                }
            }
            guard let d: SIMD3<Float> = shift, simd_length(d) > touch else { continue }
            let at: SIMD3<Float> = out[i].pos ?? SIMD3<Float>(repeating: 0)
            out[i].pos = at + d
            boxes[i] = Box(low: me.low + d, high: me.high + d)
            moved.append(out[i].name ?? "part \(i + 1)")
        }
        return (out, moved)
    }
}
