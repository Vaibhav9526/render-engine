import Foundation
import simd

public typealias Point = SIMD2<Float>

/// A stroke ready for the GPU: a resampled centreline with a half-width per point.
public struct StrokePath {
    public var points: [Point]
    public var halfWidths: [Float]
    /// Cumulative arc length at each point, normalised to 0...1.
    public var along: [Float]
    public var length: Float

    public var bounds: (lo: Point, hi: Point) {
        var lo = Point(repeating: .infinity), hi = Point(repeating: -.infinity)
        for (p, w) in zip(points, halfWidths) {
            lo = simd_min(lo, p - Point(repeating: w))
            hi = simd_max(hi, p + Point(repeating: w))
        }
        return (lo, hi)
    }
}

/// Small deterministic generator so a drawing looks the same on every run.
struct SeededRandom {
    var state: UInt64
    init(seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }
    mutating func next() -> Float {
        state = state &* 6364136223846793005 &+ 1442695040888963407
        return Float((state >> 33) & 0xFFFFFF) / Float(0xFFFFFF)
    }
}

enum Geometry {
    static let spacing: Float = 2.0

    /// Build the hand-drawn centreline for a mark, or nil for marks that are not strokes.
    static func stroke(for mark: Mark, index: Int) -> StrokePath? {
        var size = mark.size.map { Float($0) } ?? mark.tool?.width ?? 4
        let wobble = Float(mark.wobble ?? 0.9)
        var rng = SeededRandom(seed: mark.seed ?? UInt64(index &* 7919 &+ 17))

        var raw: [Point]
        switch mark.do {
        case "line", "underline":
            raw = (mark.pts ?? []).compactMap(point)
        case "curve":
            raw = catmullRom((mark.pts ?? []).compactMap(point))
        case "circle", "ellipse":
            guard let c = mark.at.flatMap(point) else { return nil }
            let rx = Float(mark.rx ?? mark.r ?? 40), ry = Float(mark.ry ?? mark.r ?? 40)
            raw = ellipse(center: c, rx: rx, ry: ry, rng: &rng)
        case "highlight":
            guard let o = mark.at.flatMap(point), let w = mark.w, let h = mark.h else { return nil }
            let fw = Float(w), fh = Float(h)
            guard fw.isFinite, fh.isFinite, fw > 0, fh > 0 else { return nil }
            raw = (0...12).map { step in
                let t = Float(step) / 12
                return o + Point(fw * t, fh / 2 - sin(t * .pi) * min(fh * 0.12, 3))
            }
            size = fh
        case "rect":
            guard let o = mark.at.flatMap(point), let w = mark.w, let h = mark.h else { return nil }
            let x = Float(o.x), y = Float(o.y), fw = Float(w), fh = Float(h)
            raw = [Point(x, y), Point(x + fw, y), Point(x + fw, y + fh), Point(x, y + fh), Point(x, y - 2)]
        case "arrow":
            let pts = (mark.pts ?? []).compactMap(point)
            guard pts.count >= 2 else { return nil }
            raw = arrow(pts)
        default:
            return nil
        }
        guard raw.count >= 2 else { return nil }

        var pts = resample(raw)
        applyWobble(&pts, amplitude: wobble, rng: &rng)

        var total: Float = 0
        var cumulative = [Float](repeating: 0, count: pts.count)
        for i in 1..<pts.count {
            total += simd_distance(pts[i], pts[i - 1])
            cumulative[i] = total
        }
        guard total > 0.01 else { return nil }
        let along = cumulative.map { $0 / total }

        let taper = mark.taper ?? (mark.do != "highlight" && mark.tool != .marker)
        let base = size / 2
        let widths = along.map { t -> Float in
            guard taper else { return base }
            let ramp = min(1, t / 0.12, (1 - t) / 0.12)
            return base * (0.45 + 0.55 * max(ramp, 0))
        }
        return StrokePath(points: pts, halfWidths: widths, along: along, length: total)
    }

    static func point(_ a: [Double]) -> Point? {
        a.count >= 2 ? Point(Float(a[0]), Float(a[1])) : nil
    }

    static func catmullRom(_ p: [Point]) -> [Point] {
        guard p.count >= 3 else { return p }
        var out: [Point] = []
        for i in 0..<(p.count - 1) {
            let p0 = p[max(i - 1, 0)], p1 = p[i], p2 = p[i + 1], p3 = p[min(i + 2, p.count - 1)]
            let steps = max(Int(simd_distance(p1, p2) / 4), 4)
            for s in 0..<steps {
                let t = Float(s) / Float(steps)
                let t2: Float = t * t, t3: Float = t2 * t
                let a: Point = p1 * 2
                let b: Point = (p2 - p0) * t
                let c1: Point = p0 * 2 - p1 * 5
                let c2: Point = p2 * 4 - p3
                let d1: Point = p1 * 3 - p0
                let d2: Point = p3 - p2 * 3
                let c: Point = (c1 + c2) * t2
                let d: Point = (d1 + d2) * t3
                out.append((a + b + c + d) * 0.5)
            }
        }
        out.append(p[p.count - 1])
        return out
    }

    /// A slightly overshooting loop, the way a pen closes a circle.
    static func ellipse(center: Point, rx: Float, ry: Float, rng: inout SeededRandom) -> [Point] {
        let start = rng.next() * 2 * .pi
        let sweep: Float = 2 * .pi * 1.06
        let n = max(Int((rx + ry) * 0.9), 32)
        return (0...n).map { i in
            let f = Float(i) / Float(n)
            let a = start + sweep * f
            let drift = 1 + 0.03 * f
            return center + Point(cos(a) * rx * drift, sin(a) * ry * drift)
        }
    }

    static func arrow(_ pts: [Point]) -> [Point] {
        var out = pts
        let tip = pts[pts.count - 1], from = pts[pts.count - 2]
        let dir = simd_normalize(tip - from)
        let normal = Point(-dir.y, dir.x)
        let head: Float = 16
        let left = tip - dir * head + normal * head * 0.5
        let right = tip - dir * head - normal * head * 0.5
        out.append(contentsOf: [left, tip, right])
        return out
    }

    static func resample(_ p: [Point]) -> [Point] {
        var out: [Point] = [p[0]]
        for i in 1..<p.count {
            let a = p[i - 1], b = p[i]
            let d = simd_distance(a, b)
            let steps = max(Int((d / spacing).rounded(.up)), 1)
            for s in 1...steps { out.append(a + (b - a) * (Float(s) / Float(steps))) }
        }
        return out
    }

    /// Smooth perpendicular drift, fading to nothing at both ends so strokes still land on their anchors.
    static func applyWobble(_ p: inout [Point], amplitude: Float, rng: inout SeededRandom) {
        guard amplitude > 0, p.count > 8 else { return }
        let knots = max(p.count / 14, 3)
        let offsets = (0..<knots).map { _ in (rng.next() - 0.5) * 2 * amplitude }
        for i in p.indices {
            let f = Float(i) / Float(p.count - 1) * Float(knots - 1)
            let k = min(Int(f), knots - 2)
            let t = f - Float(k)
            let s = t * t * (3 - 2 * t)
            let off = offsets[k] * (1 - s) + offsets[k + 1] * s
            let prev = p[max(i - 1, 0)], next = p[min(i + 1, p.count - 1)]
            let delta = next - prev
            let tangent = simd_length(delta) > 1e-6 ? simd_normalize(delta) : Point(1, 0)
            let normal = Point(-tangent.y, tangent.x)
            let fade = min(1, Float(i) / 6, Float(p.count - 1 - i) / 6)
            p[i] += normal * off * fade
        }
    }
}
