import Foundation
import simd

/// A closed box casing hides everything inside it, so a label on an inner part pointed at nothing. A solid box that fully contains
/// another part is drawn as translucent glass (like the shell of the product's own cutaways), so the inner parts, and their labels,
/// stay visible. Boxes the model made translucent itself, and rotated boxes, are left alone.
public enum CasingRepair {
    static let glassOpacity: Float = 0.3

    public static func apply(_ parts: [StagePart]) -> [StagePart] {
        var out = parts
        for (i, outer) in parts.enumerated() {
            guard outer.kind.lowercased() == "box" || outer.kind.lowercased() == "rbox", outer.opacity == nil, outer.shape?.cutFacing != true, outer.shape?.clip == nil,
                  (outer.rot ?? .zero) == .zero, let box = StageRepair.approximateBounds(of: outer) else { continue }
            let center = outer.pos ?? .zero
            let low = center + box.low, high = center + box.high
            let enclosesSomething = parts.enumerated().contains { j, inner in
                guard j != i, inner.parent == nil || inner.parent != i + 1 else { return false }
                let c = inner.pos ?? .zero
                let reach = (StageRepair.approximateBounds(of: inner)?.high).map { simd_max($0, SIMD3(repeating: 0)) } ?? .zero
                let eps: Float = 0.001
                return c.x - reach.x >= low.x - eps && c.x + reach.x <= high.x + eps
                    && c.y - reach.y >= low.y - eps && c.y + reach.y <= high.y + eps
                    && c.z - reach.z >= low.z - eps && c.z + reach.z <= high.z + eps
            }
            if enclosesSomething { out[i].opacity = glassOpacity }
        }
        return out
    }
}
