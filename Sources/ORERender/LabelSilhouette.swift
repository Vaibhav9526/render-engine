import CoreGraphics
import simd

extension StageRenderer {
    /// Horizontal screen extent of the model over one whole turntable sweep (12 yaw samples of every part's bounding box), in the
    /// same top-left points as `labelProjection`. `time` should be late enough for every part to have grown.
    func labelSilhouette(at time: Double, canvas: CGSize) -> CGRect? {
        guard let f0 = labelFrame(at: 0, canvas: canvas), let f1 = labelFrame(at: 1, canvas: canvas) else { return nil }
        let rate = Double(abs(f1.yaw - f0.yaw))
        let period = rate > 1e-5 ? 2 * Double.pi / rate : 0
        let count = period > 0 ? 12 : 1
        var lo = SIMD2<Double>(.infinity, .infinity), hi = SIMD2<Double>(-.infinity, -.infinity)
        for k in 0..<count {
            guard let frame = labelFrame(at: time + Double(k) * period / Double(count), canvas: canvas) else { continue }
            for object in frame.objects {
                for corner in 0..<8 {
                    let local = SIMD4<Float>(corner & 1 == 0 ? -0.5 : 0.5, corner & 2 == 0 ? -0.5 : 0.5,
                                             corner & 4 == 0 ? -0.5 : 0.5, 1)
                    let clip = frame.viewProjection * (object.model * local)
                    guard clip.w > 0 else { continue }
                    let x = (Double(clip.x / clip.w) + 1) * canvas.width / 2
                    let y = (1 - Double(clip.y / clip.w)) * canvas.height / 2
                    lo = simd_min(lo, SIMD2(x, y))
                    hi = simd_max(hi, SIMD2(x, y))
                }
            }
        }
        guard lo.x.isFinite, hi.x.isFinite else { return nil }
        return CGRect(x: lo.x, y: lo.y, width: hi.x - lo.x, height: hi.y - lo.y)
    }
}
