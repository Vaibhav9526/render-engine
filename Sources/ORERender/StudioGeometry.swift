import CoreGraphics
import Metal
import OREScene
import simd

enum StageTiming {
    static let fade: Float = 0.35
    static let growth: Float = 0.65
    static let advance: Float = 0.12

    static func opacity(at time: Float) -> Float { min(1, max(0, time / fade)) }

    static func growth(for index: Int, at time: Float) -> Float {
        let t = min(1, max(0, (time - Float(index + 1) * advance) / growth))
        return t * t * (3 - 2 * t)
    }
}

final class StudioStage {
    let parts: [StudioPart]
    let hasTransparency: Bool
    var targets: StudioTargets?
    let shadow: StudioShadowFrame
    private let framing: StageFraming
    let projectedAspect: CGFloat
    private let supports: [Int?]

    init(scene: StageScene, device: MTLDevice) throws {
        guard (1...128).contains(scene.parts.count) else { throw StageError("A stage needs 1...128 parts") }
        let orbit = scene.orbit ?? StudioPartAnimation.defaultOrbit(for: scene.parts)
        guard (-2 * Float.pi...2 * Float.pi).contains(orbit) else {
            throw StageError("3D orbit rate must be between −2π and 2π radians per second")
        }
        let elevation = scene.elevation ?? StageFraming.defaultElevation
        guard (0...45).contains(elevation) else { throw StageError("3D elevation must be between 0 and 45 degrees") }
        var meshes: [String: (MeshData, GPUMesh)] = [:]
        var parts: [StudioPart] = []
        var low = SIMD3<Float>(repeating: .infinity)
        var high = -low
        var points: [(position: SIMD3<Float>, margin: Float)] = []
        var partIndices: [Int: Int] = [:]
        var angleBounds: [Float] = []
        for (index, raw) in scene.parts.enumerated() {
            // Engine-style repairs first (double rotation, stretch remap, from/to, arrow and pipe re-centring).
            let source = StageRepair.apply(raw).part
            let pos = source.pos ?? .zero
            var scale = source.scale ?? SIMD3(repeating: 1)
            let degrees = source.rot ?? .zero
            guard [pos, scale, degrees].allSatisfy({ v in
                [v.x, v.y, v.z].allSatisfy { $0.isFinite && abs($0) <= 10_000 }
            }), [scale.x, scale.y, scale.z].allSatisfy({ abs($0) >= 0.0001 }) else {
                throw StageError("Invalid transform on 3D part \(index + 1)")
            }
            let pose = source.pose ?? []
            guard pose.count <= 128,
                  pose.allSatisfy({ key in
                      (0...3_600).contains(key.time) && [key.rotation.x, key.rotation.y, key.rotation.z]
                          .allSatisfy { $0.isFinite && abs($0) <= 360 }
                  }), zip(pose, pose.dropFirst()).allSatisfy({ $0.time < $1.time }) else {
                throw StageError("Part \(index + 1) needs at most 128 ordered pose keys with finite times and rotations")
            }
            let parent = source.parent.flatMap { partIndices[$0] }
            guard source.parent == nil || parent != nil else {
                throw StageError("Part \(index + 1) must reference an earlier visible parent")
            }
            let material = try StageMaterial(part: source)
            guard material.color.w > 0 else { continue }
            // The mesh is built at its final size; only a uniform scale is left to apply.
            let cacheKey = StageGenerators.key(source)
            let geometry: MeshData
            let mesh: GPUMesh
            if let saved = meshes[cacheKey] {
                (geometry, mesh) = saved
            } else {
                let built = StageGenerators.build(source)
                guard built.mesh.vertexCount >= 3, !built.mesh.indices.isEmpty,
                      let uploaded = GPUMesh(built.mesh, device: device) else { throw StageError("Could not build 3D part \(index + 1)") }
                geometry = built.mesh
                mesh = uploaded
                meshes[cacheKey] = (built.mesh, uploaded)
            }
            scale = StageGenerators.uniform(source)
            let rotation = Mat.rotation(degrees * (.pi / 180))
            let angle = pose.map { abs($0.rotation.x) + abs($0.rotation.y) + abs($0.rotation.z) }.max() ?? 0
            let animation = StudioPartAnimation(rest: pos, actions: source.actions ?? [])
            let sweep = animation.spinsContinuously ? 2 : 2 * sin(min(180, angle) * .pi / 360)
            let transform = Mat.translation(pos) * rotation * Mat.scale(scale)
            var partLow = SIMD3<Float>(repeating: .infinity)
            var partHigh = -partLow
            for i in stride(from: 0, to: geometry.vertices.count, by: 6) {
                let v = geometry.vertices
                let p = transform * SIMD4(v[i], v[i + 1], v[i + 2], 1)
                let world = SIMD3(p.x, p.y, p.z)
                low = simd_min(low, world)
                high = simd_max(high, world)
                partLow = simd_min(partLow, world)
                partHigh = simd_max(partHigh, world)
                var margin = simd_length(world - pos) * sweep + animation.displacement
                var ancestor = parent
                while let i = ancestor {
                    margin += simd_length(world - parts[i].pos) * angleBounds[i] + parts[i].animation.displacement
                    ancestor = parts[i].parent
                }
                points.append((world, margin))
            }
            partIndices[index + 1] = parts.count
            angleBounds.append(sweep)
            parts.append(StudioPart(mesh: mesh, pos: pos, scale: scale, rotation: rotation, low: partLow, high: partHigh,
                                    pose: pose, parent: parent, animation: animation, units: 1, material: material, id: UInt32(index + 1)))
        }
        // A wholly transparent stage is legal and yields an empty image.
        let center = points.isEmpty ? .zero : (low + high) / 2
        let radius = max(points.map { simd_length($0.position - center) + $0.margin }.max() ?? 0, 0.0001)
        let extent = points.map { (($0.position - center) / radius, $0.margin / radius) }
        let floor = points.isEmpty ? 0 : (low.y - center.y) / radius
        let normalized = parts.map { $0.normalized(center: center, radius: radius) }
        self.parts = normalized
        supports = normalized.indices.map { i in
            let part = normalized[i]
            return (0..<i).filter { j in
                let other = normalized[j]
                let base = part.low.y - other.high.y
                return (-0.035...0.16).contains(base)
                    && min(part.high.x, other.high.x) > max(part.low.x, other.low.x)
                    && min(part.high.z, other.high.z) > max(part.low.z, other.low.z)
            }.min { left, right in
                abs(part.low.y - normalized[left].high.y) < abs(part.low.y - normalized[right].high.y)
            }
        }
        let framing = StageFraming(points: extent, orbit: orbit, elevation: elevation,
                                   occupancy: scene.fitSheet == true ? 1 / 1.12 : 0.79)
        self.framing = framing
        projectedAspect = framing.projectedAspect(of: (low - center) / radius, through: (high - center) / radius)
        shadow = StudioShadowFrame(ground: floor)
        hasTransparency = parts.contains { !$0.opaque }
    }

