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
    public static let capSpeed: CGFloat = 1100
    /// Largest distance between the two circle centres (the pinch comes from this: the neck is where the circles overlap).
    public static let maxSeparation: CGFloat = 10
    /// How much the trailing circle shrinks at the cap (0.3 means to 70 percent).
    public static let tailShrink: CGFloat = 0.3
    /// The iso-level of the metaball field r1^2/d1^2 + r2^2/d2^2 = 2; 2 makes a single circle exact at rest.
    static let isoLevel: CGFloat = 2
    /// Seconds over which the triangle becomes the blob at take-off and the blob becomes the triangle at landing.
    public static let takeoffMorph: TimeInterval = 0.10
    public static let landingMorph: TimeInterval = 0.18

    /// Points per outline: top profile, then bottom profile (see `outline`).
    public static let samples = 48
    public static var pointCount: Int { 2 * samples }

    /// 0...1 stretch for a speed, smooth and capped. 0 at rest, exactly 1 at `capSpeed` and above.
    public static func stretch(speed: CGFloat) -> CGFloat {
        guard speed.isFinite, speed > 0 else { return 0 }
        let u = min(speed / capSpeed, 1)
        return u * u * (3 - 2 * u)
    }

    /// The shape at one moment, in the local frame of the body (x along travel, y to the side).
    struct Local {
        let tail: CGFloat, head: CGFloat   // centre positions along x
        let rTail: CGFloat, rHead: CGFloat
    }

    static func local(stretch s: CGFloat) -> Local {
        let separation = maxSeparation * s
        let r = restRadius
        return Local(tail: -separation / 2, head: separation / 2, rTail: r * (1 - tailShrink * s * s), rHead: r * (1 + 0.04 * s))
    }

    /// Half-width of the joined shape at x, from the metaball field of the two circles: sum of r^2 / distance^2 equals the
    /// iso-level. Solving for y^2 is a quadratic, so the neck is exactly smooth (no corners) and the shape is the union of two
    /// circles with a gooey bridge. 0 where the shape does not reach.
    static func halfWidth(_ x: CGFloat, _ l: Local) -> CGFloat {
        let t = isoLevel
        let d1 = (x - l.tail) * (x - l.tail), d2 = (x - l.head) * (x - l.head)
        let q1 = l.rTail * l.rTail, q2 = l.rHead * l.rHead
        let b = t * (d1 + d2) - q1 - q2
        let c = t * d1 * d2 - q1 * d2 - q2 * d1
        let disc = b * b - 4 * t * c
        guard disc >= 0 else { return 0 }
        let w = (-b + disc.squareRoot()) / (2 * t)
        return w > 0 ? w.squareRoot() : 0
    }

    /// Where the shape ends along x: bisection outwards from each circle centre.
    static func extent(_ l: Local) -> (min: CGFloat, max: CGFloat) {
        func edge(from inside: CGFloat, toward direction: CGFloat, radius: CGFloat) -> CGFloat {
            var good = inside, bad = inside + direction * radius * 2.5
            for _ in 0..<40 {
                let mid = (good + bad) / 2
                if halfWidth(mid, l) > 0 { good = mid } else { bad = mid }
            }
            return good
        }
        return (edge(from: l.tail, toward: -1, radius: l.rTail), edge(from: l.head, toward: 1, radius: l.rHead))
    }

    /// The blob outline for a travel angle (radians, in the flipped drawing space) and stretch 0...1, around `center`.
    /// Order: from the leading end along the side that faces +y (down, before rotation) to the trailing end, back along the
    /// other side. Always `pointCount` finite points.
    public static func blob(center: CGPoint, angle: CGFloat, stretch s: CGFloat) -> [CGPoint] {
        let s = min(max(s.isFinite ? s : 0, 0), 1)
        let l = local(stretch: s)
        let (xMin, xMax) = extent(l)
        let c = cos(angle.isFinite ? angle : 0), sn = sin(angle.isFinite ? angle : 0)
        func place(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: center.x + x * c - y * sn, y: center.y + x * sn + y * c)
        }
        // cosine spacing: dense at the round ends where the width changes fastest
        func xAt(_ k: Int) -> CGFloat { xMax - (xMax - xMin) * (1 - cos(CGFloat.pi * CGFloat(k) / CGFloat(samples))) / 2 }
        var points: [CGPoint] = []
        points.append(place(xMax, 0))
        for k in 1..<samples { points.append(place(xAt(k), halfWidth(xAt(k), l))) }
        points.append(place(xMin, 0))
        for k in stride(from: samples - 1, to: 0, by: -1) { points.append(place(xAt(k), -halfWidth(xAt(k), l))) }
        // The two profiles end at the nose, the tail and back; the loop closes onto the first point.
        return points
    }

    /// The triangle sampled to `pointCount` points that include its three vertices and the middle of its base, in the same
    /// loop order as `blob` (tip, down to the lower base corner, to the base middle = the blob's tail, up to the upper corner,
    /// back to the tip). The blob's two halves then map onto the two sides of the triangle.
    public static func sampledTriangle(center: CGPoint, size: CGFloat = PenCursorStyle.size) -> [CGPoint] {
        let v = PenCursorStyle.triangle(center: center, size: size)   // upper base, lower base, tip
        let tip = v[2], lower = v[1], upper = v[0]
        let middle = CGPoint(x: (lower.x + upper.x) / 2, y: (lower.y + upper.y) / 2)
        let side = pointCount / 3, half = pointCount / 6
        func edge(_ a: CGPoint, _ b: CGPoint, _ n: Int) -> [CGPoint] {
            (0..<n).map { i in
                let f = CGFloat(i) / CGFloat(n)
                return CGPoint(x: a.x + (b.x - a.x) * f, y: a.y + (b.y - a.y) * f)
            }
        }
        return edge(tip, lower, side) + edge(lower, middle, half) + edge(middle, upper, half) + edge(upper, tip, side)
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
