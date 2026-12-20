import CoreGraphics
import Foundation
import Metal
import OREScene
import simd

enum StageTiming {
    static let fade: Float = 0.35
    static let growth: Float = 0.65
    static let advance: Float = 0.12

    static func opacity(at time: Float) -> Float { min(1, max(0, time / fade)) }

    static func growth(for index: Int, at time: Float) -> Float {
        let t = min(1, max(0, (time - Float(StageSchedule.start(index: index))) / growth))
        return t * t * (3 - 2 * t)
    }
}

final class StudioStage {
    let parts: [StudioPart]
    let hasTransparency: Bool
    var targets: StudioTargets?
    let shadow: StudioShadowFrame
    let framing: StageFraming
    let projectedAspect: CGFloat
    let emitters: [StageEmitter]
    let normCenter: SIMD3<Float>
    let normRadius: Float
    private let supports: [Int?]
    private let sectionCenter: SIMD3<Float>

    init(scene raw: StageScene, device: MTLDevice) throws {
        guard (1...128).contains(raw.parts.count) else { throw StageError("A stage needs 1...128 parts") }
        var scene = raw
        let seated = StageSeating.seat(raw.parts)
        if !seated.moved.isEmpty {
            scene.parts = seated.parts
            FileHandle.standardError.write(Data("ore: moved detached parts onto their neighbours: \(seated.moved.joined(separator: ", "))\n".utf8))
        }
        StageSchedule.use(parts: scene.parts)
        let defaultOrbit = StudioPartAnimation.defaultOrbit(for: scene.parts)
        // With no orbit asked for, every model sways slowly around its three-quarter front view (a cutaway around its open side), as
        // the reference holds its model: a full turntable showed flat things edge-on, as a sliver. An authored orbit stays a
        // constant rate; the person can still drag the model round.
        let swaying = scene.orbit == nil && defaultOrbit != 0
        let motion: TurntableMotion? = nil
        let orbit = swaying ? 0 : (scene.orbit ?? motion?.omega ?? defaultOrbit)
        guard (-2 * Float.pi...2 * Float.pi).contains(orbit) else {
            throw StageError("3D orbit rate must be between −2π and 2π radians per second")
        }
        var elevation = scene.elevation ?? StageFraming.defaultElevation
        guard (0...45).contains(elevation) else { throw StageError("3D elevation must be between 0 and 45 degrees") }
        var meshes: [String: (MeshData, GPUMesh)] = [:]
        var parts: [StudioPart] = []
        var low = SIMD3<Float>(repeating: .infinity)
        var high = -low
        var points: [(position: SIMD3<Float>, margin: Float)] = []
        var partIndices: [Int: Int] = [:]
        var angleBounds: [Float] = []
        var cutDirections: [SIMD3<Float>] = []
        let modelFit = scene.fitModel == true
        for (index, raw) in scene.parts.enumerated() {
            // Engine-style repairs first (double rotation, stretch remap, from/to, arrow and pipe re-centring).
            var source = StageRepair.apply(raw).part
            // A ripple fades in and out, so it is a translucent part from the start (the opaque/transparent split is fixed per part).
            if source.loops?.contains(where: { $0.type == "ripple" }) == true, source.opacity == nil { source.opacity = 0.85 }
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
            let loops = PartLoops(source.loops)
            for loop in loops.loops where loop.type == "flow" {
                for p in loop.path ?? [] where p.count == 3 {
                    // The path is an offset from the part's first point; the part rests at the first point.
                    let first = loop.path?.first ?? [0, 0, 0]
                    points.append((pos + SIMD3(Float(p[0] - first[0]), Float(p[1] - first[1]), Float(p[2] - first[2])), 0.08))
                }
            }
            let sweep = animation.spinsContinuously || loops.spins ? 2 : 2 * sin(min(180, angle) * .pi / 360)
            let transform = Mat.translation(pos) * rotation * Mat.scale(scale)
            var partLow = SIMD3<Float>(repeating: .infinity)
            var partHigh = -partLow
            let cutting = (source.shape?.cut ?? 0) > 0
            var radialSum = SIMD3<Float>.zero
            var radialCount: Float = 0
            for i in stride(from: 0, to: geometry.vertices.count, by: 6) {
                let v = geometry.vertices
                let p = transform * SIMD4(v[i], v[i + 1], v[i + 2], 1)
                let world = SIMD3(p.x, p.y, p.z)
                low = simd_min(low, world)
                high = simd_max(high, world)
                partLow = simd_min(partLow, world)
                partHigh = simd_max(partHigh, world)
                if cutting { radialSum += world - pos; radialCount += 1 }
            }
            if let shape = source.shape, let plane = shape.clip.flatMap(GeometryClip.Plane.init) {
                var n = plane.normal
                if let a = shape.axis, a.count >= 3 {
                    let axis = SIMD3(a[0], a[1], a[2])
                    if simd_length(axis) > 1e-6 { n = simd_quatf(from: SIMD3(0, 1, 0), to: simd_normalize(axis)).act(n) }
                }
                if let stretch = shape.stretch, stretch.count >= 3, stretch.allSatisfy({ abs($0) > 1e-4 }) {
                    n /= SIMD3(stretch[0], stretch[1], stretch[2])
                }
                let turned = rotation * SIMD4(simd_normalize(n), 0)
                cutDirections.append(SIMD3(turned.x, turned.y, turned.z))
            } else if cutting, radialCount > 0 {
                // The cut side faces away from where the surviving material sits, measured perpendicular to the part's own axis.
                let axisIn = source.shape?.axis.flatMap { $0.count >= 3 ? SIMD3($0[0], $0[1], $0[2]) : nil } ?? SIMD3(0, 1, 0)
                let turned = rotation * SIMD4(simd_length(axisIn) > 1e-6 ? simd_normalize(axisIn) : SIMD3(0, 1, 0), 0)
                let axis = simd_normalize(SIMD3(turned.x, turned.y, turned.z))
                var mean = radialSum / radialCount
                mean -= axis * simd_dot(mean, axis)
                if simd_length(mean) > 1e-4 { cutDirections.append(-simd_normalize(mean)) }
            }
            // The outline points that frame the part: the real mesh's extreme vertices, each with the room its animation needs.
            let outline = modelFit ? mesh.index.extremes : mesh.index.extremes + mesh.index.corners
            for local in outline {
                let p = transform * SIMD4(local, 1)
                let world = SIMD3(p.x, p.y, p.z)
                var margin = simd_length(world - pos) * sweep + animation.displacement + loops.margin(reach: simd_length(world - pos))
                var ancestor = parent
                while let i = ancestor {
                    margin += simd_length(world - parts[i].pos) * angleBounds[i] + parts[i].animation.displacement
                    ancestor = parts[i].parent
                }
                points.append((world, margin))
            }
            partIndices[index + 1] = parts.count
            angleBounds.append(sweep)
            var part = StudioPart(mesh: mesh, batches: geometry.batches, pos: pos, scale: scale, rotation: rotation, low: partLow, high: partHigh,
                                  pose: pose, parent: parent, animation: animation, loops: loops, units: 1, cutFacing: source.shape?.cutFacing == true, material: material, id: UInt32(index + 1))
            part.slide = source.slide
            // Every round part can turn another or be turned: its axle and, for a gear, where tooth 0 points at rest (the generator
            // centres tooth k at step * (k + 0.35) in its own plane, then stands that plane on the part's axis).
            let axisIn = source.shape?.axis.flatMap { $0.count >= 3 ? SIMD3($0[0], $0[1], $0[2]) : nil } ?? SIMD3(0, 1, 0)
            let standUp = simd_length(axisIn) > 1e-6 ? simd_quatf(from: SIMD3(0, 1, 0), to: simd_normalize(axisIn)) : simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
            func world(_ v: SIMD3<Float>) -> SIMD3<Float> { let w = rotation * SIMD4(standUp.act(v), 0); return simd_normalize(SIMD3(w.x, w.y, w.z)) }
            let teeth = source.kind.lowercased() == "gear" ? min(max(source.shape?.teeth ?? 16, 6), 200) : 0
            let first = teeth > 0 ? 0.35 * 2 * Float.pi / Float(teeth) : 0
            part.wheel = StudioWheel(teeth: teeth, radius: max(source.shape?.r ?? 1, 1e-3),
                                     tooth0: world(SIMD3(cos(first), 0, -sin(first))), axis: world(SIMD3(0, 1, 0)))
            if let d = source.drive, let i = partIndices[d.from] { part.driver = (i, d.kind == "belt") }
            if let l = source.link, let a = partIndices[l.from], let b = partIndices[l.to] {
                let span = l.toPoint - l.fromPoint
                if simd_length(span) > 1e-5 {
                    part.link = StudioLink(from: a, to: b, fromOffset: l.fromPoint - parts[a].pos, toOffset: l.toPoint - parts[b].pos,
                                           restDirection: simd_normalize(span), length: simd_length(span))
                }
            }
            parts.append(part)
        }
        let meshPointCount = points.count
        // The room left for motion assumed every moving part sweeps its whole reach (a spinning crankshaft, a flow path), which pushed
        // the camera back until a live model filled about a third of its space. That room is capped at a tenth of the model's size:
        // the model gets its real size, and a big swing may brush the edge.
        if meshPointCount > 0 {
            let mid = (low + high) / 2
            let reach = points.map { simd_length($0.position - mid) }.max() ?? 0
            points = points.map { ($0.position, min($0.margin, 0.1 * reach)) }
        }
        for emitter in scene.emitters?.filter({ $0.problem == nil }).prefix(StageEmitter.maxPerStage) ?? [] {
            for (position, margin) in ParticleField.framing(of: emitter) { points.append((position, margin)) }
        }
        // A wholly transparent stage is legal and yields an empty image.
        let center = meshPointCount == 0 ? .zero : (low + high) / 2
        let radius = max(points.map { simd_length($0.position - center) + $0.margin }.max() ?? 0, 0.0001)
        let extent = points.map { (($0.position - center) / radius, $0.margin / radius) }
        let floor = meshPointCount == 0 ? 0 : (low.y - center.y) / radius
        let normalized = parts.map { $0.normalized(center: center, radius: radius) }
        emitters = Array(scene.emitters?.filter { $0.problem == nil }.prefix(StageEmitter.maxPerStage) ?? [])
        normCenter = center
        normRadius = radius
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
        // Flow dots can start far in front of a thin wall. Keep them out of the shared section bounds.
        let walls = normalized.filter { $0.cutFacing }
        let facesViewer = !walls.isEmpty
        let wallLow = walls.reduce(SIMD3<Float>(repeating: .infinity)) { simd_min($0, $1.low) }
        let wallHigh = walls.reduce(SIMD3<Float>(repeating: -.infinity)) { simd_max($0, $1.high) }
        sectionCenter = facesViewer ? (wallLow + wallHigh) / 2 : .zero
        var yaw0: Float = facesViewer ? 0 : StageFraming.defaultYaw
        if !cutDirections.isEmpty {
            let side = cutDirections.reduce(SIMD3<Float>.zero, +)
            if simd_length(SIMD2(side.x, side.z)) > 0.35 * Float(cutDirections.count) { yaw0 = atan2(side.x, side.z) }
        }
        // A long model (a bicycle, a car, a train, a plane's fuselage) reads from its side, never nose-on: keep it near broadside and
        // sway it less, so the swing never turns its length toward the viewer.
        var swayAmplitude = StageFraming.swayAmplitude
        if !facesViewer, cutDirections.isEmpty, low.x.isFinite {
            let size = high - low
            if size.x > 1.6 * size.z { yaw0 = 0.4; swayAmplitude = 15 * .pi / 180 }
            else if size.z > 1.6 * size.x { yaw0 = .pi / 2 - 0.4; swayAmplitude = 15 * .pi / 180 }
        }
        let fitModel = modelFit && meshPointCount > 0
        // Clicky looks down on flat, wide models (a stadium, a plate, a board) from about 35 degrees and nearly level at tall ones.
        if scene.elevation == nil, low.x.isFinite {
            let size = high - low
            let flat = size.y / max(size.x, size.z, 0.001)
            // A tilted section exits a thin upright wall before reaching its tips.
            elevation = facesViewer && wallHigh.z - wallLow.z < 0.35 * (wallHigh.y - wallLow.y) ? 0
                : StageFraming.defaultElevation + 18 * min(max((0.5 - flat) / 0.25, 0), 1)
        }
        let framing = StageFraming(points: fitModel ? Array(extent.prefix(meshPointCount)) : extent, orbit: orbit, elevation: elevation,
                                   occupancy: scene.fitSheet == true && !fitModel ? 1 / 1.12 : 0.79, yaw0: yaw0,
                                   sway: swaying ? StageFraming.Sway(amplitude: swayAmplitude, period: StageFraming.swayPeriod) : nil,
                                   motion: motion, particleExtent: fitModel ? Array(extent.dropFirst(meshPointCount)) : [])
        self.framing = framing
        projectedAspect = framing.projectedAspect()
        let footprint = meshPointCount == 0 ? 0 : max(high.x - low.x, high.z - low.z) / (2 * radius)
        shadow = StudioShadowFrame(ground: floor, extent: footprint)
        hasTransparency = parts.contains { !$0.opaque }
    }

