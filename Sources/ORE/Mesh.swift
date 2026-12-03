import Foundation
import Metal
import simd

/// Interleaved position+normal vertices (6 floats each) and 32-bit indices.
public struct MeshData {
    public var vertices: [Float] = []
    public var indices: [UInt32] = []

    mutating func add(_ p: SIMD3<Float>, _ n: SIMD3<Float>) -> UInt32 {
        vertices.append(contentsOf: [p.x, p.y, p.z, n.x, n.y, n.z])
        return UInt32(vertices.count / 6 - 1)
    }
}

public enum MeshFactory {
    /// Unknown kinds fall back to a box.
    public static func make(_ kind: String) -> MeshData {
        switch kind {
        case "sphere": return sphere()
        case "cylinder": return cylinder()
        case "torus": return torus()
        case "cone": return cone()
        case "gear": return gear()
        case "roundedbox": return roundedBox()
        case "capsule": return capsule()
        case "hemisphere": return hemisphere()
        case "frustum": return frustum()
        case "spring": return spring()
        case "pipe": return pipe()
        case "piston": return piston()
        case "valve": return valve()
        case "vase": return vase()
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

    // MARK: Richer shapes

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
    static func lathe(profile: [(radius: Float, y: Float)], segments: Int = 40) -> MeshData {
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

    /// Sweeps a circle of `radius` along a centre line. `normals` must be unit and perpendicular to `tangents`.
    /// Open ends get flat caps.
    private static func sweep(_ m: inout MeshData, centres: [SIMD3<Float>], tangents: [SIMD3<Float>],
                              normals: [SIMD3<Float>], radius: Float, sides: Int) {
        let stride = UInt32(sides + 1)
        let base = UInt32(m.vertices.count / 6)
        for k in centres.indices {
            let t = tangents[k], n = normals[k], b = simd_cross(t, n)
            for j in 0...sides {
                let phi = 2 * Float.pi * Float(j) / Float(sides)
                let dir = cos(phi) * n + sin(phi) * b
                _ = m.add(centres[k] + dir * radius, dir)
            }
        }
        for k in 0..<(centres.count - 1) {
            for j in 0..<sides {
                let a = base + UInt32(k) * stride + UInt32(j), c = a + stride
                triangle(&m, a, a + 1, c + 1)
                triangle(&m, a, c + 1, c)
            }
        }
        for (k, sign) in [(0, Float(-1)), (centres.count - 1, Float(1))] {
            let centre = m.add(centres[k], sign * tangents[k])
            for j in 0..<sides {
                let r0 = base + UInt32(k) * stride + UInt32(j)
                triangle(&m, centre, r0, r0 + 1)
            }
        }
    }

    /// A box with rounded edges and corners. Each corner is a quarter circle split into `cornerSegments` steps.
    /// Every surface point is the nearest point of an inner box plus `radius` along the offset, so normals are exact.
    static func roundedBox(radius r: Float = 0.12, cornerSegments: Int = 4) -> MeshData {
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

    /// Dome with a flat base at y = -0.25 and its top at y = 0.25.
    static func hemisphere(segments: Int = 40, arc: Int = 16) -> MeshData {
        var profile: [(radius: Float, y: Float)] = [(0, -0.25), (0.5, -0.25), (0.5, -0.25)]
        for k in 1...arc {
            let a = (Float.pi / 2) * Float(k) / Float(arc)
            profile.append((max(0, 0.5 * cos(a)), -0.25 + 0.5 * sin(a)))
        }
        return lathe(profile: profile, segments: segments)
    }

    /// Truncated cone, 1 unit tall: radius 0.5 at the bottom, 0.25 at the top.
    static func frustum(segments: Int = 40) -> MeshData {
        lathe(profile: [(0, -0.5), (0.5, -0.5), (0.5, -0.5), (0.25, 0.5), (0.25, 0.5), (0, 0.5)], segments: segments)
    }

    /// Coil spring: 3.5 turns of a 0.05 wire around a 0.35 coil radius, 1 unit tall, along y.
    static func spring(turns: Float = 3.5, coil: Float = 0.35, wire: Float = 0.05, height: Float = 1,
                       stepsPerTurn: Int = 24, sides: Int = 10) -> MeshData {
        var m = MeshData()
        let steps = Int((turns * Float(stepsPerTurn)).rounded())
        let angle = 2 * Float.pi * turns
        let rise = height - 2 * wire
        var centres: [SIMD3<Float>] = [], tangents: [SIMD3<Float>] = [], normals: [SIMD3<Float>] = []
        for s in 0...steps {
            let theta = angle * Float(s) / Float(steps)
            centres.append(SIMD3(coil * cos(theta), -rise / 2 + rise * Float(s) / Float(steps), coil * sin(theta)))
            let tangent = simd_normalize(SIMD3(-coil * sin(theta), rise / angle, coil * cos(theta)))
            let radial = SIMD3<Float>(cos(theta), 0, sin(theta))
            tangents.append(tangent)
            normals.append(simd_normalize(radial - simd_dot(radial, tangent) * tangent))
        }
        sweep(&m, centres: centres, tangents: tangents, normals: normals, radius: wire, sides: sides)
        return m
    }

    /// Quarter-circle elbow: centre line radius 0.5 from (-0.5, 0) to (0, 0.5) in the xy plane, tube radius 0.12.
    static func pipe(radius: Float = 0.5, tube: Float = 0.12, sides: Int = 16, steps: Int = 24) -> MeshData {
        var m = MeshData()
        var centres: [SIMD3<Float>] = [], tangents: [SIMD3<Float>] = [], normals: [SIMD3<Float>] = []
        for s in 0...steps {
            let theta = Float.pi - (Float.pi / 2) * Float(s) / Float(steps)
            let radial = SIMD3<Float>(cos(theta), sin(theta), 0)
            centres.append(radial * radius)
            tangents.append(SIMD3(sin(theta), -cos(theta), 0))
            normals.append(radial)
        }
        sweep(&m, centres: centres, tangents: tangents, normals: normals, radius: tube, sides: sides)
        return m
    }

    /// Piston: a 0.76 wide body with a flat crown and three shallow ring grooves near the top.
    static func piston(segments: Int = 40) -> MeshData {
        let R: Float = 0.38
        var profile: [(radius: Float, y: Float)] = [(0, -0.30), (R, -0.30), (R, 0.03)]
        for g: Float in [0.07, 0.13, 0.19] {
            profile += [(R, g - 0.02), (R - 0.035, g - 0.01), (R - 0.035, g + 0.01), (R, g + 0.02)]
        }
        profile += [(R, 0.21), (0.36, 0.25), (0, 0.25)]
        return lathe(profile: profile, segments: segments)
    }

    /// Poppet valve: a thin stem with a mushroom head at the top, 0.69 tall.
    static func valve(segments: Int = 32) -> MeshData {
        lathe(profile: [
            (0, -0.35), (0.04, -0.35), (0.04, 0.24), (0.18, 0.24),
            (0.19, 0.27), (0.17, 0.31), (0.10, 0.33), (0, 0.34),
        ], segments: segments)
    }

    /// Bottle with a round belly, a narrow neck and a closed top, 1 unit tall.
    static func vase(segments: Int = 40) -> MeshData {
        lathe(profile: [
            (0, -0.5), (0.28, -0.5), (0.34, -0.46), (0.42, -0.25), (0.42, -0.05), (0.36, 0.1),
            (0.2, 0.22), (0.13, 0.3), (0.13, 0.42), (0.16, 0.47), (0.14, 0.5), (0, 0.5),
        ], segments: segments)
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
