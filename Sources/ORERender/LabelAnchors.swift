import CoreGraphics
import simd

/// A label's attachment point on the stage, in top-left canvas points, with a screen-space occlusion verdict.
struct LabelAnchor {
    var point: CGPoint
    var occluded: Bool
}

extension StageRenderer {
    /// Anchors for labels. A part's projected centre is used when nothing opaque is in front of it; otherwise the nearest of a few
    /// interior sample points that is visible; if there is none the centre is returned with `occluded` set (the label fades).
    /// Occlusion is a CPU ray test against the oriented unit boxes of the other opaque parts (conservative: a part is only
    /// occluded when a box lies entirely between the eye and the sample), so it never hides a label that the GPU would show
    /// because of a curved silhouette, and it may keep a label that a curved occluder really hides.
    func labelProjection(at time: Double, canvas: CGSize) -> [Int: LabelAnchor] {
        guard let frame = labelFrame(at: time, canvas: canvas) else { return [:] }
        let samples: [SIMD3<Float>] = [.zero]
            + [SIMD3<Float>(0.3, 0, 0), SIMD3(-0.3, 0, 0), SIMD3(0, 0.3, 0), SIMD3(0, -0.3, 0), SIMD3(0, 0, 0.3), SIMD3(0, 0, -0.3),
               SIMD3(0.3, 0.3, 0.3), SIMD3(-0.3, 0.3, 0.3), SIMD3(0.3, 0.3, -0.3), SIMD3(-0.3, 0.3, -0.3)]
        func screen(_ world: SIMD3<Float>) -> CGPoint? {
            let clip = frame.viewProjection * SIMD4(world, 1)
            guard clip.w > 0 else { return nil }
            let x = Double(clip.x / clip.w), y = Double(clip.y / clip.w)
            guard (-1...1).contains(x), (-1...1).contains(y) else { return nil }
            return CGPoint(x: (x + 1) * canvas.width / 2, y: (1 - y) * canvas.height / 2)
        }
        var result: [Int: LabelAnchor] = [:]
        for object in frame.objects {
            let centre = object.model * SIMD4<Float>(0, 0, 0, 1)
            guard let home = screen(SIMD3(centre.x, centre.y, centre.z)) else { continue }
            var best: (CGPoint, CGFloat)?
            for (index, local) in samples.enumerated() {
                let w4 = object.model * SIMD4(local, 1)
                let world = SIMD3(w4.x, w4.y, w4.z)
                guard let point = screen(world), !Self.isCovered(world, by: object.id, in: frame) else { continue }
                let distance = hypot(point.x - home.x, point.y - home.y)
                if index == 0 { best = (point, 0); break }
                if best == nil || distance < best!.1 { best = (point, distance) }
            }
            result[Int(object.id)] = LabelAnchor(point: best?.0 ?? home, occluded: best == nil)
        }
        return result
    }

    private static func isCovered(_ world: SIMD3<Float>, by id: UInt32, in frame: StudioFrame) -> Bool {
        let direction = world - frame.eye
        for other in frame.objects where other.id != id && other.opaque {
            let inverse = other.model.inverse
            let o4 = inverse * SIMD4(frame.eye, 1), d4 = inverse * SIMD4(direction, 0)
            var near: Float = -.infinity, far: Float = .infinity
            var missed = false
            for axis in 0..<3 {
                let o = o4[axis], d = d4[axis], half: Float = 0.44
                if abs(d) < 1e-8 {
                    if abs(o) > half { missed = true; break }
                    continue
                }
                let a = (-half - o) / d, b = (half - o) / d
                near = max(near, min(a, b))
                far = min(far, max(a, b))
            }
            guard !missed, near <= far, far > 0, near < 0.985 else { continue }
            // Entirely in front of the sample (t = 1), or the sample is buried deep inside this part (a pin in a housing).
            let inside = o4 + d4
            let buried = abs(inside.x) <= 0.35 && abs(inside.y) <= 0.35 && abs(inside.z) <= 0.35
            if far < 0.985 || (buried && near > 0) { return true }
        }
        return false
    }
}