    func frame(at time: Float, viewport: StudioViewport) -> StudioFrame {
        let camera = framing.camera(at: time, aspect: Float(viewport.width) / Float(viewport.height))
        let placements = growthPlacements(at: time)
        var objects: [StudioObject] = []
        var transforms: [(position: SIMD3<Float>, pose: float4x4)] = []
        for (i, part) in parts.enumerated() {
            let placement = placements[i]
            let growth = placement.growth
            var pos = part.pos
            pos.y = placement.bottom + (pos.y - part.low.y) * growth
            let offset = part.animation.translation(at: time) / part.units
            var pose = part.poseRotation(at: time) * part.animation.rotation(at: time)
            if let parent = part.parent {
                let origin = transforms[parent]
                var offset = offset + (part.pos - parts[parent].pos) * placements[parent].growth
                // Grow away from the contact plane in the parent's rotating coordinates.
                offset.y += (part.pos.y - part.low.y) * (growth - placements[parent].growth)
                let v = origin.pose * SIMD4(offset, 0)
                pos = origin.position + SIMD3(v.x, v.y, v.z)
                pose = origin.pose * pose
            } else {
                pos += offset
            }
            transforms.append((pos, pose))
            guard growth > 0.001 else { continue }
            let scale = part.scale * growth
            let rotation = pose * part.rotation
            let model = Mat.translation(pos) * rotation * Mat.scale(scale)
            let normal = rotation * Mat.scale(SIMD3<Float>(repeating: 1) / scale)
            objects.append(StudioObject(mesh: part.mesh, model: model, normal: normal,
                                        material: part.material, opaque: part.opaque, id: part.id))
        }
        return StudioFrame(viewProjection: camera.viewProjection, eye: camera.eye, forward: camera.forward, yaw: camera.yaw,
                           shadow: shadow, objects: objects)
    }

