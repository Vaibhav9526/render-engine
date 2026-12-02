import Foundation
import Metal
import simd

/// Interleaved position+normal vertices (6 floats each) and 32-bit indices.
struct MeshData {
    var vertices: [Float] = []
    var indices: [UInt32] = []

    mutating func add(_ p: SIMD3<Float>, _ n: SIMD3<Float>) -> UInt32 {
        vertices.append(contentsOf: [p.x, p.y, p.z, n.x, n.y, n.z])
        return UInt32(vertices.count / 6 - 1)
    }
}

enum MeshFactory {
    static func make(_ kind: String) -> MeshData {
        switch kind {
        case "sphere": return sphere()
        case "cylinder": return cylinder()
        case "torus": return torus()
        case "cone": return cone()
        case "gear": return gear()
        default: return box()
        }
    }

    static func box() -> MeshData {
        var m = MeshData()
        let faces: [(SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)] = [
            (.init(1, 0, 0), .init(0, 1, 0), .init(0, 0, 1)), (.init(-1, 0, 0), .init(0, 1, 0), .init(0, 0, -1)),
            (.init(0, 1, 0), .init(0, 0, 1), .init(1, 0, 0)), (.init(0, -1, 0), .init(0, 0, -1), .init(1, 0, 0)),
            (.init(0, 0, 1), .init(1, 0, 0), .init(0, 1, 0)), (.init(0, 0, -1), .init(-1, 0, 0), .init(0, 1, 0)),
        ]
        for (n, u, v) in faces {
            let c = n * 0.5
            let a = m.add(c - u * 0.5 - v * 0.5, n), b = m.add(c + u * 0.5 - v * 0.5, n)
            let d = m.add(c + u * 0.5 + v * 0.5, n), e = m.add(c - u * 0.5 + v * 0.5, n)
            m.indices += [a, b, d, a, d, e]
        }
        return m
    }

    static func sphere(segments: Int = 40, rings: Int = 24) -> MeshData {
        var m = MeshData()
        for r in 0...rings {
            let phi = Float.pi * Float(r) / Float(rings)
            for s in 0...segments {
                let theta = 2 * Float.pi * Float(s) / Float(segments)
                let n = SIMD3<Float>(sin(phi) * cos(theta), cos(phi), sin(phi) * sin(theta))
                _ = m.add(n * 0.5, n)
            }
        }
        let stride = UInt32(segments + 1)
        for r in 0..<rings {
            for s in 0..<segments {
                let a = UInt32(r) * stride + UInt32(s), b = a + stride
                m.indices += [a, b, a + 1, a + 1, b, b + 1]
            }
        }
        return m
    }

    static func cylinder(segments: Int = 40) -> MeshData {
        var m = MeshData()
        for s in 0...segments {
            let t = 2 * Float.pi * Float(s) / Float(segments)
            let n = SIMD3<Float>(cos(t), 0, sin(t))
            _ = m.add(n * 0.5 + SIMD3(0, 0.5, 0), n)
            _ = m.add(n * 0.5 - SIMD3(0, 0.5, 0), n)
        }
        for s in 0..<segments {
            let a = UInt32(s * 2)
            m.indices += [a, a + 1, a + 2, a + 2, a + 1, a + 3]
        }
        for (y, ny) in [(Float(0.5), Float(1)), (Float(-0.5), Float(-1))] {
            let center = m.add(SIMD3(0, y, 0), SIMD3(0, ny, 0))
            var ring: [UInt32] = []
            for s in 0...segments {
                let t = 2 * Float.pi * Float(s) / Float(segments)
                ring.append(m.add(SIMD3(cos(t) * 0.5, y, sin(t) * 0.5), SIMD3(0, ny, 0)))
            }
            for s in 0..<segments {
                m.indices += ny > 0 ? [center, ring[s + 1], ring[s]] : [center, ring[s], ring[s + 1]]
            }
        }
        return m
    }

    static func cone(segments: Int = 40) -> MeshData {
        var m = MeshData()
        let slope: Float = 0.5
        for s in 0...segments {
            let t = 2 * Float.pi * Float(s) / Float(segments)
            let n = simd_normalize(SIMD3(cos(t), slope, sin(t)))
            _ = m.add(SIMD3(0, 0.5, 0), n)
            _ = m.add(SIMD3(cos(t) * 0.5, -0.5, sin(t) * 0.5), n)
        }
        for s in 0..<segments {
            let a = UInt32(s * 2)
            m.indices += [a, a + 1, a + 3]
        }
        let center = m.add(SIMD3(0, -0.5, 0), SIMD3(0, -1, 0))
        var ring: [UInt32] = []
        for s in 0...segments {
            let t = 2 * Float.pi * Float(s) / Float(segments)
            ring.append(m.add(SIMD3(cos(t) * 0.5, -0.5, sin(t) * 0.5), SIMD3(0, -1, 0)))
        }
        for s in 0..<segments { m.indices += [center, ring[s], ring[s + 1]] }
        return m
    }

