import simd

struct MeshReport {
    var nonFiniteValues = 0
    var degenerateTriangles = 0
    var openEdges = 0
    var inconsistentWinding = 0
    var nonManifoldEdges = 0
    var invalidIndices = 0

    var isClosed: Bool {
        !hasInvalidFaces && openEdges == 0 && inconsistentWinding == 0 && nonManifoldEdges == 0
    }

    var hasInvalidFaces: Bool {
        nonFiniteValues + degenerateTriangles + invalidIndices > 0
    }
}

extension MeshData {
    func position(_ index: Int) -> SIMD3<Float> {
        let i = index * 6
        return SIMD3(vertices[i], vertices[i + 1], vertices[i + 2])
    }

    func normal(_ index: Int) -> SIMD3<Float> {
        let i = index * 6 + 3
        return SIMD3(vertices[i], vertices[i + 1], vertices[i + 2])
    }
}

enum MeshValidation {
    struct Edge: Hashable {
        let low: Int
        let high: Int

        init(_ a: Int, _ b: Int) {
            low = min(a, b)
            high = max(a, b)
        }
    }

    struct EdgeUse {
        let from: Int
        let to: Int
        var count = 1
        var balance = 1
    }

    struct Topology {
        let positions: [SIMD3<Float>]
        let vertexIDs: [Int]
        let boundary: [EdgeUse]
        let report: MeshReport
    }

    static func check(_ mesh: MeshData) -> MeshReport { topology(mesh).report }

    static func removeCoincidentTriangles(_ mesh: inout MeshData) {
        var faces: [UInt32] = []
        faces.reserveCapacity(mesh.indices.count)
        for i in stride(from: 0, to: mesh.indices.count, by: 3) {
            let a = mesh.position(Int(mesh.indices[i]))
            let b = mesh.position(Int(mesh.indices[i + 1]))
            let c = mesh.position(Int(mesh.indices[i + 2]))
            if a != b && b != c && c != a { faces.append(contentsOf: mesh.indices[i..<(i + 3)]) }
        }
        mesh.indices = faces
    }

    // Weld positions for topology only. Render vertices may have different normals at a hard edge.
    static func topology(_ mesh: MeshData) -> Topology {
        var report = MeshReport()
        report.nonFiniteValues = mesh.vertices.lazy.filter { !$0.isFinite }.count
        report.invalidIndices = mesh.indices.count % 3 + mesh.vertices.count % 6
        let raw = (0..<mesh.vertexCount).map { mesh.position($0) }
        let finite = raw.filter { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite }
        let origin = finite.reduce(SIMD3<Float>(repeating: .infinity), simd_min)
        let extent = finite.reduce(SIMD3<Float>(repeating: -.infinity), simd_max) - origin
        let scale = max(Double(extent.max()), 1e-15)
        let tolerance = scale.isFinite ? scale * 2e-7 : 1e-7
        let toleranceSquared = tolerance * tolerance
        let origin64 = SIMD3<Double>(origin)
        var buckets: [SIMD3<Int>: [Int]] = [:]
        var positions: [SIMD3<Float>] = []
        var vertexIDs: [Int] = []
        vertexIDs.reserveCapacity(raw.count)
        for point in raw {
            guard point.x.isFinite, point.y.isFinite, point.z.isFinite else {
                vertexIDs.append(-1)
                continue
            }
            let p = SIMD3<Double>(point)
            let q = (p - origin64) / tolerance
            // A very large finite span can overflow Float subtraction above.
            guard q.max() < Double(Int.max / 4) else {
                vertexIDs.append(positions.count)
                positions.append(point)
                continue
            }
            let cell = SIMD3(Int(q.x.rounded()), Int(q.y.rounded()), Int(q.z.rounded()))
            var match: Int?
            if let candidates = buckets[cell] {
                match = candidates.first { simd_length_squared(p - SIMD3<Double>(positions[$0])) <= toleranceSquared }
            }
            if match == nil {
                for z in -1...1 {
                    for y in -1...1 {
                        for x in -1...1 where match == nil && (x != 0 || y != 0 || z != 0) {
                            if let candidates = buckets[cell &+ SIMD3(x, y, z)] {
                                match = candidates.first { simd_length_squared(p - SIMD3<Double>(positions[$0])) <= toleranceSquared }
                            }
                        }
                    }
                }
            }
            if let match {
                vertexIDs.append(match)
            } else {
                buckets[cell, default: []].append(positions.count)
                vertexIDs.append(positions.count)
                positions.append(point)
            }
        }
        var edges: [Edge: EdgeUse] = [:]
        for i in stride(from: 0, to: mesh.indices.count - mesh.indices.count % 3, by: 3) {
            let a = Int(mesh.indices[i]), b = Int(mesh.indices[i + 1]), c = Int(mesh.indices[i + 2])
            guard a < raw.count, b < raw.count, c < raw.count else { report.invalidIndices += 1; continue }
            let u = vertexIDs[a], v = vertexIDs[b], w = vertexIDs[c]
            guard min(u, v, w) >= 0 else { continue }
            let cross = simd_cross(SIMD3<Double>(raw[b]) - SIMD3<Double>(raw[a]),
                                   SIMD3<Double>(raw[c]) - SIMD3<Double>(raw[a]))
            guard u != v, v != w, w != u, simd_length_squared(cross) > 0 else {
                report.degenerateTriangles += 1
                continue
            }
            for (from, to) in [(u, v), (v, w), (w, u)] {
                let key = Edge(from, to)
                if var old = edges[key] {
                    old.count += 1
                    old.balance += from == old.from ? 1 : -1
                    edges[key] = old
                } else {
                    edges[key] = EdgeUse(from: from, to: to)
                }
            }
        }
        var boundary: [EdgeUse] = []
        for edge in edges.values {
            if edge.count == 1 { boundary.append(edge) }
            if edge.count > 2 { report.nonManifoldEdges += 1 }
            if edge.count > 1 && edge.balance != 0 { report.inconsistentWinding += 1 }
        }
        report.openEdges = boundary.count
        return Topology(positions: positions, vertexIDs: vertexIDs, boundary: boundary, report: report)
    }
}