    /// What the person has done with the mouse; read by every frame, including the label anchors, so labels follow the same camera.
    var userView = StageUserView.identity

    /// A linkage moves as one: each slider (a piston) slides along its axis until the rod joining it to a moving part (a crank pin
    /// on a spinning crankshaft) is exactly its rest length again, carrying the parts that ride on it; then every rod is placed
    /// between its two joints' current points. A crank-slider: s = -(d.a) + sqrt((d.a)^2 - |d|^2 + L^2), the root nearest rest.
    /// How far a slider moves along `axis` so the point `here` (on it) is `length` from `there` again: the root of
    /// |here + s*axis - there| = length nearest zero, or the closest approach when the rod cannot reach.
    static func sliderShift(here: SIMD3<Float>, there: SIMD3<Float>, axis: SIMD3<Float>, length: Float) -> Float {
        let d = here - there, b = simd_dot(d, axis)
        let disc = b * b - (simd_length_squared(d) - length * length)
        guard disc >= 0 else { return -b }
        let root = disc.squareRoot()
        return abs(-b + root) < abs(-b - root) ? -b + root : -b - root
    }

    /// The signed angle from `a` to `b` about `axis`, both first flattened onto the plane square to it.
    static func angle(from a: SIMD3<Float>, to b: SIMD3<Float>, about axis: SIMD3<Float>) -> Float {
        let pa = a - axis * simd_dot(a, axis), pb = b - axis * simd_dot(b, axis)
        return atan2(simd_dot(simd_cross(pa, pb), axis), simd_dot(pa, pb))
    }

