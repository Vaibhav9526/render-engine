import Foundation
import simd
import OREScene

typealias InkPoint = SIMD2<Float>

/// A stroke ready for the GPU: a resampled centreline with a half-width per point.
struct StrokePath {
    var points: [InkPoint]
    var halfWidths: [Float]
    /// Cumulative arc length at each point, normalised to 0...1.
    var along: [Float]
    var length: Float

    var bounds: (lo: InkPoint, hi: InkPoint) {
        var lo = InkPoint(repeating: .infinity), hi = InkPoint(repeating: -.infinity)
        for (p, w) in zip(points, halfWidths) {
            lo = simd_min(lo, p - InkPoint(repeating: w))
            hi = simd_max(hi, p + InkPoint(repeating: w))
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

    static func isGuide(_ mark: Mark) -> Bool { mark.kind == "ring" || mark.kind == "marquee" || mark.kind == "capsule" }

    static func isDashed(_ mark: Mark) -> Bool { isGuide(mark) || mark.dash == true || mark.tool == "dashed" }

    /// Build the hand-drawn centreline for a mark, or nil for marks that are not strokes.
    static func stroke(for mark: Mark, index: Int) -> StrokePath? {
        let dashed = isDashed(mark)
        let guide = isGuide(mark)
        var size = mark.size.map { Float($0) } ?? (dashed ? 2.8 : (mark.tool == "pencil" ? 1.8 : 4))
        let wobble: Float = mark.tool == "pencil" ? 0.55 : min(0.65, size * 0.14)
        var rng = SeededRandom(seed: UInt64(index &* 7919 &+ 17))

        var raw: [InkPoint]
        switch mark.kind {
        case "line", "underline":
            let pts = (mark.points ?? []).prefix(256).compactMap(point)
            raw = pts.count == 2 ? bowed(pts[0], pts[1], rng: &rng) : pts
        case "curve":
            raw = catmullRom((mark.points ?? []).prefix(256).compactMap(point))
        case "circle", "ellipse", "ring":
            guard let c = mark.at.flatMap(point) else { return nil }
            let radius = mark.radius ?? (mark.kind == "ring" ? 34 : 40)
            let rx = Float(mark.kind == "ring" ? radius : (mark.radiusX ?? radius))
            let ry = Float(mark.kind == "ring" ? radius : (mark.radiusY ?? radius))
            guard (0.1...4096).contains(rx), (0.1...4096).contains(ry) else { return nil }
            raw = ellipse(center: c, rx: rx, ry: ry, rng: &rng, regular: guide)
        case "highlight":
            guard let (o, w, h) = rectangle(mark) else { return nil }
            let fw = Float(w), fh = Float(h)
            guard fw.isFinite, fh.isFinite, fw > 0, fh > 0 else { return nil }
            raw = (0...12).map { step in
                let t = Float(step) / 12
                return o + InkPoint(fw * t, fh / 2 - sin(t * .pi) * min(fh * 0.12, 3))
            }
            if !dashed { size = fh }
        case "rect", "marquee":
            guard let (o, w, h) = rectangle(mark) else { return nil }
            let x = Float(o.x), y = Float(o.y), fw = Float(w), fh = Float(h)
            raw = [InkPoint(x, y), InkPoint(x + fw, y), InkPoint(x + fw, y + fh), InkPoint(x, y + fh), InkPoint(x, guide ? y : y - 2)]
        case "capsule":
            guard let (o, w, h) = rectangle(mark) else { return nil }
            if mark.size == nil { size = 2.2 }
            let pad = Float(min(max(mark.pad ?? 0, 0), 40))
            raw = capsule(origin: o - InkPoint(pad, pad), width: w + 2 * pad, height: h + 2 * pad)
        case "arrow":
            let pts = (mark.points ?? []).prefix(256).compactMap(point)
            guard pts.count >= 2 else { return nil }
            let shaft = pts.count == 2 ? bowed(pts[0], pts[1], rng: &rng) : pts
            raw = dashed ? shaft : arrow(shaft)
        default:
            return nil
        }
        guard raw.count >= 2, (0.1...256).contains(size) else { return nil }

        guard zip(raw, raw.dropFirst()).reduce(Float(0), { $0 + simd_distance($1.0, $1.1) }) <= 32_768 else { return nil }
        var pts = resample(raw)
        if !guide { applyWobble(&pts, amplitude: wobble, rng: &rng) }

        var total: Float = 0
        var cumulative = [Float](repeating: 0, count: pts.count)
        for i in 1..<pts.count {
            total += simd_distance(pts[i], pts[i - 1])
            cumulative[i] = total
        }
        guard total > 0.01 else { return nil }
        let along = cumulative.map { $0 / total }

        // Felt-pen model: pressure rises from 0.35 at both ends to 1 along the body, over a ramp of
        // min(30% of the length, 5 stroke widths), with a faint swell so the line is not mechanically even.
        let taper = !dashed && mark.kind != "highlight"
        let base = dashed ? min(size / 2, 3) : size / 2
        let ramp = max(min(0.30 * total, 5 * size), 1e-6)
        let widths = cumulative.map { s -> Float in
            guard taper else { return base }
            let edge = min(1, s / ramp, (total - s) / ramp)
            let pressure = 0.35 + 0.65 * max(edge, 0)
            return base * pressure * (0.94 + 0.06 * sin(s / 7))
        }
        return StrokePath(points: pts, halfWidths: widths, along: along, length: total)
    }

    /// A straight pen stroke is never perfectly straight: bow about 3% of its length (2 to 7 points), either side.
    static func bowed(_ a: InkPoint, _ b: InkPoint, rng: inout SeededRandom) -> [InkPoint] {
        let d = b - a
        let length = simd_length(d)
        guard length >= 24 else { return [a, b] }
        let bow = min(max(0.03 * length, 2), 7) * (0.6 + 0.4 * rng.next()) * (rng.next() < 0.5 ? -1 : 1)
        let normal = InkPoint(-d.y, d.x) / length
        return catmullRom([a, (a + b) / 2 + normal * bow, b])
    }

    static func point(_ a: CGPoint) -> InkPoint? {
        let p = InkPoint(Float(a.x), Float(a.y))
        return abs(p.x) <= 8192 && abs(p.y) <= 8192 ? p : nil
    }

    static func rectangle(_ mark: Mark) -> (InkPoint, Float, Float)? {
        guard let origin = (mark.rect?.origin ?? mark.at).flatMap(point),
              let w = mark.rect.map({ Double($0.width) }) ?? mark.width,
              let h = mark.rect.map({ Double($0.height) }) ?? mark.height,
              w > 0, h > 0, w <= 4096, h <= 4096 else { return nil }
        return (origin, Float(w), Float(h))
    }

    static func catmullRom(_ p: [InkPoint]) -> [InkPoint] {
        guard p.count >= 3 else { return p }
        var out: [InkPoint] = []
        let closed = p.count > 3 && p.first == p.last
        for i in 0..<(p.count - 1) {
            let p0 = p[closed && i == 0 ? p.count - 2 : max(i - 1, 0)]
            let p1 = p[i], p2 = p[i + 1]
            let p3 = p[closed && i == p.count - 2 ? 1 : min(i + 2, p.count - 1)]
            let steps = max(min(512, Int(simd_distance(p1, p2) / 4)), 4)
            for s in 0..<steps {
                let t = Float(s) / Float(steps)
                let t2: Float = t * t, t3: Float = t2 * t
                let a: InkPoint = p1 * 2
                let b: InkPoint = (p2 - p0) * t
                let c1: InkPoint = p0 * 2 - p1 * 5
                let c2: InkPoint = p2 * 4 - p3
                let d1: InkPoint = p1 * 3 - p0
                let d2: InkPoint = p3 - p2 * 3
                let c: InkPoint = (c1 + c2) * t2
                let d: InkPoint = (d1 + d2) * t3
                out.append((a + b + c + d) * 0.5)
            }
        }
        out.append(p[p.count - 1])
        return out
    }

    /// A rounded-rectangle outline with corner radius half the height (a stadium), as one closed loop. It starts at the middle of
    /// the left end, runs along the top edge first and closes where it began.
    static func capsule(origin o: InkPoint, width w: Float, height h: Float) -> [InkPoint] {
        let r = min(h / 2, w / 2)
        let left = o.x + r, right = o.x + w - r, midY = o.y + h / 2
        let arc = max(Int(r * 0.6), 8)
        var out: [InkPoint] = []
        // left cap, from the left middle up and over to the top-left
        for i in 0...arc { let a = Float.pi + Float.pi / 2 * Float(i) / Float(arc); out.append(InkPoint(left + cos(a) * r, midY + sin(a) * r)) }
        // right cap, from the top-right round to the bottom-right
        for i in 0...arc { let a = -Float.pi / 2 + Float.pi * Float(i) / Float(arc); out.append(InkPoint(right + cos(a) * r, midY + sin(a) * r)) }
        // left cap, bottom-left back up to the start
        for i in 0...arc { let a = Float.pi / 2 + Float.pi / 2 * Float(i) / Float(arc); out.append(InkPoint(left + cos(a) * r, midY + sin(a) * r)) }
        return out
    }

    /// A slightly overshooting loop, the way a pen closes a circle.
    static func ellipse(center: InkPoint, rx: Float, ry: Float, rng: inout SeededRandom, regular: Bool = false) -> [InkPoint] {
        let start = regular ? 0 : rng.next() * 2 * .pi
        let sweep: Float = 2 * .pi * (regular ? 1 : 1.06)
        let n = max(Int((rx + ry) * 0.9), 32)
        return (0...n).map { i in
            let f = Float(i) / Float(n)
            let a = start + sweep * f
            let drift = regular ? 1 : 1 + 0.03 * f
            return center + InkPoint(cos(a) * rx * drift, sin(a) * ry * drift)
        }
    }

    static func arrowhead(for stroke: StrokePath, width: Float) -> StrokePath? {
        guard let tip = stroke.points.last else { return nil }
        let index = max(0, stroke.points.count - 6)
        let direction = tip - stroke.points[index]
        guard simd_length_squared(direction) > 0.001 else { return nil }
        let unit = simd_normalize(direction)
        let normal = InkPoint(-unit.y, unit.x)
        let corners = tip - unit * 13
        return StrokePath(points: [corners + normal * 7, tip, corners - normal * 7],
                          halfWidths: [width * 0.58, width, width * 0.58], along: [0, 0.5, 1], length: 29.5)
    }

    static func arrow(_ pts: [InkPoint]) -> [InkPoint] {
        var out = pts
        let tip = pts[pts.count - 1], from = pts[pts.count - 2]
        guard simd_length_squared(tip - from) > 0.001 else { return out }
        let dir = simd_normalize(tip - from)
        let normal = InkPoint(-dir.y, dir.x)
        let head: Float = 16
        let left = tip - dir * head + normal * head * 0.5
        let right = tip - dir * head - normal * head * 0.5
        out.append(contentsOf: [left, tip, right])
        return out
    }

    static func resample(_ p: [InkPoint]) -> [InkPoint] {
        var out: [InkPoint] = [p[0]]
        for i in 1..<p.count {
            let a = p[i - 1], b = p[i]
            let d = simd_distance(a, b)
            let steps = max(Int((d / spacing).rounded(.up)), 1)
            for s in 1...steps { out.append(a + (b - a) * (Float(s) / Float(steps))) }
        }
        return out
    }

    /// Smooth perpendicular drift, fading to nothing at both ends so strokes still land on their anchors.
    static func applyWobble(_ p: inout [InkPoint], amplitude: Float, rng: inout SeededRandom) {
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
            let tangent = simd_length(delta) > 1e-6 ? simd_normalize(delta) : InkPoint(1, 0)
            let normal = InkPoint(-tangent.y, tangent.x)
            let fade = min(1, Float(i) / 6, Float(p.count - 1 - i) / 6)
            p[i] += normal * off * fade
        }
    }
}
