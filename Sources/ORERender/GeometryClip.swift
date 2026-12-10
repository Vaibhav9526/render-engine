import simd

enum GeometryClip {
    struct Plane {
        let normal: SIMD3<Float>
        let distance: Float

        init?(_ values: [Float]) {
            guard values.count == 4, values.allSatisfy(\.isFinite) else { return nil }
            let n = SIMD3(Double(values[0]), Double(values[1]), Double(values[2]))
            let length = simd_length(n)
            guard length > 0 else { return nil }
            normal = SIMD3<Float>(n / length)
            distance = Float(Double(values[3]) / length)
            guard distance.isFinite else { return nil }
        }
    }

    static func apply(_ base: MeshData, _ plane: Plane) -> (MeshData, [String]) {
        let source = MeshValidation.topology(base)
        guard !source.report.hasInvalidFaces else { return (base, ["clip skipped on invalid mesh"]) }
        let normal = SIMD3<Double>(plane.normal)
        let extent = max(Double((base.bounds.high - base.bounds.low).max()), 1e-12)
        let epsilon = extent * 1e-7
        let distances = source.positions.map { point -> Double in
            let d = simd_dot(normal, SIMD3<Double>(point)) - Double(plane.distance)
            return abs(d) <= epsilon ? 0 : d
        }
        guard distances.contains(where: { $0 > 0 }) else { return (base, []) }
        guard distances.contains(where: { $0 < 0 }) else {
            return (base, ["clip would remove the entire part; kept the original part"])
        }

        func projected(_ p: SIMD3<Double>) -> SIMD3<Float> {
            SIMD3<Float>(p - normal * (simd_dot(normal, p) - Double(plane.distance)))
        }
        var mesh = MeshData()
        var retained: [Int: UInt32] = [:]
        var intersections: [MeshValidation.Edge: UInt32] = [:]
        var positions: [MeshValidation.Edge: SIMD3<Float>] = [:]
        func retain(_ raw: Int, _ weld: Int) -> UInt32 {
            if let id = retained[raw] { return id }
            let p = source.positions[weld]
            let id = mesh.add(distances[weld] == 0 ? projected(SIMD3<Double>(p)) : p, base.normal(raw))
            retained[raw] = id
            return id
        }
        func intersect(_ a: Int, _ b: Int, _ u: Int, _ v: Int) -> UInt32 {
            if distances[u] == 0 { return retain(a, u) }
            if distances[v] == 0 { return retain(b, v) }
            let edge = MeshValidation.Edge(a, b)
            if let id = intersections[edge] { return id }
            let pair = MeshValidation.Edge(u, v)
            let t = distances[u] / (distances[u] - distances[v])
            let p: SIMD3<Float>
            if let position = positions[pair] {
                p = position
            } else {
                let start = SIMD3<Double>(source.positions[u]), end = SIMD3<Double>(source.positions[v])
                p = projected(start + (end - start) * t)
                positions[pair] = p
            }
            let n = simd_mix(base.normal(a), base.normal(b), SIMD3(repeating: Float(t)))
            let id = mesh.add(p, simd_length_squared(n) > 1e-12 ? simd_normalize(n) : base.normal(a))
            intersections[edge] = id
            return id
        }

        for i in stride(from: 0, to: base.indices.count, by: 3) {
            let corners = [Int(base.indices[i]), Int(base.indices[i + 1]), Int(base.indices[i + 2])]
            var polygon: [UInt32] = []
            for j in corners.indices {
                let a = corners[j], b = corners[(j + 1) % 3]
                let u = source.vertexIDs[a], v = source.vertexIDs[b]
                if distances[u] <= 0 { polygon.append(retain(a, u)) }
                if (distances[u] < 0 && distances[v] > 0) || (distances[u] > 0 && distances[v] < 0) {
                    polygon.append(intersect(a, b, u, v))
                }
            }
            if polygon.count >= 3 {
                for j in 2..<polygon.count { mesh.indices += [polygon[0], polygon[j - 1], polygon[j]] }
            }
        }
        guard !mesh.indices.isEmpty else { return (base, ["clip would remove the entire part; kept the original part"]) }
        guard mesh.vertexCount < StageGenerators.maxVertices else { return (base, ["clip exceeded the vertex budget"]) }
        let cut = MeshValidation.topology(mesh)
        guard !cut.report.hasInvalidFaces else { return (base, ["clip produced degenerate geometry; kept the original part"]) }
        if source.report.openEdges == 0 {
            guard source.report.isClosed else { return (base, ["clip could not seal a non-manifold or inconsistently wound mesh"]) }
            guard seal(&mesh, topology: cut, normal: plane.normal) else {
                return (base, ["clip section could not be triangulated; kept the original part"])
            }
            let sealed = MeshValidation.check(mesh)
            guard sealed.isClosed else {
                return (base, ["clip section could not be sealed (\(sealed.openEdges) open edges, \(sealed.degenerateTriangles) degenerate triangles, \(sealed.inconsistentWinding) winding conflicts); kept the original part"])
            }
        }
        return (mesh, [])
    }