    /// How far (radians about `axis`) a driven wheel turns from rest. Belt: the driver's turn times its radius over the driven one's,
    /// the same way. Meshed teeth: the opposite way by the tooth ratio, phased so a gap of the driven gear sits exactly where a tooth
    /// of the driver crosses the line between their centres.
    static func drivenAngle(driver: StudioWheel, driverNow: SIMD3<Float>, driverCentre: SIMD3<Float>,
                            driven: StudioWheel, drivenCentre: SIMD3<Float>, axis: SIMD3<Float>, belt: Bool) -> Float {
        if belt || driver.teeth == 0 || driven.teeth == 0 {
            return angle(from: driver.tooth0, to: driverNow, about: axis) * driver.radius / driven.radius
        }
        var towards = drivenCentre - driverCentre
        towards -= axis * simd_dot(towards, axis)
        guard simd_length(towards) > 1e-6 else { return 0 }
        towards = simd_normalize(towards)
        let ratio = Float(driver.teeth) / Float(driven.teeth)
        let phase = -ratio * angle(from: towards, to: driverNow, about: axis) - Float.pi / Float(driven.teeth)
        let target = simd_quatf(angle: phase, axis: axis).act(-towards)
        return angle(from: driven.tooth0, to: target, about: axis)
    }

    static func solveLinkages(_ parts: [StudioPart], _ transforms: inout [(position: SIMD3<Float>, pose: float4x4)]) {
        // Gear trains and belts first, in part order, so a chain of wheels (and a crank on the last one) follows its driver.
        for (b, part) in parts.enumerated() {
            guard let driver = part.driver, driver.index < b, let wheelA = parts[driver.index].wheel, let wheelB = part.wheel else { continue }
            let poseA = transforms[driver.index].pose
            let axisNow = simd_normalize({ let v = poseA * SIMD4(wheelA.axis, 0); return SIMD3(v.x, v.y, v.z) }())
            let toothNow = { let v = poseA * SIMD4(wheelA.tooth0, 0); return SIMD3(v.x, v.y, v.z) }()
            let turn = drivenAngle(driver: wheelA, driverNow: toothNow, driverCentre: transforms[driver.index].position,
                                   driven: wheelB, drivenCentre: transforms[b].position, axis: axisNow, belt: driver.belt)
            let newPose = float4x4(simd_quatf(angle: turn, axis: axisNow))
            // Whatever rides on this wheel (a mark, a pin, a smaller gear on its shaft) turns with it about its centre.
            let change = newPose * transforms[b].pose.inverse
            let centre = transforms[b].position
            for k in parts.indices where k != b {
                var ancestor = parts[k].parent
                while let i = ancestor, i != b { ancestor = parts[i].parent }
                guard ancestor == b else { continue }
                let v = change * SIMD4(transforms[k].position - centre, 0)
                transforms[k].position = centre + SIMD3(v.x, v.y, v.z)
                transforms[k].pose = change * transforms[k].pose
            }
            transforms[b].pose = newPose
        }
        guard parts.contains(where: { $0.link != nil }) else { return }
        func joint(_ part: Int, _ offset: SIMD3<Float>) -> SIMD3<Float> {
            let v = transforms[part].pose * SIMD4(offset, 0)
            return transforms[part].position + SIMD3(v.x, v.y, v.z)
        }
        func rides(_ part: Int, on base: Int) -> Bool {
            var k: Int? = part
            while let i = k { if i == base { return true }; k = parts[i].parent }
            return false
        }
        for (s, slider) in parts.enumerated() {
            guard let axis = slider.slide else { continue }
            // The first rod with one end on this slider (or a part riding it, a piston pin) and the other end elsewhere.
            for rod in parts {
                guard let link = rod.link else { continue }
                let fromHere = rides(link.from, on: s), toHere = rides(link.to, on: s)
                guard fromHere != toHere else { continue }
                let here = fromHere ? joint(link.from, link.fromOffset) : joint(link.to, link.toOffset)
                let there = fromHere ? joint(link.to, link.toOffset) : joint(link.from, link.fromOffset)
                let shift = sliderShift(here: here, there: there, axis: axis, length: link.length)
                guard shift.isFinite else { break }
                for k in parts.indices where rides(k, on: s) { transforms[k].position += axis * shift }
                break
            }
        }
        for (r, rod) in parts.enumerated() {
            guard let link = rod.link else { continue }
            let a = joint(link.from, link.fromOffset), b = joint(link.to, link.toOffset)
            let span = b - a
            guard simd_length(span) > 1e-5 else { continue }
            transforms[r] = ((a + b) / 2, float4x4(simd_quatf(from: link.restDirection, to: simd_normalize(span))))
        }
    }

