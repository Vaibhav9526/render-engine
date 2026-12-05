import CoreGraphics
import simd

/// A label's attachment point on the stage, in top-left canvas points, with a screen-space occlusion verdict.
struct LabelAnchor {
    var point: CGPoint
    var occluded: Bool
}

extension StageRenderer {
    /// Anchors for labels. A part's projected centre (the centre of its REAL mesh bounds) is used when nothing opaque is in front of
    /// it; otherwise the nearest of a few visible points on the part's own surface; if there is none the centre is returned with
    /// `occluded` set (the label fades).
    ///
    /// Occlusion is a ray test against the generated triangles of the other opaque parts (`MeshIndex`), so hollow shells, rings, lathe
    /// profiles, radial blade rows and copies are what they really are, not a unit box times a scale. A sample is covered when any
    /// other part's surface lies between it and the eye. `only` limits the work to the parts that have labels.
    func labelProjection(at time: Double, canvas: CGSize, only: Set<Int>? = nil) -> [Int: LabelAnchor] {
        guard let frame = labelFrame(at: time, canvas: canvas) else { return [:] }
        func screen(_ world: SIMD3<Float>) -> CGPoint? {
            let clip = frame.viewProjection * SIMD4(world, 1)
            guard clip.w > 0 else { return nil }
            let x = Double(clip.x / clip.w), y = Double(clip.y / clip.w)
            guard (-1...1).contains(x), (-1...1).contains(y) else { return nil }
            return CGPoint(x: (x + 1) * canvas.width / 2, y: (1 - y) * canvas.height / 2)
        }
        var result: [Int: LabelAnchor] = [:]
        for object in frame.objects {
            if let only, !only.contains(Int(object.id)) { continue }
            let index = object.mesh.index
            let centre = object.model * SIMD4<Float>(index.centre, 1)
            let centreWorld = SIMD3(centre.x, centre.y, centre.z)
            guard let home = screen(centreWorld) else { continue }
            let covered = Self.isCovered(centreWorld, by: object.id, in: frame)
            let inverse = object.model.inverse
            // The centre of a ring, a cup or a row of blades can be empty space: the leader would end beside the part, not on it.
            // The centre counts only when the eye's line through it meets the part's own mesh.
            if !covered, Self.sightLineMeetsOwnMesh(object, centreWorld: centreWorld, inverse: inverse, frame: frame) {
                result[Int(object.id)] = LabelAnchor(point: home, occluded: false)
                continue
            }
            // The centre is hidden (or in empty space): try points on the part's own visible surface.
            let eyeLocal4 = inverse * SIMD4(frame.eye, 1)
            let eyeLocal = SIMD3(eyeLocal4.x, eyeLocal4.y, eyeLocal4.z)
            var best: (CGPoint, CGFloat)?
            for sample in index.surface where simd_dot(sample.normal, eyeLocal - sample.point) > 0 {
                let w4 = object.model * SIMD4(sample.point, 1)
                let world = SIMD3(w4.x, w4.y, w4.z)
                guard let point = screen(world), !Self.isCovered(world, by: object.id, in: frame) else { continue }
                let distance = hypot(point.x - home.x, point.y - home.y)
                if best == nil || distance < best!.1 { best = (point, distance) }
            }
            result[Int(object.id)] = LabelAnchor(point: best?.0 ?? home, occluded: best == nil && covered)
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
            let o4 = inverse * SIMD4(frame.eye, 1), d4 = inverse * SIMD4(direction, 0)
            if other.mesh.index.blocks(origin: SIMD3(o4.x, o4.y, o4.z), direction: SIMD3(d4.x, d4.y, d4.z), tMax: 0.985) { return true }
        }
        return false
    }
}