    static func closePlanarRims(_ mesh: MeshData) -> MeshData {
        let topology = MeshValidation.topology(mesh)
        guard !topology.report.hasInvalidFaces, !topology.boundary.isEmpty,
              let loops = boundaries(topology.boundary) else { return mesh }
        let tolerance = max((mesh.bounds.high - mesh.bounds.low).max() * 1e-6, 1e-12)
        var output = mesh
        for loop in loops {
            let points = loop.map { topology.positions[$0] }
            let origin = points[0]
            let cross = points.indices.reduce(SIMD3<Float>.zero) { sum, i in
                sum + simd_cross(points[i] - origin, points[(i + 1) % points.count] - origin)
            }
            guard simd_length_squared(cross) > 0 else { return mesh }
            let normal = simd_normalize(cross)
            guard points.allSatisfy({ abs(simd_dot($0 - origin, normal)) <= tolerance }) else { return mesh }
            let segments = loop.indices.map { i in
                MeshValidation.EdgeUse(from: loop[(i + 1) % loop.count], to: loop[i])
            }
            let cap = MeshValidation.Topology(positions: topology.positions, vertexIDs: [], boundary: segments, report: MeshReport())
            guard seal(&output, topology: cap, normal: normal) else { return mesh }
        }
        return MeshValidation.check(output).isClosed ? output : mesh
    }

    private static func boundaries(_ edges: [MeshValidation.EdgeUse]) -> [[Int]]? {
        var next: [Int: Int] = [:]
        // Reverse the exposed triangle edges so the new section opposes them.
        for edge in edges {
            guard next.updateValue(edge.from, forKey: edge.to) == nil else { return nil }
        }
        var loops: [[Int]] = []
        for first in next.keys.sorted() where next[first] != nil {
            var loop: [Int] = []
            var current = first
            repeat {
                loop.append(current)
                guard let following = next.removeValue(forKey: current) else { return nil }
                current = following
            } while current != first
            guard loop.count >= 3 else { return nil }
            loops.append(loop)
        }
        return loops
    }

