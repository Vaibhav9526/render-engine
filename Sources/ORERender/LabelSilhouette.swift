import CoreGraphics
import simd

extension StageRenderer {
    /// Horizontal screen extent of the model over one whole camera cycle (a turntable turn or a cutaway sway, 12 samples) from the
    /// outline points of every part's real mesh, in the same top-left points as `labelProjection`. `time` should be late enough for
    /// every part to have grown.
    func labelSilhouette(at time: Double, canvas: CGSize) -> CGRect? {
        var lo = SIMD2<Double>(.infinity, .infinity), hi = SIMD2<Double>(-.infinity, -.infinity)
        for offset in stageSweepTimes(count: 12) {
            guard let frame = labelFrame(at: time + Double(offset), canvas: canvas) else { continue }
            for object in frame.objects {
                let index = object.mesh.index
                for local in index.extremes + index.corners {
                    let clip = frame.viewProjection * (object.model * SIMD4(local, 1))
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
