import Foundation
import CoreGraphics

public struct TrailSegment: Equatable {
    public var from: CGPoint
    public var to: CGPoint
    public var alpha: Double
    public var width: Double
}

/// How the pointer trail looks, from the reference's spatial-context demo clip: a salmon marker stroke about 14 px wide
/// with flat ends that thins and fades with age, and a cluster of short red ticks beside the cursor while the keys are held.
public enum TrailStyle {
    public static let strokeColor: (r: Double, g: Double, b: Double) = (0.957, 0.533, 0.498)   // salmon
    public static let tickColor: (r: Double, g: Double, b: Double) = (0.898, 0.282, 0.235)     // red
    public static let maxWidth = 14.0
    public static let minWidth = 5.0
    /// Seconds a point stays visible while the keys are held.
    public static let lifetime = 1.6
    /// After release the whole highlight fades out over this long (the public changelog says about 2 s).
    public static let fadeAfterRelease = 2.0

    public static func segments(_ trail: Trail, now: Double, releasedAt: Double? = nil) -> [TrailSegment] {
        let releaseFade: Double = {
            guard let r = releasedAt else { return 1 }
            return max(0, 1 - (now - r) / fadeAfterRelease)
        }()
        guard releaseFade > 0 else { return [] }
        var out: [TrailSegment] = []
        for (a, b) in zip(trail.points, trail.points.dropFirst()) {
            let age = now - b.t
            let life = releasedAt == nil ? max(0, 1 - age / lifetime) : 1
            let alpha = life * releaseFade
            guard alpha > 0.02 else { continue }
            out.append(TrailSegment(from: CGPoint(x: a.x, y: a.y), to: CGPoint(x: b.x, y: b.y), alpha: alpha * 0.9,
                                    width: minWidth + (maxWidth - minWidth) * life))
        }
        return out
    }

    /// Five short vertical ticks below and right of the cursor (display points, origin top left).
    public static func tickRects(cursor: CGPoint) -> [CGRect] {
        (0..<5).map { i in CGRect(x: cursor.x + 12 + Double(i) * 5, y: cursor.y + 30, width: 2.5, height: 9) }
    }
}