    private static func seal(_ mesh: inout MeshData, topology: MeshValidation.Topology, normal: SIMD3<Float>) -> Bool {
        if topology.boundary.isEmpty { return true }
        guard let loops = boundaries(topology.boundary) else { return false }
        let seed = abs(normal.x) < 0.75 ? SIMD3<Float>(1, 0, 0) : SIMD3<Float>(0, 1, 0)
        let u = simd_normalize(simd_cross(seed, normal)), v = simd_cross(normal, u)
        let origin = SIMD3<Double>(topology.positions[loops[0][0]])
        let projected = topology.positions.map { point -> SIMD2<Double> in
            let delta = SIMD3<Double>(point) - origin
            return SIMD2(simd_dot(delta, SIMD3<Double>(u)), simd_dot(delta, SIMD3<Double>(v)))
        }
        func area(_ loop: [Int]) -> Double {
            loop.indices.reduce(0) { sum, i in
                let a = projected[loop[i]], b = projected[loop[(i + 1) % loop.count]]
                return sum + a.x * b.y - b.x * a.y
            }
        }
        func contains(_ point: SIMD2<Double>, in loop: [Int]) -> Bool {
            var inside = false
            for i in loop.indices {
                let a = projected[loop[i]], b = projected[loop[(i + 1) % loop.count]]
                if (a.y > point.y) != (b.y > point.y),
                   point.x < a.x + (b.x - a.x) * (point.y - a.y) / (b.y - a.y) { inside.toggle() }
            }
            return inside
        }
        let areas = loops.map(area)
        let parents = loops.indices.map { i in
            loops.indices.filter { j in
                abs(areas[j]) > abs(areas[i]) && contains(projected[loops[i][0]], in: loops[j])
            }.min { abs(areas[$0]) < abs(areas[$1]) }
        }
        func depth(_ i: Int) -> Int {
            var count = 0
            var parent = parents[i]
            while let j = parent {
                count += 1
                parent = parents[j]
            }
            return count
        }
        var caps: [Int: UInt32] = [:]
        func vertex(_ id: Int) -> UInt32 {
            if let index = caps[id] { return index }
            let index = mesh.add(topology.positions[id], normal)
            caps[id] = index
            return index
        }
        func cross(_ a: SIMD2<Double>, _ b: SIMD2<Double>, _ c: SIMD2<Double>) -> Double {
            (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
        }
        for i in loops.indices where depth(i).isMultiple(of: 2) {
            var outline = areas[i] > 0 ? loops[i] : Array(loops[i].reversed())
            let holes = loops.indices.filter { parents[$0] == i }.map { areas[$0] < 0 ? loops[$0] : Array(loops[$0].reversed()) }
            let exterior = outline
            for hole in holes {
                let h = hole.indices.max { projected[hole[$0]].x < projected[hole[$1]].x } ?? 0
                let start = hole[h]
                let a = projected[start]
                func visible(_ end: Int) -> Bool {
                    let b = projected[end], midpoint = (a + b) / 2
                    guard contains(midpoint, in: exterior), !holes.contains(where: { contains(midpoint, in: $0) }) else { return false }
                    for loop in [outline] + holes {
                        for j in loop.indices {
                            let u = loop[j], v = loop[(j + 1) % loop.count]
                            if u == start || u == end || v == start || v == end { continue }
                            let c = projected[u], d = projected[v]
                            guard simd_max(simd_min(a, b), simd_min(c, d)).x <= simd_min(simd_max(a, b), simd_max(c, d)).x,
                                  simd_max(simd_min(a, b), simd_min(c, d)).y <= simd_min(simd_max(a, b), simd_max(c, d)).y else { continue }
                            if cross(a, b, c) * cross(a, b, d) <= 0 && cross(c, d, a) * cross(c, d, b) <= 0 { return false }
                        }
                    }
                    return true
                }
                guard let j = outline.indices.filter({ visible(outline[$0]) }).min(by: {
                    simd_distance_squared(a, projected[outline[$0]]) < simd_distance_squared(a, projected[outline[$1]])
                }) else { return false }
                let bridge = Array(hole[h...]) + Array(hole[..<h]) + [start, outline[j]]
                outline.insert(contentsOf: bridge, at: j + 1)
            }
            // The cut inherits intermediate points along side-triangle edges.
            // Keep them in the cap so every boundary edge has an opposite use.
            var remaining = outline
            while remaining.count > 3 {
                let count = remaining.count
                guard let ear = remaining.indices.first(where: { j in
                    let a = projected[remaining[(j + count - 1) % count]]
                    let b = projected[remaining[j]]
                    let c = projected[remaining[(j + 1) % count]]
                    guard cross(a, b, c) > 0 else { return false }
                    if count == 4 {
                        let last = projected[remaining[(j + 2) % count]]
                        guard cross(a, c, last) > 0 else { return false }
                    }
                    return !remaining.contains { id in
                        let p = projected[id]
                        return p != a && p != b && p != c
                            && cross(a, b, p) >= 0 && cross(b, c, p) >= 0 && cross(c, a, p) >= 0
                    }
                }) else { return false }
                mesh.indices += [vertex(remaining[(ear + count - 1) % count]), vertex(remaining[ear]),
                                 vertex(remaining[(ear + 1) % count])]
                remaining.remove(at: ear)
            }
            guard cross(projected[remaining[0]], projected[remaining[1]], projected[remaining[2]]) > 0 else { return false }
            mesh.indices += remaining.map(vertex)
        }
        return mesh.vertexCount < StageGenerators.maxVertices
    }
}