    func frame(at time: Float, viewport: StudioViewport, user: StageUserView? = nil) -> StudioFrame {
        let camera = framing.camera(at: time, aspect: Float(viewport.width) / Float(viewport.height), user: user ?? userView)
        let placements = growthPlacements(at: time)
        var objects: [StudioObject] = []
        let section = SIMD4(camera.forward, -simd_dot(camera.forward, sectionCenter))
        var transforms: [(position: SIMD3<Float>, pose: float4x4)] = []
        var states: [(growth: Float, loop: PartLoopMotion)] = []
        for (i, part) in parts.enumerated() {
            let placement = placements[i]
            // Repeated copies occupy their final sockets as the row or ring builds.
            let growth: Float = part.batches > 1 && placement.growth > 0.001 ? 1 : placement.growth
            var pos = part.pos
            pos.y = placement.bottom + (pos.y - part.low.y) * growth
            // Looping motions start the moment this part has grown in, on the same stage clock as everything else.
            let loop = part.loops.isEmpty ? PartLoopMotion.identity
                : part.loops.motion(local: time - Float(StageEmitter.grownAt(index: Int(part.id) - 1)))
            let offset = (part.animation.translation(at: time) + loop.offset) / part.units
            var pose = part.poseRotation(at: time) * part.animation.rotation(at: time) * float4x4(loop.rotation)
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
            states.append((growth, loop))
        }
        Self.solveLinkages(parts, &transforms)
        for (i, part) in parts.enumerated() {
            let placement = placements[i]
            let (growth, loop) = states[i]
            let (pos, pose) = transforms[i]
            guard growth > 0.001, loop.visible, loop.opacity > 0.001 else { continue }
            let scale = part.scale * growth * loop.scale
            let rotation = pose * part.rotation
            let model = Mat.translation(pos) * rotation * Mat.scale(scale)
            let normal = rotation * Mat.scale(SIMD3<Float>(repeating: 1) / scale)
            let shown = max(1, Int(ceil(placement.growth * Float(part.batches))))
            let indexCount = part.mesh.indexCount / part.batches * min(shown, part.batches)
            objects.append(StudioObject(mesh: part.mesh, indexCount: indexCount, model: model, normal: normal,
                                        cut: part.cutFacing ? section : .zero,
                                        material: loop.opacity < 1 ? part.material.withOpacity(loop.opacity) : part.material,
                                        opaque: part.opaque, id: part.id))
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

/// The camera. It fits the VISIBLE extents of the model (the outline points of every real mesh, with the room their motion needs)
/// at the current yaw, not the bounding cylinder of a whole turn, so a long thin model fills its sheet.
///
/// The fit is tabulated over every yaw the turntable (or the cutaway sway) can reach and eased: target offsets are blurred along the
/// yaw, and the distance is max-filtered over the blur's reach and then blurred, so it never drops below what a yaw needs (nothing is
/// clipped between table samples) and it changes smoothly instead of pumping.
struct StageFraming {
    static let defaultElevation: Float = 15
    static let defaultYaw: Float = 0.57
    static let fov: Float = 35 * .pi / 180
    // Reference speed units, calibrated from 0.3 units ≈ 80 seconds per turn.
    static let spin: Float = 0.7
    static let radiansPerSecond: Float = spin * (2 * .pi / 24)
    /// A cutaway with no orbit asked for sways this far either side of the cut side, once per period.
    static let swayAmplitude: Float = 25 * .pi / 180
    static let swayPeriod: Float = 24

    struct Sway {
        var amplitude: Float
        var period: Float
    }

    private struct Fit {
        var distance: Float
        var offset: SIMD2<Float>
    }

    private final class Cache {
        let lock = NSLock()
        var tables: [Float: [Fit]] = [:]
    }

    let orbit: Float
    let tilt: Float
    let occupancy: Float
    let yaw0: Float
    let sway: Sway?
    /// The product turntable; nil for a constant `orbit` (authored rate, tests) or a sway.
    let motion: TurntableMotion?
    let points: [(position: SIMD3<Float>, margin: Float)]
    private let particleExtent: [(position: SIMD3<Float>, margin: Float)]
    private let cache = Cache()

    init(points: [(SIMD3<Float>, Float)], orbit: Float = Self.radiansPerSecond,
         elevation: Float = Self.defaultElevation, occupancy: Float = 0.79, yaw0: Float = Self.defaultYaw, sway: Sway? = nil,
         motion: TurntableMotion? = nil, particleExtent: [(SIMD3<Float>, Float)] = []) {
        self.motion = motion
        self.orbit = orbit
        self.tilt = elevation * .pi / 180
        self.occupancy = occupancy
        self.yaw0 = yaw0
        self.sway = sway
        self.points = points.map { (position: $0.0, margin: $0.1) }
        self.particleExtent = particleExtent
    }

    /// Seconds for the camera to come back to where it started; zero when it holds still.
    var period: Float {
        if let sway { return sway.period }
        return orbit == 0 ? 0 : 2 * .pi / abs(orbit)
    }

    func yaw(at time: Float) -> Float {
        if let sway { return yaw0 + sway.amplitude * sin(2 * .pi * time / sway.period) }
        if let motion { return yaw0 + motion.angle(at: time) }
        guard orbit != 0 else { return yaw0 }
        return yaw0 + time.truncatingRemainder(dividingBy: 2 * .pi / abs(orbit)) * orbit
    }

    private func basis(_ yaw: Float, tilt: Float? = nil) -> (dir: SIMD3<Float>, right: SIMD3<Float>, up: SIMD3<Float>) {
        let tilt = tilt ?? self.tilt
        let cosTilt = cos(tilt), sinTilt = sin(tilt)
        let dir = SIMD3(sin(yaw) * cosTilt, sinTilt, cos(yaw) * cosTilt)
        let right = simd_normalize(simd_cross(-dir, SIMD3(0, 1, 0)))
        return (dir, right, simd_cross(right, -dir))
    }

    // MARK: Fit table

    private var yawLow: Float { sway.map { yaw0 - $0.amplitude } ?? yaw0 }
    private var yawSpan: Float { sway.map { 2 * $0.amplitude } ?? (orbit == 0 ? 0 : 2 * .pi) }
    private var periodic: Bool { sway == nil && orbit != 0 }

    private func table(aspect: Float) -> [Fit] {
        cache.lock.lock()
        defer { cache.lock.unlock() }
        if let known = cache.tables[aspect] { return known }
        let built = buildTable(aspect: aspect)
        cache.tables[aspect] = built
        return built
    }

    private func buildTable(aspect: Float) -> [Fit] {
        buildTable(aspect: aspect, yawLow: yawLow, yawSpan: yawSpan, periodic: periodic, tilt: tilt)
    }

    private func buildTable(aspect: Float, yawLow: Float, yawSpan: Float, periodic: Bool, tilt: Float) -> [Fit] {
        let count = yawSpan == 0 ? 1 : max(8, Int((yawSpan / (5 * .pi / 180)).rounded()))
        let stepYaw = periodic ? yawSpan / Float(count) : (count > 1 ? yawSpan / Float(count - 1) : 0)
        let hx = occupancy * tan(Self.fov / 2) * aspect, hy = occupancy * tan(Self.fov / 2)
        let offsets = (0..<count).map { k in
            tightFit(basis(yawLow + Float(k) * stepYaw, tilt: tilt), hx: hx, hy: hy).offset
        }
        let reach = yawSpan == 0 ? 0 : max(1, Int(((periodic ? 45 : 20) * Float.pi / 180 / max(stepYaw, 1e-4)).rounded()))
        let smoothOffsets = blur(offsets, radius: reach, periodic: periodic)
        // Pass 2: the distance each yaw needs from those offsets, max-filtered then blurred so it stays above the need.
        var needs: [Float] = []
        for k in 0..<count {
            let b = basis(yawLow + Float(k) * stepYaw, tilt: tilt)
            var need: Float = 1.2
            for point in points {
                let x = simd_dot(point.position, b.right) - smoothOffsets[k].x
                let y = simd_dot(point.position, b.up) - smoothOffsets[k].y
                let z = simd_dot(point.position, b.dir)
                need = max(need, z + (abs(x) + point.margin) / hx, z + (abs(y) + point.margin) / hy)
            }
            needs.append(need)
        }
        let raised = maxFilter(needs, radius: reach, periodic: periodic)
        let distances = blur(raised, radius: reach, periodic: periodic)
        return (0..<count).map { Fit(distance: distances[$0], offset: smoothOffsets[$0]) }
    }

    private func neighbour(_ i: Int, _ n: Int, periodic: Bool) -> Int {
        periodic ? ((i % n) + n) % n : min(max(i, 0), n - 1)
    }

    private func maxFilter(_ values: [Float], radius: Int, periodic: Bool) -> [Float] {
        values.indices.map { i in
            (-radius...radius).map { values[neighbour(i + $0, values.count, periodic: periodic)] }.max() ?? values[i]
        }
    }

    private func blur(_ values: [Float], radius: Int, periodic: Bool) -> [Float] {
        values.indices.map { i in
            var sum: Float = 0, weight: Float = 0
            for d in -radius...radius {
                let w = Float(radius + 1 - abs(d))
                sum += w * values[neighbour(i + d, values.count, periodic: periodic)]
                weight += w
            }
            return sum / weight
        }
    }

    private func blur(_ values: [SIMD2<Float>], radius: Int, periodic: Bool) -> [SIMD2<Float>] {
        let x = blur(values.map { $0.x }, radius: radius, periodic: periodic)
        let y = blur(values.map { $0.y }, radius: radius, periodic: periodic)
        return zip(x, y).map { SIMD2($0, $1) }
    }

    private func fit(at yaw: Float, aspect: Float) -> Fit {
        let table = table(aspect: aspect)
        guard table.count > 1 else { return table[0] }
        let n = table.count
        let stepYaw = periodic ? yawSpan / Float(n) : yawSpan / Float(n - 1)
        var position = (yaw - yawLow) / stepYaw
        if periodic {
            position = position.truncatingRemainder(dividingBy: Float(n))
            if position < 0 { position += Float(n) }
        } else {
            position = min(max(position, 0), Float(n - 1))
        }
        let lower = Int(position.rounded(.down)) % n
        let upper = periodic ? (lower + 1) % n : min(lower + 1, n - 1)
        let t = position - position.rounded(.down)
        return Fit(distance: table[lower].distance * (1 - t) + table[upper].distance * t,
                   offset: table[lower].offset * (1 - t) + table[upper].offset * t)
    }

    /// Fits both sides of the view frustum at this orientation. The distance and target vary continuously as the camera moves.
    private func tightFit(_ b: (dir: SIMD3<Float>, right: SIMD3<Float>, up: SIMD3<Float>), hx: Float, hy: Float) -> Fit {
        var left = -Float.infinity, right = left, top = left, bottom = left
        for point in points {
            let x = simd_dot(point.position, b.right), y = simd_dot(point.position, b.up), z = simd_dot(point.position, b.dir)
            let cx = z + point.margin / hx, cy = z + point.margin / hy
            left = max(left, cx + x / hx); right = max(right, cx - x / hx)
            top = max(top, cy + y / hy); bottom = max(bottom, cy - y / hy)
        }
        guard !points.isEmpty else { return Fit(distance: 1.2, offset: .zero) }
        return Fit(distance: max(1.2, (left + right) / 2, (top + bottom) / 2),
                   offset: SIMD2((left - right) * hx / 2, (top - bottom) * hy / 2))
    }

    /// Steepest camera elevation, short of straight up or down where the basis is undefined.
    static let maxTilt: Float = 85 * .pi / 180

    func camera(at time: Float, aspect: Float, user: StageUserView = .identity)
        -> (viewProjection: float4x4, eye: SIMD3<Float>, forward: SIMD3<Float>, yaw: Float) {
        // The person's offset sits on top of the authored camera: the turntable or sway runs on its own clock (paused while the
        // person holds the model), then yaw, pitch and zoom are added.
        let auto = user.autoTime ?? time
        let baseYaw = self.yaw(at: auto)
        let yaw = baseYaw + user.yaw
        // The pitch wobble only nods the camera; the fit table stays at the nominal elevation (its occupancy margin absorbs 2 degrees).
        let wobble = motion?.pitchWobble(at: auto) ?? 0
        let b = basis(yaw, tilt: min(max(tilt + wobble + user.pitch, -Self.maxTilt), Self.maxTilt))
        var fit = self.fit(at: baseYaw, aspect: aspect)
        let handled = abs(user.yaw) + abs(user.pitch)
        if handled > 1e-5 {
            let w = min(1, handled / 0.12)
            let hy = occupancy * tan(Self.fov / 2)
            let turned = tightFit(b, hx: hy * aspect, hy: hy)
            fit = Fit(distance: fit.distance * (1 - w) + turned.distance * w, offset: fit.offset * (1 - w) + turned.offset * w)
        }
        let zoom = min(max(user.zoom.isFinite ? user.zoom : 1, OrbitControl.zoomRange.lowerBound), OrbitControl.zoomRange.upperBound)
        fit.distance /= zoom
        let target = b.right * fit.offset.x + b.up * fit.offset.y
        let eye = target + b.dir * fit.distance
        let view = Mat.lookAt(eye: eye, target: target, up: SIMD3(0, 1, 0))
        var closest: Float = -.infinity, farthest: Float = .infinity
        for point in points {
            let z = simd_dot(point.position, b.dir)
            closest = max(closest, z + point.margin)
            farthest = min(farthest, z - point.margin)
        }
        for point in particleExtent {
            let z = simd_dot(point.position, b.dir)
            closest = max(closest, z + point.margin)
            farthest = min(farthest, z - point.margin)
        }
        let near = max(user.zoom == 1 ? 0.001 : 0.02, fit.distance - closest - 0.12)
        let far = max(near + 0.25, fit.distance - farthest + 0.12)
        let projection = Mat.perspective(fovY: Self.fov, aspect: aspect, near: near, far: far)
        return (projection * view, eye, -b.dir, yaw)
    }

    /// Times that cover one full cycle of the camera, for sampling the outline over a sweep.
    func sweepTimes(count: Int) -> [Float] {
        let p = period
        guard p > 0, count > 1 else { return [0] }
        return (0..<count).map { p * Float($0) / Float(count) }
    }

    /// Width over height of the model's outline as the sheet will show it (the widest and the tallest it gets over the sweep).
    func projectedAspect() -> CGFloat {
        var widest: Float = 0, tallest: Float = 0
        for time in sweepTimes(count: 12) {
            let view = camera(at: time, aspect: 1).viewProjection
            var lower = SIMD2<Float>(repeating: .infinity)
            var upper = -lower
            for point in points {
                let p = view * SIMD4(point.position, 1)
                guard p.w > 0 else { continue }
                let q = SIMD2(p.x, p.y) / p.w
                lower = simd_min(q, lower)
                upper = simd_max(q, upper)
            }
            guard lower.x.isFinite else { continue }
            widest = max(widest, upper.x - lower.x)
            tallest = max(tallest, upper.y - lower.y)
        }
        guard widest > 0, tallest > 0 else { return 1 }
        return CGFloat(widest / tallest)
    }
}

/// A rod's two joints, by studio part index, as offsets from those parts' rest positions, and the rod's rest direction.
struct StudioLink {
    let from: Int
    let to: Int
    let fromOffset: SIMD3<Float>
    let toOffset: SIMD3<Float>
    let restDirection: SIMD3<Float>
    let length: Float
}

/// A turning part's wheel: tooth count (0 for a pulley), radius, and at rest the world direction of tooth 0's centre and the axle.
struct StudioWheel {
    let teeth: Int
    let radius: Float
    let tooth0: SIMD3<Float>
    let axis: SIMD3<Float>
}

struct StudioPart {
    let mesh: GPUMesh
    let batches: Int
    let pos: SIMD3<Float>
    let scale: SIMD3<Float>
    let rotation: float4x4
    let low: SIMD3<Float>
    let high: SIMD3<Float>
    let pose: [StagePose]
    let parent: Int?
    let animation: StudioPartAnimation
    let loops: PartLoops
    let units: Float
    let cutFacing: Bool
    let material: StageMaterial
    let id: UInt32
    var slide: SIMD3<Float>? = nil
    var link: StudioLink? = nil
    var wheel: StudioWheel? = nil
    /// The part that turns this one (studio index) and whether by a belt (true) or by meshed teeth (false).
    var driver: (index: Int, belt: Bool)? = nil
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
        var part = Self(mesh: mesh, batches: batches, pos: (pos - center) / radius, scale: scale / radius, rotation: rotation,
                        low: (low - center) / radius, high: (high - center) / radius, pose: pose, parent: parent, animation: animation, loops: loops, units: radius, cutFacing: cutFacing,
                        material: material, id: id)
        // The linkage keeps working in the unit space: directions stay, distances shrink with everything else.
        part.slide = slide
        part.wheel = wheel.map { StudioWheel(teeth: $0.teeth, radius: $0.radius / radius, tooth0: $0.tooth0, axis: $0.axis) }
        part.driver = driver
        part.link = link.map { StudioLink(from: $0.from, to: $0.to, fromOffset: $0.fromOffset / radius, toOffset: $0.toOffset / radius,
                                          restDirection: $0.restDirection, length: $0.length / radius) }
        return part
    }
}

struct StudioObject {
    let mesh: GPUMesh
    let indexCount: Int
    let model: float4x4
    let normal: float4x4
    let cut: SIMD4<Float>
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

    func opacity(eye: SIMD3<Float>, forward: SIMD3<Float>) -> Float {
        let heightFade = PartLoops.smooth((eye.y - ground.z) / 0.18)
        let pitchFade = PartLoops.smooth((sin(10 * .pi / 180) - forward.y) / sin(20 * .pi / 180))
        return heightFade * pitchFade
    }

    init(ground height: Float, extent: Float) {
        ground = SIMD4(0, 0, height, max(0.01, extent * 1.25))
        let view = Mat.lookAt(eye: Self.light * 4, target: .zero, up: SIMD3(0, 1, 0))
        viewProjection = Mat.scale(SIMD3(1 / 2.9, 1 / 2.9, -1 / depthRange)) * view
    }
}

extension StudioStage {
    func particles(at time: Float) -> [ParticleSample] {
        emitters.flatMap { ParticleField.samples(of: $0, at: time, center: normCenter, radius: normRadius) }
    }
}
