import CoreGraphics

/// Where a tag (or name pill) of a given size goes around its target so it never covers screen text.
/// Pure geometry: twelve candidate spots (above, below, left and right at two distances, plus the four corners),
/// each kept on the canvas, scored by how much of the busy text they would cover.
public enum TagPlacement {
    public static let margin: CGFloat = 6

    /// The twelve candidate origins (top-left of the tag), in preference order. `target` is the thing being named: the
    /// tag sits outside it. Candidates are clamped onto the canvas.
    public static func candidates(size: CGSize, target: CGRect, canvas: CGSize) -> [CGPoint] {
        let near: CGFloat = 12, far: CGFloat = 40
        var out: [CGPoint] = []
        for gap in [near, far] {
            out.append(CGPoint(x: target.midX - size.width / 2, y: target.minY - gap - size.height))      // above
            out.append(CGPoint(x: target.midX - size.width / 2, y: target.maxY + gap))                    // below
            out.append(CGPoint(x: target.minX - gap - size.width, y: target.midY - size.height / 2))      // left
            out.append(CGPoint(x: target.maxX + gap, y: target.midY - size.height / 2))                   // right
        }
        out.append(CGPoint(x: target.minX - near - size.width, y: target.minY - near - size.height))      // corners
        out.append(CGPoint(x: target.maxX + near, y: target.minY - near - size.height))
        out.append(CGPoint(x: target.minX - near - size.width, y: target.maxY + near))
        out.append(CGPoint(x: target.maxX + near, y: target.maxY + near))
        return out.map { clamp($0, size: size, canvas: canvas) }
    }

    /// The best origin: least covered busy area, then the earliest (closest, above first) candidate.
    /// Never covers the target itself when any other spot exists.
    public static func origin(size: CGSize, target: CGRect, busy: [CGRect], canvas: CGSize) -> CGPoint {
        let spots = candidates(size: size, target: target, canvas: canvas)
        var best = spots[0]
        var bestScore = CGFloat.infinity
        for spot in spots {
            let rect = CGRect(origin: spot, size: size)
            var cost = busy.reduce(CGFloat(0)) { $0 + overlapArea(rect, $1) }
            // A candidate squeezed back onto the target by the canvas edge is the worst kind of spot.
            cost += overlapArea(rect, target.insetBy(dx: -1, dy: -1)) * 4
            if cost < bestScore - 0.5 { best = spot; bestScore = cost }
        }
        return best
    }

    public static func overlapArea(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let i = a.intersection(b)
        return i.isNull ? 0 : i.width * i.height
    }

    private static func clamp(_ p: CGPoint, size: CGSize, canvas: CGSize) -> CGPoint {
        let maxX = max(margin, canvas.width - size.width - margin)
        let maxY = max(margin, canvas.height - size.height - margin)
        return CGPoint(x: min(max(p.x, margin), maxX), y: min(max(p.y, margin), maxY))
    }
}
