import CoreGraphics
import Foundation

/// The guide cursor's body in flight: two circles joined by a smooth neck that stretches along the travel direction with
/// speed, pinches in the middle when fast, relaxes to a single circle at rest and merges into the triangle on landing.
///
/// OBSERVED (reverse-engineering notes and the owner's recordings): a two-circle gooey shape that pinches and stretches
/// along the travel angle and merges into the triangle on landing. The numbers below are OUR CHOICE, because the original
/// constants are unrecoverable. See docs/animation/cursor-and-marks.md.
///
/// Pure geometry: `outline` returns a closed polygon of a fixed point count in the same flipped space as
/// `PenCursorStyle.triangle` (positive y is down). Because the count is fixed, morphing to the triangle is a point-wise blend,
/// and at `merge == 1` the result is exactly the three triangle vertices.
public enum GooeyBody {
    // Our choice -------------------------------------------------------------------------------------------------
    /// Radius of the single circle at rest (the triangle of size 16 has the same area as a circle of radius 6).
    public static let restRadius: CGFloat = 6
    /// Speed (points per second) at which the stretch reaches its cap.
    public static let capSpeed: CGFloat = 900
    /// Largest distance between the two circle centres.
    public static let maxSeparation: CGFloat = 11
    /// How much the trailing circle shrinks at the cap (0.3 means to 70 percent).
    public static let tailShrink: CGFloat = 0.3
    /// Neck fill of the smooth union: bigger is fatter. Falls to `neckFillFast` at the cap, which is the pinch.
    public static let neckFillRest: CGFloat = 4.0
    public static let neckFillFast: CGFloat = 0.9
    /// Seconds over which the triangle becomes the blob at take-off and the blob becomes the triangle at landing.
    public static let takeoffMorph: TimeInterval = 0.10
    public static let landingMorph: TimeInterval = 0.18

    /// Points per outline: top profile, then bottom profile (see `outline`).
    public static let samples = 24
    public static var pointCount: Int { 2 * samples }

    /// 0...1 stretch for a speed, smooth and capped. 0 at rest, exactly 1 at `capSpeed` and above.
    public static func stretch(speed: CGFloat) -> CGFloat {
        guard speed.isFinite, speed > 0 else { return 0 }
        let u = min(speed / capSpeed, 1)
        return u * u * (3 - 2 * u)
    }

    /// The shape at one moment, in the local frame of the body (x along travel, y to the side).
    struct Local {
        let tail: CGFloat, head: CGFloat   // centre distances from the origin along x
        let rTail: CGFloat, rHead: CGFloat
        let fill: CGFloat
    }

    /// Neck fill: none at rest (an exact circle), full once the circles part, thinning again towards the cap (the pinch).
    static func neckFill(_ s: CGFloat) -> CGFloat {
        let rise = min(max(s / 0.35, 0), 1)
        let blend = rise * rise * (3 - 2 * rise)
        let fall = neckFillFast / neckFillRest
        return neckFillRest * blend * (1 - (1 - fall) * s)
    }

    static func local(stretch s: CGFloat) -> Local {
        let separation = maxSeparation * s
        let r = restRadius
        return Local(tail: -separation / 2, head: separation / 2,
                     rTail: r * (1 - tailShrink * s), rHead: r * (1 + 0.04 * s),
                     fill: neckFill(s))
    }

    /// Half-width of the joined shape at x: a polynomial smooth union of the two circle profiles.
    static func halfWidth(_ x: CGFloat, _ l: Local) -> CGFloat {
        func profile(_ c: CGFloat, _ r: CGFloat) -> CGFloat {
            let d = x - c
            return abs(d) >= r ? 0 : (r * r - d * d).squareRoot()
        }
        let a = profile(l.tail, l.rTail), b = profile(l.head, l.rHead)
        let k = max(l.fill, 1e-6)
        let bridge = max(k - abs(a - b), 0)
        // the bridge fades out where either circle ends, so the nose and the tail stay round
        let weight = min(1, min(a, b) / k)
        return max(a, b) + weight * bridge * bridge / (4 * k)
    }

