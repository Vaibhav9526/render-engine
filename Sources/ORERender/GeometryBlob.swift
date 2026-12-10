import OREScene
import simd

enum GeometryBlob {
    private struct Primitive {
        let a: SIMD3<Float>
        let b: SIMD3<Float>
        let r1: Float
        let r2: Float

        // A tapered capsule is the envelope of balls with a linearly changing radius.
        func distance(_ p: SIMD3<Float>) -> Float {
            let span = b - a
            let length = simd_length(span)
            let delta = r2 - r1
            guard length > abs(delta) else {
                return r1 >= r2 ? simd_distance(p, a) - r1 : simd_distance(p, b) - r2
            }
            let direction = span / length
            let relative = p - a
            let along = simd_dot(relative, direction)
            let radial = simd_length(relative - direction * along)
            let slope = delta / length
            let t = min(max(along + radial * slope / sqrt(max(1 - slope * slope, 1e-8)), 0), length)
            return simd_length(relative - direction * t) - (r1 + slope * t)
        }
    }

    static func build(_ shape: StageShape) -> (MeshData, [String]) {
        var warnings: [String] = []
        func fallback(_ warning: String) -> (MeshData, [String]) {
            (StageGenerators.sphere(r: 0.15, dome: false, seg: 24, start: 0, sweep: 2 * .pi), warnings + [warning])
        }
        let balls = shape.balls ?? []
        guard !balls.isEmpty else { return fallback("blob needs at least one ball; used a small sphere") }
        let sticks = shape.sticks ?? []
        let budget = 64
        if balls.count > budget || sticks.count > budget - min(balls.count, budget) {
            warnings.append("blob primitive limit is 64; ignored additional entries")
        }
        func usable(_ row: [Float], count: Int) -> Bool {
            row.count == count && row.allSatisfy { $0.isFinite && abs($0) <= 100_000 }
        }
        var primitives: [Primitive] = []
        for row in balls.prefix(budget) {
            guard usable(row, count: 4), row[3] > 0 else { continue }
            let centre = SIMD3(row[0], row[1], row[2])
            primitives.append(Primitive(a: centre, b: centre, r1: row[3], r2: row[3]))
        }
        if primitives.count != min(balls.count, budget) { warnings.append("ignored invalid ball coordinates or radii") }
        guard !primitives.isEmpty else { return fallback("blob has no usable balls; used a small sphere") }
        let stickCount = min(sticks.count, budget - min(balls.count, budget))
        let ballCount = primitives.count
        for row in sticks.prefix(stickCount) {
            guard usable(row, count: 8), row[6] > 0, row[7] > 0 else { continue }
            primitives.append(Primitive(a: SIMD3(row[0], row[1], row[2]), b: SIMD3(row[3], row[4], row[5]), r1: row[6], r2: row[7]))
        }
        if primitives.count != ballCount + stickCount { warnings.append("ignored invalid stick endpoints or radii") }

        let requestedBlend = shape.blend ?? 0.3
        let blend = requestedBlend.isFinite ? min(max(requestedBlend, 0.05), 1) : 0.3
        if requestedBlend != blend { warnings.append("blend must be in 0.05...1; used \(blend)") }
        let requestedDetail = shape.detail ?? 5
        let detail = min(max(requestedDetail, 2), 8)
        if requestedDetail != detail { warnings.append("detail must be in 2...8; used \(detail)") }

        var low = SIMD3<Float>(repeating: .infinity), high = -low
        for primitive in primitives {
            low = simd_min(low, simd_min(primitive.a - primitive.r1, primitive.b - primitive.r2))
            high = simd_max(high, simd_max(primitive.a + primitive.r1, primitive.b + primitive.r2))
        }
        let extent = (high - low).max()
        guard extent.isFinite, extent > 1e-6 else { return fallback("blob bounds collapsed; used a small sphere") }

        func field(_ point: SIMD3<Float>) -> Float {
            var distance = primitives[0].distance(point)
            for primitive in primitives.dropFirst() {
                let other = primitive.distance(point)
                let overlap = max(blend - abs(distance - other), 0) / blend
                distance = min(distance, other) - blend * overlap * overlap * 0.25
            }
            return distance
        }

        let resolution = 16 + detail * 4
        let padding = blend + extent / Float(resolution) * 2
        let origin = low - padding
        let span = high - low + 2 * padding
        let step = span.max() / Float(resolution)
        let nx = min(resolution, max(2, Int(ceil(span.x / step))))
        let ny = min(resolution, max(2, Int(ceil(span.y / step))))
        let nz = min(resolution, max(2, Int(ceil(span.z / step))))
        let strides = [1, nx + 1, (nx + 1) * (ny + 1)]
        let cornerOffsets = (0..<8).map { c in
            SIMD3(c & 1, (c >> 1) & 1, (c >> 2) & 1)
        }
        let corners = cornerOffsets.map { $0.x + $0.y * strides[1] + $0.z * strides[2] }
        let edges = (0..<3).flatMap { axis in
            (0..<8).filter { $0 & (1 << axis) == 0 }.map { ($0, $0 | (1 << axis)) }
        }
        func index(_ x: Int, _ y: Int, _ z: Int) -> Int { x + y * strides[1] + z * strides[2] }
        var values: [Float] = []
        values.reserveCapacity(strides[2] * (nz + 1))
        for z in 0...nz {
            for y in 0...ny {
                for x in 0...nx {
                    values.append(field(origin + step * SIMD3(Float(x), Float(y), Float(z))))
                }
            }
        }

        var mesh = MeshData()
        var vertices = [UInt32](repeating: .max, count: values.count)
        let h = step * 0.04
        for z in 0..<nz {
            for y in 0..<ny {
                for x in 0..<nx {
                    let cell = index(x, y, z)
                    let cellOrigin = origin + step * SIMD3(Float(x), Float(y), Float(z))
                    var total = SIMD3<Float>.zero
                    var count: Float = 0
                    for (a, b) in edges {
                        let da = values[cell + corners[a]], db = values[cell + corners[b]]
                        guard (da < 0) != (db < 0) else { continue }
                        let pa = SIMD3<Float>(cornerOffsets[a]), pb = SIMD3<Float>(cornerOffsets[b])
                        total += pa + (pb - pa) * (da / (da - db))
                        count += 1
                    }
                    guard count > 0 else { continue }
                    // Keep a vertex inside its own cell, even on grid-aligned level sets.
                    let position = cellOrigin + step * simd_clamp(total / count, SIMD3(repeating: 0.001), SIMD3(repeating: 0.999))
                    let dx = SIMD3(h, 0, 0), dy = SIMD3(0, h, 0), dz = SIMD3(0, 0, h)
                    let gradient = SIMD3(field(position + dx) - field(position - dx),
                                         field(position + dy) - field(position - dy),
                                         field(position + dz) - field(position - dz))
                    let length = simd_length(gradient)
                    vertices[cell] = mesh.add(position, length > 1e-12 ? gradient / length : SIMD3(0, 1, 0))
                }
            }
        }

        // Each sign-changing grid edge joins the four surrounding cell vertices.
        for z in 1..<nz {
            for y in 1..<ny {
                for x in 1..<nx {
                    let cell = index(x, y, z)
                    let inside = values[cell] < 0
                    for axis in 0..<3 where inside != (values[cell + strides[axis]] < 0) {
                        let u = strides[(axis + 1) % 3], v = strides[(axis + 2) % 3]
                        let a = vertices[cell], b = vertices[cell - u], c = vertices[cell - u - v], d = vertices[cell - v]
                        guard a != .max, b != .max, c != .max, d != .max else { continue }
                        mesh.indices += inside ? [a, b, c, a, c, d] : [a, c, b, a, d, c]
                    }
                }
            }
        }
        guard !mesh.indices.isEmpty else { return fallback("blob was smaller than the sampling grid; used a small sphere") }
        guard MeshValidation.check(mesh).isClosed else {
            return fallback("blob surface could not be closed at this detail; used a small sphere")
        }
        return (mesh, warnings)
    }
}
