import simd

enum GeometryShell {
    static func apply(_ surface: MeshData, clipped: MeshData, plane: GeometryClip.Plane?, thickness: Float, cutFacing: Bool = false)
        -> (MeshData, [String]) {
        let visible = clipped.bounds
        let extent = (visible.high - visible.low).min()
        func solid(_ warning: String) -> (MeshData, [String]) {
            let mesh = GeometryClip.closePlanarRims(clipped)
            return (mesh, [warning + (MeshValidation.check(mesh).isClosed ? "; kept the solid part" : "; kept the original surface")])
        }
        guard thickness.isFinite, thickness > 0 else {
            return (clipped, ["thick must be a finite positive distance; ignored"])
        }
        guard thickness < extent / 2 else {
            return solid("thick must be less than half the thinnest extent")
        }

        let topology = MeshValidation.topology(surface)
        guard !topology.report.hasInvalidFaces, topology.report.nonManifoldEdges == 0,
              topology.report.inconsistentWinding == 0 else {
            return solid("thick needs a consistently wound manifold surface")
        }
        guard surface.vertexCount * 2 + topology.boundary.count * 4 < StageGenerators.maxVertices else {
            return solid("thick exceeded the vertex budget")
        }

        var directions = [[SIMD3<Float>]](repeating: [], count: topology.positions.count)
        for i in 0..<surface.vertexCount {
            let n = surface.normal(i)
            guard simd_length_squared(n) > 1e-12 else { continue }
            let id = topology.vertexIDs[i]
            let unit = simd_normalize(n)
            if !directions[id].contains(where: { simd_dot(unit, $0) > 0.99999 }) {
                directions[id].append(unit)
            }
        }
        var inner = zip(topology.positions, directions).map { point, normals -> SIMD3<Float> in
            guard let first = normals.first else { return point }
            if normals.count == 1 { return point - thickness * first }
            // Solve n · offset = t across hard corners. The small diagonal selects the minimum-length miter.
            var system = matrix_identity_float3x3 * 0.0001
            var sum = SIMD3<Float>.zero
            for n in normals {
                system += simd_float3x3(n * n.x, n * n.y, n * n.z)
                sum += n
            }
            return point - thickness * (system.inverse * sum)
        }

        // At a tight bend the requested offset can fold through the next ring. Keep the opening with a thinner wall.
        func inverted() -> Bool {
            for i in stride(from: 0, to: surface.indices.count, by: 3) {
                let a = Int(surface.indices[i]), b = Int(surface.indices[i + 1]), c = Int(surface.indices[i + 2])
                let x = inner[topology.vertexIDs[a]], y = inner[topology.vertexIDs[b]], z = inner[topology.vertexIDs[c]]
                let outward = simd_cross(surface.position(b) - surface.position(a), surface.position(c) - surface.position(a))
                if simd_dot(outward, simd_cross(y - x, z - x)) <= 0 { return true }
            }
            return false
        }
        var reductions = 0
        while inverted() {
            guard plane != nil || cutFacing, reductions < 5 else { return solid("thick collapsed or inverted the inner wall") }
            for i in inner.indices { inner[i] = (inner[i] + topology.positions[i]) * 0.5 }
            reductions += 1
        }
        var mesh = surface
        let offset = UInt32(surface.vertexCount)
        for i in 0..<surface.vertexCount { _ = mesh.add(inner[topology.vertexIDs[i]], -surface.normal(i)) }
        for i in stride(from: 0, to: surface.indices.count, by: 3) {
            mesh.indices += [offset + surface.indices[i], offset + surface.indices[i + 2], offset + surface.indices[i + 1]]
        }
        for edge in topology.boundary {
            let a = topology.positions[edge.from], b = topology.positions[edge.to]
            let c = inner[edge.from], d = inner[edge.to]
            let cross = simd_cross(a - b, c - b)
            guard simd_length_squared(cross) > 0 else { return solid("thick collapsed a boundary rim") }
            let n = simd_normalize(cross)
            let start = mesh.add(b, n)
            _ = mesh.add(a, n)
            _ = mesh.add(c, n)
            _ = mesh.add(d, n)
            mesh.indices += [start, start + 1, start + 2, start, start + 2, start + 3]
        }
        guard MeshValidation.check(mesh).isClosed else { return solid("thick could not seal a consistent inner wall") }
        if let plane {
            // Intersect both walls on the same plane so the section is a flat rim around the cavity.
            let (cutShell, warnings) = GeometryClip.apply(mesh, plane)
            if !warnings.isEmpty { return solid("thick could not seal the clipped rim: " + warnings.joined(separator: ", ")) }
            return (cutShell, [])
        }
        return (mesh, [])
    }
}
