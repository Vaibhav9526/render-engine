import CoreGraphics
import simd

extension StageRenderer {
    /// Horizontal screen extent of the model over one whole camera cycle (a turntable turn or a cutaway sway, 12 samples) from the
    /// outline points of every part's real mesh, in the same top-left points as `labelProjection`. `time` should be late enough for
    /// every part to have grown.
    func labelSilhouette(at time: Double, canvas: CGSize) -> CGRect? {
        // The sweep is of the authored camera: the person's offset is left out (see labelSilhouette(turned:)).
        silhouette(of: stageSweepTimes(count: 12).map { (time + Double($0), StageUserView.identity) }, canvas: canvas)
    }

    /// Horizontal extent of the model at the person's pitch and zoom over a whole turn of yaw, so label columns stay put while the
    /// model is dragged round (and do not breathe once the turntable carries on from the dragged view).
    func labelSilhouette(turned view: StageUserView, at time: Double, canvas: CGSize) -> CGRect? {
        var base = view
        base.autoTime = base.autoTime ?? Float(time)
        let steps = (0..<12).map { k -> (Double, StageUserView) in
            var v = base
            v.yaw += Float(k) * 2 * .pi / 12
            return (time, v)
        }
        return silhouette(of: steps, canvas: canvas)
    }

    /// Projected mesh bounds at one pose, in top-left canvas coordinates.
    public func projectedBounds(at time: Double, canvas: CGSize, user: StageUserView) -> CGRect? {
        silhouette(of: [(time, user)], canvas: canvas, includeBoundingCorners: false)
    }

    private func silhouette(of samples: [(Double, StageUserView)], canvas: CGSize, includeBoundingCorners: Bool = true) -> CGRect? {
        var lo = SIMD2<Double>(.infinity, .infinity), hi = SIMD2<Double>(-.infinity, -.infinity)
        for (when, view) in samples {
            guard let frame = labelFrame(at: when, canvas: canvas, user: view) else { continue }
            for object in frame.objects {
                let index = object.mesh.index
                let outline = includeBoundingCorners ? index.extremes + index.corners : index.extremes
                for local in outline {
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
