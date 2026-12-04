import simd

/// CPU-side view of a part's REAL generated mesh (its final vertices, whatever generator made them): bounds, a small set of
/// extreme points for silhouettes, evenly spread surface samples for label anchors, and a chunked triangle index for ray tests.
/// Everything is in the mesh's local space; the part's model matrix places it. Built once per distinct mesh.
final class MeshIndex {
    struct Triangle {
        var a: SIMD3<Float>
        var b: SIMD3<Float>
        var c: SIMD3<Float>
    }

    struct Surface {
        var point: SIMD3<Float>
        var normal: SIMD3<Float>
    }

    private static let chunkSize = 48

    let low: SIMD3<Float>
    let high: SIMD3<Float>
    /// Extreme vertices in 26 directions (the corners, edges and faces of a cube) plus a spread of others: a tight stand-in for the
    /// outline from any camera angle.
    let extremes: [SIMD3<Float>]
    let triangles: [Triangle]
    let surface: [Surface]
    private let chunkLow: [SIMD3<Float>]
    private let chunkHigh: [SIMD3<Float>]

    static let directions: [SIMD3<Float>] = {
        var out: [SIMD3<Float>] = []
        for x in -1...1 { for y in -1...1 { for z in -1...1 where x != 0 || y != 0 || z != 0 { out.append(simd_normalize(SIMD3(Float(x), Float(y), Float(z)))) } } }
        return out
    }()

    init(_ mesh: MeshData) {
        var lo = SIMD3<Float>(repeating: .infinity), hi = -lo
        var best = [Float](repeating: -.infinity, count: Self.directions.count)
        var extremes = [SIMD3<Float>](repeating: .zero, count: Self.directions.count)
        let v = mesh.vertices
        for i in stride(from: 0, to: v.count - 5, by: 6) {
            let p = SIMD3(v[i], v[i + 1], v[i + 2])
            lo = simd_min(lo, p)
            hi = simd_max(hi, p)
            for (k, d) in Self.directions.enumerated() {
                let s = simd_dot(p, d)
                if s > best[k] { best[k] = s; extremes[k] = p }
            }
        }
        // Plus a spread of ordinary vertices, so a ring or a row of blades is outlined from any camera angle.
        let vertexCount = v.count / 6
        if vertexCount > 0 {
            let step = max(1, vertexCount / 96)
            for i in stride(from: 0, to: vertexCount, by: step) { extremes.append(SIMD3(v[i * 6], v[i * 6 + 1], v[i * 6 + 2])) }
        }
        if !lo.x.isFinite { lo = .zero; hi = .zero; extremes = [.zero] }
        low = lo
        high = hi
        self.extremes = extremes
        var tris: [Triangle] = []
        tris.reserveCapacity(mesh.indices.count / 3)
        let count = v.count / 6
        for t in stride(from: 0, to: mesh.indices.count - 2, by: 3) {
            let ia = Int(mesh.indices[t]), ib = Int(mesh.indices[t + 1]), ic = Int(mesh.indices[t + 2])
            guard ia < count, ib < count, ic < count else { continue }
            tris.append(Triangle(a: SIMD3(v[ia * 6], v[ia * 6 + 1], v[ia * 6 + 2]),
                                 b: SIMD3(v[ib * 6], v[ib * 6 + 1], v[ib * 6 + 2]),
                                 c: SIMD3(v[ic * 6], v[ic * 6 + 1], v[ic * 6 + 2])))
        }
        triangles = tris
        var cl: [SIMD3<Float>] = [], ch: [SIMD3<Float>] = []
        for start in stride(from: 0, to: tris.count, by: Self.chunkSize) {
            var l = SIMD3<Float>(repeating: .infinity), h = -l
            for t in tris[start..<min(start + Self.chunkSize, tris.count)] {
                l = simd_min(l, simd_min(t.a, simd_min(t.b, t.c)))
                h = simd_max(h, simd_max(t.a, simd_max(t.b, t.c)))
            }
            cl.append(l)
            ch.append(h)
        }
        chunkLow = cl
        chunkHigh = ch
        // Up to 24 triangle centroids spread over the whole mesh (stride through the triangle list).
        var samples: [Surface] = []
        if !tris.isEmpty {
            let step = max(1, tris.count / 24)
            for t in stride(from: step / 2, to: tris.count, by: step) {
                let tri = tris[t]
                let n = simd_cross(tri.b - tri.a, tri.c - tri.a)
                let length = simd_length(n)
                guard length > 1e-12 else { continue }
                samples.append(Surface(point: (tri.a + tri.b + tri.c) / 3, normal: n / length))
            }
        }
        surface = samples
    }

    var centre: SIMD3<Float> { (low + high) / 2 }

    /// Corners of the real local bounding box.
    var corners: [SIMD3<Float>] {
        (0..<8).map { SIMD3(($0 & 1) == 0 ? low.x : high.x, ($0 & 2) == 0 ? low.y : high.y, ($0 & 4) == 0 ? low.z : high.z) }
    }

    /// World-space axis-aligned bounds of the real mesh after `model` (its extreme points, not a unit box).
    func worldBounds(_ model: float4x4) -> (low: SIMD3<Float>, high: SIMD3<Float>) {
        var lo = SIMD3<Float>(repeating: .infinity), hi = -lo
        for p in extremes + corners {
            let w = model * SIMD4(p, 1)
            lo = simd_min(lo, SIMD3(w.x, w.y, w.z))
            hi = simd_max(hi, SIMD3(w.x, w.y, w.z))
        }
        return (lo, hi)
    }

    /// True when the segment origin + t * direction, 0 < t < tMax, crosses any triangle (two-sided). Local space.
    func blocks(origin: SIMD3<Float>, direction: SIMD3<Float>, tMax: Float) -> Bool {
        guard Self.slab(origin, direction, low, high, tMax) else { return false }
        for chunk in 0..<chunkLow.count where Self.slab(origin, direction, chunkLow[chunk], chunkHigh[chunk], tMax) {
            for t in triangles[(chunk * Self.chunkSize)..<min((chunk + 1) * Self.chunkSize, triangles.count)] {
                let e1 = t.b - t.a, e2 = t.c - t.a
                let p = simd_cross(direction, e2)
                let det = simd_dot(e1, p)
                if abs(det) < 1e-12 { continue }
                let inv = 1 / det
                let s = origin - t.a
                let u = simd_dot(s, p) * inv
                if u < 0 || u > 1 { continue }
                let q = simd_cross(s, e1)
                let w = simd_dot(direction, q) * inv
                if w < 0 || u + w > 1 { continue }
                let hit = simd_dot(e2, q) * inv
                if hit > 1e-5 && hit < tMax { return true }
            }
        }
        return false
    }

    private static func slab(_ o: SIMD3<Float>, _ d: SIMD3<Float>, _ lo: SIMD3<Float>, _ hi: SIMD3<Float>, _ tMax: Float) -> Bool {
        var near: Float = 0, far = tMax
        for axis in 0..<3 {
            if abs(d[axis]) < 1e-9 {
                if o[axis] < lo[axis] || o[axis] > hi[axis] { return false }
                continue
            }
            let a = (lo[axis] - o[axis]) / d[axis], b = (hi[axis] - o[axis]) / d[axis]
            near = max(near, min(a, b))
            far = min(far, max(a, b))
            if near > far { return false }
        }
        return true
    }
}