    func growthPlacements(at time: Float) -> [(bottom: Float, growth: Float)] {
        var placed: [(bottom: Float, growth: Float)] = []
        for (i, part) in parts.enumerated() {
            let growth = StageTiming.growth(for: Int(part.id) - 1, at: time)
            let bottom: Float
            if let support = supports[i] {
                let under = parts[support]
                let position = placed[support]
                // Scale the designed upper offset with the support. At any
                // intermediate time an attached part rides the growing face.
                bottom = position.bottom + (part.low.y - under.low.y) * position.growth
            } else {
                let floor = shadow.ground.z
                bottom = floor + (part.low.y - floor) * growth
            }
            placed.append((bottom, growth))
        }
        return placed
    }
}

struct StageFraming {
    static let defaultElevation: Float = 15
    static let fov: Float = 35 * .pi / 180
    // Reference speed units, calibrated from 0.3 units ≈ 80 seconds per turn.
    static let spin: Float = 0.7
    static let radiansPerSecond: Float = spin * (2 * .pi / 24)

    let radial: Float
    let bottom: Float
    let top: Float

    let orbit: Float
    let tilt: Float
    let occupancy: Float

    init(points: [(SIMD3<Float>, Float)], orbit: Float = Self.radiansPerSecond,
         elevation: Float = Self.defaultElevation, occupancy: Float = 0.79) {
        self.orbit = orbit
        self.tilt = elevation * .pi / 180
        self.occupancy = occupancy
        radial = points.map { simd_length(SIMD2($0.0.x, $0.0.z)) + $0.1 }.max() ?? 0
        bottom = points.map { $0.0.y - $0.1 }.min() ?? 0
        top = points.map { $0.0.y + $0.1 }.max() ?? 0
    }

