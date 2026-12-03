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
    static func make(_ kind: String) -> MeshData? {
        switch kind {
        case "box", "roundedbox": return roundedBox()
        case "cyl", "cylinder": return machined(top: 0.5)
        case "cone": return machined(top: 0.035)
        case "frustum": return machined(top: 0.25)
        case "tube": return machined(top: 0.5, hollow: true)
        case "sphere": return sphere()
        case "capsule": return capsule()
        case "torus": return torus()
        default: return nil
        }
    }

    /// Fillet the cross-section before revolving it. Four segments per arc
    /// leave intact planes for the caps and a smooth transition into the wall.
    static func machined(top: Float, hollow: Bool = false) -> MeshData {
        let inner: Float = 0.34
        let points: [SIMD2<Float>] = hollow
            ? [SIMD2(0.5, -0.5), SIMD2(top, 0.5), SIMD2(inner, 0.5), SIMD2(inner, -0.5)]
            : [SIMD2(0, -0.5), SIMD2(0.5, -0.5), SIMD2(top, 0.5), SIMD2(0, 0.5)]
        var profile: [SIMD2<Float>] = []
        for i in points.indices {
            let p = points[i]
            if !hollow && (i == 0 || i == points.count - 1) {
                profile.append(p)
                continue
            }
            let before = p - points[(i + points.count - 1) % points.count]
            let after = points[(i + 1) % points.count] - p
            let a = simd_normalize(before), b = simd_normalize(after)
            let turn = acos(min(1, max(-1, simd_dot(a, b))))
            let tangent = tan(turn / 2)
            let distance = min(0.045 * tangent, 0.4 * min(simd_length(before), simd_length(after)))
            let radius = distance / tangent
            let normal = SIMD2(a.y, -a.x)
            let center = p - a * distance - normal * radius
            for step in 0...4 {
                let theta = turn * Float(step) / 4
                let radial = normal * cos(theta) + a * sin(theta)
                profile.append(center + radius * radial)
            }
        }
        if hollow { profile.append(profile[0]) }
        return lathe(profile: profile.map { (radius: $0.x, y: $0.y) })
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

    /// Adds a triangle, swapping two corners if its winding disagrees with the vertex normals.
    /// Zero-area triangles (for example at a lathe pole) are dropped.
    private static func triangle(_ m: inout MeshData, _ a: UInt32, _ b: UInt32, _ c: UInt32) {
        let v = m.vertices
        func pos(_ i: UInt32) -> SIMD3<Float> { let k = Int(i) * 6; return SIMD3(v[k], v[k + 1], v[k + 2]) }
        func nor(_ i: UInt32) -> SIMD3<Float> { let k = Int(i) * 6; return SIMD3(v[k + 3], v[k + 4], v[k + 5]) }
        let facing = simd_cross(pos(b) - pos(a), pos(c) - pos(a))
        guard simd_length_squared(facing) > 1e-14 else { return }
        if simd_dot(facing, nor(a) + nor(b) + nor(c)) < 0 {
            m.indices += [a, c, b]
        } else {
            m.indices += [a, b, c]
        }
    }

    /// Revolves a (radius, height) profile around the y axis. Normals come from the profile tangent, so a repeated
    /// profile point gives a crisp edge (a flat cap or rim). Points on the axis get a straight up or down normal.
    static func lathe(profile: [(radius: Float, y: Float)], segments: Int = 64) -> MeshData {
        var m = MeshData()
        let count = profile.count
        guard count >= 2, segments >= 3 else { return m }
        var normals: [SIMD2<Float>] = []
        for i in 0..<count {
            let prev = profile[max(i - 1, 0)], next = profile[min(i + 1, count - 1)]
            let t = SIMD2<Float>(next.radius - prev.radius, next.y - prev.y)
            // Rotating the tangent gives the outward normal for a profile that climbs the outer wall.
            let n = SIMD2<Float>(t.y, -t.x)
            let len = simd_length(n)
            var normal = len > 1e-9 ? n / len : SIMD2<Float>(0, 1)
            if profile[i].radius <= 0 { normal = SIMD2<Float>(0, i == 0 ? -1 : 1) }
            normals.append(normal)
        }
        for i in 0..<count {
            let r = profile[i].radius, y = profile[i].y, nr = normals[i]
            for s in 0...segments {
                let theta = 2 * Float.pi * Float(s) / Float(segments)
                let c = cos(theta), sn = sin(theta)
                _ = m.add(SIMD3(c * r, y, sn * r), SIMD3(c * nr.x, nr.y, sn * nr.x))
            }
        }
        let stride = UInt32(segments + 1)
        for i in 0..<(count - 1) {
            for s in 0..<segments {
                let a = UInt32(i) * stride + UInt32(s), c = a + stride
                triangle(&m, a, a + 1, c + 1)
                triangle(&m, a, c + 1, c)
            }
        }
        return m
    }

    /// A box with rounded edges and corners. Each corner is a quarter circle split into `cornerSegments` steps.
    /// Every surface point is the nearest point of an inner box plus `radius` along the offset, so normals are exact.
    static func roundedBox(radius r: Float = 0.06, cornerSegments: Int = 4) -> MeshData {
        var m = MeshData()
        let h: Float = 0.5, inner = h - r
        // Each face covers half of a corner (45 degrees), so each face takes half the segments.
        let half = max(1, cornerSegments / 2)
        var positive: [Float] = (0...half).map { inner + r * tan(Float($0) * (Float.pi / 4) / Float(half)) }
        positive[half] = h
        let line = positive.reversed().map { -$0 } + positive
        let w = UInt32(line.count)
        for axis in 0..<3 {
            for sign in [Float(-1), 1] {
                let u = (axis + 1) % 3, v = (axis + 2) % 3
                let base = UInt32(m.vertices.count / 6)
                for j in line.indices {
                    for i in line.indices {
                        var q = SIMD3<Float>.zero
                        q[axis] = sign * h
                        q[u] = line[i]
                        q[v] = line[j]
                        let c = SIMD3(min(max(q.x, -inner), inner), min(max(q.y, -inner), inner), min(max(q.z, -inner), inner))
                        let n = simd_normalize(q - c)
                        _ = m.add(c + n * r, n)
                    }
                }
                for j in 0..<(line.count - 1) {
                    for i in 0..<(line.count - 1) {
                        let a = base + UInt32(j) * w + UInt32(i)
                        triangle(&m, a, a + 1, a + w + 1)
                        triangle(&m, a, a + w + 1, a + w)
                    }
                }
            }
        }
        return m
    }

    /// Capsule: a cylinder of diameter 0.5 with hemispherical caps, 1 unit tall, along y.
    static func capsule(segments: Int = 40, arc: Int = 8) -> MeshData {
        let r: Float = 0.25
        var profile: [(radius: Float, y: Float)] = []
        for k in 0...arc {
            let a = -Float.pi / 2 + (Float.pi / 2) * Float(k) / Float(arc)
            profile.append((max(0, r * cos(a)), -r + r * sin(a)))
        }
        for k in 0...arc {
            let a = (Float.pi / 2) * Float(k) / Float(arc)
            profile.append((max(0, r * cos(a)), r + r * sin(a)))
        }
        return lathe(profile: profile, segments: segments)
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