    /// The blob outline for a travel angle (radians, in the flipped drawing space) and stretch 0...1, around `center`.
    /// Order: from the leading end along the side that faces +y (down, before rotation) to the trailing end, back along the
    /// other side. Always `pointCount` finite points.
    public static func blob(center: CGPoint, angle: CGFloat, stretch s: CGFloat) -> [CGPoint] {
        let s = min(max(s.isFinite ? s : 0, 0), 1)
        let l = local(stretch: s)
        let xMin = l.tail - l.rTail, xMax = l.head + l.rHead
        let c = cos(angle.isFinite ? angle : 0), sn = sin(angle.isFinite ? angle : 0)
        func place(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: center.x + x * c - y * sn, y: center.y + x * sn + y * c)
        }
        // cosine spacing: dense at the round ends where the width changes fastest
        func xAt(_ k: Int) -> CGFloat { xMax - (xMax - xMin) * (1 - cos(CGFloat.pi * CGFloat(k) / CGFloat(samples))) / 2 }
        var points: [CGPoint] = []
        for k in 0..<samples { points.append(place(xAt(k), halfWidth(xAt(k), l))) }
        points.append(place(xMin, 0))
        for k in stride(from: samples - 1, to: 0, by: -1) { points.append(place(xAt(k), -halfWidth(xAt(k), l))) }
        // The two profiles end at the nose, the tail and back; the loop closes onto the first point.
        return points
    }

    /// The triangle sampled to `pointCount` points that includes its three vertices, in the same loop order as `blob`
    /// (tip, then down to the lower base corner, then up to the upper one, then back to the tip).
    public static func sampledTriangle(center: CGPoint, size: CGFloat = PenCursorStyle.size) -> [CGPoint] {
        let v = PenCursorStyle.triangle(center: center, size: size)   // upper base, lower base, tip
        let tip = v[2], lower = v[1], upper = v[0]
        let n = pointCount / 3
        func edge(_ a: CGPoint, _ b: CGPoint) -> [CGPoint] {
            (0..<n).map { i in
                let f = CGFloat(i) / CGFloat(n)
                return CGPoint(x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f)
            }
        }
        return edge(tip, lower) + edge(lower, upper) + edge(upper, tip)
    }

    /// The body at one moment of a flight.
    /// - `speed`: points per second.
    /// - `angle`: direction of travel in the flipped drawing space.
    /// - `merge`: 0 for the blob, 1 for the triangle.
    /// At `merge >= 1` the result is exactly the triangle's three vertices.
    public static func outline(center: CGPoint, angle: CGFloat, speed: CGFloat, merge: CGFloat,
                               size: CGFloat = PenCursorStyle.size) -> [CGPoint] {
        let m = merge.isFinite ? min(max(merge, 0), 1) : 1
        if m >= 1 { return PenCursorStyle.triangle(center: center, size: size) }
        // While merging, the blob turns to face the triangle's tip direction (+x) by the short way.
        let travel = angle.isFinite ? angle : 0
        var wrapped = atan2(sin(travel), cos(travel))
        wrapped *= (1 - m)
        let blobPoints = blob(center: center, angle: wrapped, stretch: stretch(speed: speed) * (1 - m))
        if m <= 0 { return blobPoints }
        let target = sampledTriangle(center: center, size: size)
        let e = m * m * (3 - 2 * m)
        return zip(blobPoints, target).map { a, b in CGPoint(x: a.x + (b.x - a.x) * e, y: a.y + (b.y - a.y) * e) }
    }

    /// The merge value for a flight that has run `elapsed` of `duration` seconds: 1 (triangle) just before take-off,
    /// down to 0 (blob) after `takeoffMorph`, back up to 1 over the last `landingMorph`. Exactly 1 at both ends.
    public static func merge(elapsed: TimeInterval, duration: TimeInterval) -> CGFloat {
        guard elapsed.isFinite, duration > 0 else { return 1 }
        if elapsed >= duration { return 1 }
        let out = 1 - min(max(elapsed / takeoffMorph, 0), 1)
        let land = min(max((elapsed - (duration - landingMorph)) / landingMorph, 0), 1)
        return CGFloat(max(out, land))
    }

    /// Adds the outline to a context path (straight segments, closed).
    public static func path(_ outline: [CGPoint]) -> CGPath {
        let path = CGMutablePath()
        path.addLines(between: outline)
        path.closeSubpath()
        return path
    }
}