    func camera(at time: Float, aspect: Float) -> (viewProjection: float4x4, eye: SIMD3<Float>, forward: SIMD3<Float>, yaw: Float) {
        let phase = orbit == 0 ? 0 : time.truncatingRemainder(dividingBy: 2 * .pi / abs(orbit)) * orbit
        let yaw = 0.57 + phase
        let cosTilt = cos(tilt), sinTilt = sin(tilt)
        let vertical = tan(Self.fov / 2) * occupancy
        let horizontal = vertical * aspect
        // Fit the entire turntable sweep. These support distances cover the
        // bounding cylinder in each of the four perspective frustum planes.
        let widthDistance = max(bottom * sinTilt, top * sinTilt)
            + radial * simd_length(SIMD2(1 / horizontal, cosTilt))
        let topDistance = top * (sinTilt + cosTilt / vertical)
            + radial * abs(cosTilt - sinTilt / vertical)
        let bottomDistance = bottom * (sinTilt - cosTilt / vertical)
            + radial * abs(cosTilt + sinTilt / vertical)
        let distance = max(1.35, widthDistance, topDistance, bottomDistance)
        let direction = SIMD3(sin(yaw) * cosTilt, sinTilt, cos(yaw) * cosTilt)
        let eye = direction * distance
        let view = Mat.lookAt(eye: eye, target: .zero, up: SIMD3(0, 1, 0))
        let closest = top * sinTilt + radial * cosTilt
        let farthest = bottom * sinTilt - radial * cosTilt
        let near = max(0.001, distance - closest - 0.12)
        let far = max(near + 0.25, distance - farthest + 0.12)
        let projection = Mat.perspective(fovY: Self.fov, aspect: aspect, near: near, far: far)
        return (projection * view, eye, -direction, yaw)
    }
    func projectedAspect(of low: SIMD3<Float>, through high: SIMD3<Float>) -> CGFloat {
        guard low.x.isFinite, high.x.isFinite else { return 1 }
        let view = camera(at: 0, aspect: 1).viewProjection
        var lower = SIMD2<Float>(repeating: .infinity)
        var upper = -lower
        for x in [low.x, high.x] {
            for y in [low.y, high.y] {
                for z in [low.z, high.z] {
                    let p = view * SIMD4(x, y, z, 1)
                    guard p.w > 0 else { continue }
                    let point = SIMD2(p.x, p.y) / p.w
                    lower = simd_min(point, lower)
                    upper = simd_max(point, upper)
                }
            }
        }
        let extent = upper - lower
        guard extent.x > 0, extent.y > 0 else { return 1 }
        return CGFloat(extent.x / extent.y)
    }

}

struct StudioPart {
    let mesh: GPUMesh
    let pos: SIMD3<Float>
    let scale: SIMD3<Float>
    let rotation: float4x4
    let low: SIMD3<Float>
    let high: SIMD3<Float>
    let pose: [StagePose]
    let parent: Int?
    let animation: StudioPartAnimation
    let units: Float
    let material: StageMaterial
    let id: UInt32
    var opaque: Bool { material.color.w >= 1 && material.effects.y == 0 }

    func poseRotation(at time: Float) -> float4x4 {
        guard let first = pose.first, let last = pose.last else { return matrix_identity_float4x4 }
        let degrees: SIMD3<Float>
        if time <= first.time {
            degrees = first.rotation
        } else if let after = pose.firstIndex(where: { $0.time > time }) {
            let a = pose[after - 1], b = pose[after]
            let t = (time - a.time) / (b.time - a.time)
            degrees = a.rotation + (b.rotation - a.rotation) * (t * t * (3 - 2 * t))
        } else {
            degrees = last.rotation
        }
        return Mat.rotation(degrees * (.pi / 180))
    }

    func normalized(center: SIMD3<Float>, radius: Float) -> Self {
        Self(mesh: mesh, pos: (pos - center) / radius, scale: scale / radius, rotation: rotation,
             low: (low - center) / radius, high: (high - center) / radius, pose: pose, parent: parent, animation: animation, units: radius,
             material: material, id: id)
    }
}

struct StudioObject {
    let mesh: GPUMesh
    let model: float4x4
    let normal: float4x4
    let material: StageMaterial
    let opaque: Bool
    let id: UInt32
}

struct StudioFrame {
    let viewProjection: float4x4
    let eye: SIMD3<Float>
    let forward: SIMD3<Float>
    let yaw: Float
    let shadow: StudioShadowFrame
    let objects: [StudioObject]
}

struct StudioViewport {
    let width: Int
    let height: Int
}

struct StudioShadowFrame {
    static let mapSize = 1024
    static let light = simd_normalize(SIMD3<Float>(0.45, 0.90, 0.65))
    let viewProjection: float4x4
    let ground: SIMD4<Float>
    let direction = StudioShadowFrame.light
    let radius: Float = 1
    let depthRange: Float = 8

    init(ground height: Float) {
        ground = SIMD4(0, 0, height, 2.8)
        let view = Mat.lookAt(eye: Self.light * 4, target: .zero, up: SIMD3(0, 1, 0))
        viewProjection = Mat.scale(SIMD3(1 / 2.9, 1 / 2.9, -1 / depthRange)) * view
    }
}
