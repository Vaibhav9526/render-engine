import CoreGraphics
import Foundation
import OREScene
import simd

/// What the evaluation layer needs to know about a built stage: each part's REAL mesh bounds (not a box around its position) and
/// where it lands on screen. All of it comes from the generated meshes, the same data the label anchors use.
public struct PartMeasure {
    /// One-based part number, the number a `label3d` resolves to.
    public let id: Int
    /// Rest-pose world bounds of the part's mesh (the stage's own normalised units; only ratios mean anything).
    public let low: SIMD3<Float>
    public let high: SIMD3<Float>
    /// Convex hull of the part's projected mesh outline in canvas points (the canvas the measure was taken on).
    public let hull: [CGPoint]
    /// Is any other opaque part's surface between the eye and this part's centre?
    public let covered: Bool

    public init(id: Int, low: SIMD3<Float>, high: SIMD3<Float>, hull: [CGPoint], covered: Bool) {
        self.id = id; self.low = low; self.high = high; self.hull = hull; self.covered = covered
    }

    public var size: SIMD3<Float> { high - low }
    public var centre: SIMD3<Float> { (low + high) / 2 }

    /// Distance in points from `point` to the hull (0 inside it).
    public func distance(to point: CGPoint) -> CGFloat {
        guard hull.count >= 3 else { return hull.map { hypot($0.x - point.x, $0.y - point.y) }.min() ?? .infinity }
        var positive = false, negative = false
        var nearest = CGFloat.infinity
        for i in hull.indices {
            let a = hull[i], b = hull[(i + 1) % hull.count]
            let cross = (b.x - a.x) * (point.y - a.y) - (b.y - a.y) * (point.x - a.x)
            if cross > 0 { positive = true } else if cross < 0 { negative = true }
            let ab = CGPoint(x: b.x - a.x, y: b.y - a.y)
            let length2 = max(ab.x * ab.x + ab.y * ab.y, 1e-9)
            let t = min(max(((point.x - a.x) * ab.x + (point.y - a.y) * ab.y) / length2, 0), 1)
            nearest = min(nearest, hypot(point.x - (a.x + t * ab.x), point.y - (a.y + t * ab.y)))
        }
        return (positive && negative) ? nearest : 0
    }
}

extension StageRenderer {
    /// Measures every part at stage time `time` (default: long after everything has grown in) on a `canvas`-sized view.
    public func measureParts(canvas: CGSize, time: Double = 12) -> [PartMeasure] {
        guard let frame = labelFrame(at: time, canvas: canvas) else { return [] }
        func screen(_ world: SIMD3<Float>) -> CGPoint? {
            let clip = frame.viewProjection * SIMD4(world, 1)
            guard clip.w > 0 else { return nil }
            return CGPoint(x: Double((clip.x / clip.w + 1) * Float(canvas.width) / 2), y: Double((1 - clip.y / clip.w) * Float(canvas.height) / 2))
        }
        var result: [PartMeasure] = []
        for (i, part) in stage.parts.enumerated() {
            let object = frame.objects.first { $0.id == part.id }
            var points: [CGPoint] = []
            var covered = false
            if let object {
                let index = object.mesh.index
                points = (index.extremes + index.corners).compactMap { local in
                    let w = object.model * SIMD4(local, 1)
                    return screen(SIMD3(w.x, w.y, w.z))
                }
                let c = object.model * SIMD4<Float>(index.centre, 1)
                covered = Self.isCovered(SIMD3(c.x, c.y, c.z), by: object.id, in: frame)
            }
            result.append(PartMeasure(id: i + 1, low: part.low, high: part.high, hull: Self.convexHull(points), covered: covered))
        }
        return result
    }

    static func convexHull(_ input: [CGPoint]) -> [CGPoint] {
        let points = input.sorted { $0.x != $1.x ? $0.x < $1.x : $0.y < $1.y }
        guard points.count > 2 else { return points }
        func cross(_ o: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat { (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x) }
        var lower: [CGPoint] = [], upper: [CGPoint] = []
        for p in points {
            while lower.count >= 2, cross(lower[lower.count - 2], lower[lower.count - 1], p) <= 0 { lower.removeLast() }
            lower.append(p)
        }
        for p in points.reversed() {
            while upper.count >= 2, cross(upper[upper.count - 2], upper[upper.count - 1], p) <= 0 { upper.removeLast() }
            upper.append(p)
        }
        return Array(lower.dropLast()) + Array(upper.dropLast())
    }

    /// A still of the stage from a yaw offset (radians) at a fixed, fully grown time: for contact sheets.
    public func png(yaw: Float, pitch: Float = 0, at time: Double = 12, background: String) throws -> Data {
        userView = StageUserView(yaw: yaw, pitch: pitch, zoom: 1, autoTime: Float(time))
        return try png(at: time, background: background)
    }
}
