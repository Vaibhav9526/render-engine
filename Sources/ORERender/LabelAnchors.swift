import CoreGraphics
import simd

/// A label's attachment point on the stage, in top-left canvas points, with a screen-space occlusion verdict.
struct LabelAnchor {
    var point: CGPoint
    var occluded: Bool
    /// Mesh sample index, or -1 for the centre. Nil if no visible point was found.
    var sample: Int? = nil
}

extension StageRenderer {
    /// Anchors for labels. A part's projected centre (the centre of its REAL mesh bounds) is used when nothing opaque is in front of
    /// it; otherwise the nearest of a few visible points on the part's own surface; if there is none the centre is returned with
    /// `occluded` set (the label fades).
    ///
    /// Occlusion is a ray test against the generated triangles of the other opaque parts (`MeshIndex`), so hollow shells, rings, lathe
    /// profiles, radial blade rows and copies are what they really are, not a unit box times a scale. A sample is covered when any
    /// other part's surface lies between it and the eye. `only` limits the work to the parts that have labels.
    func labelProjection(at time: Double, canvas: CGSize, only: Set<Int>? = nil, previous: [Int: Int] = [:]) -> [Int: LabelAnchor] {
        guard let frame = labelFrame(at: time, canvas: canvas) else { return [:] }
        func screen(_ world: SIMD3<Float>) -> CGPoint? {
            let clip = frame.viewProjection * SIMD4(world, 1)
            guard clip.w > 0 else { return nil }
            let x = Double(clip.x / clip.w), y = Double(clip.y / clip.w)
            guard (-1...1).contains(x), (-1...1).contains(y) else { return nil }
            return CGPoint(x: (x + 1) * canvas.width / 2, y: (1 - y) * canvas.height / 2)
        }
        var result: [Int: LabelAnchor] = [:]
        // The model's middle on screen: a hollow part's label goes to its outer edge, away from here, so the leader comes in from
        // outside instead of crossing the model (a wheel's tyre is named at its rim, not where the frame crosses it).
        let homes = frame.objects.compactMap { object -> CGPoint? in
            let c = object.model * SIMD4<Float>(object.mesh.index.centre, 1)
            return screen(SIMD3(c.x, c.y, c.z))
        }
        let modelMiddle = homes.isEmpty ? CGPoint(x: canvas.width / 2, y: canvas.height / 2)
            : CGPoint(x: homes.map(\.x).reduce(0, +) / CGFloat(homes.count), y: homes.map(\.y).reduce(0, +) / CGFloat(homes.count))
        for object in frame.objects {
            if let only, !only.contains(Int(object.id)) { continue }
            let index = object.mesh.index
            let centre = object.model * SIMD4<Float>(index.centre, 1)
            let centreWorld = SIMD3(centre.x, centre.y, centre.z)
            guard let home = screen(centreWorld) else { continue }
            let id = Int(object.id)
            let covered = Self.isCovered(centreWorld, by: object.id, in: frame)
            let inverse = object.model.inverse
            // The centre of a ring, cup or blade row can be empty space.
            let centreVisible = !covered && Self.sightLineMeetsOwnMesh(object, centreWorld: centreWorld, inverse: inverse, frame: frame)
            let previousSample = previous[id]
            if centreVisible, previousSample == nil || previousSample == -1 {
                result[id] = LabelAnchor(point: home, occluded: false, sample: -1)
                continue
            }

            let eyeLocal4 = inverse * SIMD4(frame.eye, 1)
            let eyeLocal = SIMD3(eyeLocal4.x, eyeLocal4.y, eyeLocal4.z)
            // Hollow: nothing covers the centre, it is simply empty (a ring, a cup's mouth, a blade row).
            let hollow = !covered && !centreVisible
            func visibleSample(_ i: Int) -> (point: CGPoint, distance: CGFloat, sample: Int)? {
                let sample = index.surface[i]
                guard simd_dot(sample.normal, eyeLocal - sample.point) > 0 else { return nil }
                let w4 = object.model * SIMD4(sample.point, 1)
                let world = SIMD3(w4.x, w4.y, w4.z)
                guard simd_dot(w4, object.cut) >= 0, let point = screen(world), !Self.isCovered(world, by: object.id, in: frame) else { return nil }
                let near = hypot(point.x - home.x, point.y - home.y)
                let outward = hollow ? hypot(point.x - modelMiddle.x, point.y - modelMiddle.y) : 0
                return (point, near - 0.8 * outward, i)
            }
            var best: (point: CGPoint, distance: CGFloat, sample: Int)? = centreVisible ? (home, 0, -1) : nil
            // Keep a visible attachment until the alternative buys at least 8 points or a 15% improvement.
            let held = previousSample.flatMap { index.surface.indices.contains($0) ? visibleSample($0) : nil }
            if !centreVisible {
                for i in index.surface.indices {
                    let candidate = i == previousSample ? held : visibleSample(i)
                    if let candidate, candidate.distance < (best?.distance ?? .infinity) { best = candidate }
                }
            }
            if let held, let bestPoint = best, held.distance - bestPoint.distance <= max(8, held.distance * 0.15) {
                best = held
            }
            result[id] = LabelAnchor(point: best?.point ?? home, occluded: best == nil && covered, sample: best?.sample)
        }
        return result
    }

    /// Does the line from the eye through `centreWorld` cross the part's own surface (so a mark there is drawn on the part)?
    static func sightLineMeetsOwnMesh(_ object: StudioObject, centreWorld: SIMD3<Float>, inverse: float4x4, frame: StudioFrame) -> Bool {
        let o4 = inverse * SIMD4(frame.eye, 1), c4 = inverse * SIMD4(centreWorld, 1)
        let origin = SIMD3(o4.x, o4.y, o4.z)
        return object.mesh.index.blocks(origin: origin, direction: SIMD3(c4.x, c4.y, c4.z) - origin, tMax: 1000)
    }

    /// Is any other opaque part's real surface between the eye and `world`?
    static func isCovered(_ world: SIMD3<Float>, by id: UInt32, in frame: StudioFrame) -> Bool {
        let direction = world - frame.eye
        for other in frame.objects where other.id != id && other.opaque {
            let inverse = other.model.inverse
            let start: Float
            if other.cut != .zero {
                guard simd_dot(SIMD4(world, 1), other.cut) > 0 else { continue }
                start = -simd_dot(SIMD4(frame.eye, 1), other.cut) / simd_dot(SIMD4(direction, 0), other.cut)
            } else { start = 0 }
            let o4 = inverse * SIMD4(frame.eye + start * direction, 1), d4 = inverse * SIMD4(direction, 0)
            if other.mesh.index.blocks(origin: SIMD3(o4.x, o4.y, o4.z), direction: SIMD3(d4.x, d4.y, d4.z), tMax: 0.985 - start) { return true }
        }
        return false
    }
}