    static func torus(major: Float = 0.36, minor: Float = 0.14, segments: Int = 48, sides: Int = 20) -> MeshData {
        var m = MeshData()
        for i in 0...segments {
            let u = 2 * Float.pi * Float(i) / Float(segments)
            let center = SIMD3<Float>(cos(u) * major, 0, sin(u) * major)
            for j in 0...sides {
                let v = 2 * Float.pi * Float(j) / Float(sides)
                let dir = SIMD3<Float>(cos(u) * cos(v), sin(v), sin(u) * cos(v))
                _ = m.add(center + dir * minor, dir)
            }
        }
        let stride = UInt32(sides + 1)
        for i in 0..<segments {
            for j in 0..<sides {
                let a = UInt32(i) * stride + UInt32(j), b = a + stride
                m.indices += [a, b, a + 1, a + 1, b, b + 1]
            }
        }
        return m
    }

    /// A flat-shaded spur gear: teeth around a hub, extruded 0.2 thick.
    static func gear(teeth: Int = 12) -> MeshData {
        var m = MeshData()
        let rOuter: Float = 0.5, rInner: Float = 0.38, half: Float = 0.1
        var outline: [SIMD2<Float>] = []
        for i in 0..<teeth {
            let a = 2 * Float.pi * Float(i) / Float(teeth), step = 2 * Float.pi / Float(teeth)
            for (f, r) in [(Float(0.0), rInner), (0.2, rOuter), (0.5, rOuter), (0.7, rInner)] {
                let t = a + step * f
                outline.append(SIMD2(cos(t) * r, sin(t) * r))
            }
        }
        for i in outline.indices {
            let p = outline[i], q = outline[(i + 1) % outline.count]
            let e = q - p
            let n = simd_normalize(SIMD3<Float>(e.y, 0, -e.x))
            let n3 = SIMD3<Float>(n.x, 0, n.z)
            let a = m.add(SIMD3(p.x, -half, p.y), n3), b = m.add(SIMD3(q.x, -half, q.y), n3)
            let c = m.add(SIMD3(q.x, half, q.y), n3), d = m.add(SIMD3(p.x, half, p.y), n3)
            m.indices += [a, b, c, a, c, d]
        }
        for (y, ny) in [(half, Float(1)), (-half, Float(-1))] {
            let center = m.add(SIMD3(0, y, 0), SIMD3(0, ny, 0))
            let ring = outline.map { m.add(SIMD3($0.x, y, $0.y), SIMD3(0, ny, 0)) }
            for i in ring.indices {
                let j = (i + 1) % ring.count
                m.indices += ny > 0 ? [center, ring[j], ring[i]] : [center, ring[i], ring[j]]
            }
        }
        return m
    }
}

final class GPUMesh {
    let vertexBuffer: MTLBuffer
    let indexBuffer: MTLBuffer
    let indexCount: Int

    init?(_ data: MeshData, device: MTLDevice) {
        guard
            let v = device.makeBuffer(bytes: data.vertices, length: data.vertices.count * 4, options: .storageModeShared),
            let i = device.makeBuffer(bytes: data.indices, length: data.indices.count * 4, options: .storageModeShared)
        else { return nil }
        vertexBuffer = v
        indexBuffer = i
        indexCount = data.indices.count
    }
}

enum Mat {
    static func translation(_ t: SIMD3<Float>) -> float4x4 {
        var m = matrix_identity_float4x4
        m.columns.3 = SIMD4(t, 1)
        return m
    }

    static func scale(_ s: SIMD3<Float>) -> float4x4 {
        float4x4(diagonal: SIMD4(s, 1))
    }

    static func rotation(_ e: SIMD3<Float>) -> float4x4 {
        func axis(_ a: Float, _ v: SIMD3<Float>) -> float4x4 { float4x4(simd_quatf(angle: a, axis: v)) }
        return axis(e.y, SIMD3(0, 1, 0)) * axis(e.x, SIMD3(1, 0, 0)) * axis(e.z, SIMD3(0, 0, 1))
    }

    /// Right-handed perspective with Metal's 0...1 depth range.
    static func perspective(fovY: Float, aspect: Float, near: Float, far: Float) -> float4x4 {
        let y = 1 / tan(fovY / 2), x = y / aspect, z = far / (near - far)
        return float4x4(columns: (SIMD4(x, 0, 0, 0), SIMD4(0, y, 0, 0), SIMD4(0, 0, z, -1), SIMD4(0, 0, z * near, 0)))
    }

    static func lookAt(eye: SIMD3<Float>, target: SIMD3<Float>, up: SIMD3<Float>) -> float4x4 {
        let f = simd_normalize(target - eye)
        let s = simd_normalize(simd_cross(f, up))
        let u = simd_cross(s, f)
        return float4x4(columns: (
            SIMD4(s.x, u.x, -f.x, 0), SIMD4(s.y, u.y, -f.y, 0), SIMD4(s.z, u.z, -f.z, 0),
            SIMD4(-simd_dot(s, eye), -simd_dot(u, eye), simd_dot(f, eye), 1)
        ))
    }
}
