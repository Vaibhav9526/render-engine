import CoreGraphics
import Foundation

extension InkRenderer {
    /// Stage time of a frame (the same clock encodeFrame uses).
    func stageElapsed(at time: Double) -> Double {
        let start = max(stageStart, windows.first { $0.index == stageWindow }?.start ?? stageStart)
        let raw = max(0, time - start)
        return stageClockOverride.map { max(0, $0(raw)) } ?? raw
    }

    /// Anchors, silhouette and the rest-pose probe for labels, in canvas points. Nil when there is no stage.
    func stageLabelInputs(at time: Double) -> LabelStageInputs? {
        guard let stageRenderer else { return nil }
        let rect = stageRect ?? CGRect(x: 0, y: 0, width: Double(canvas.x), height: Double(canvas.y))
        let size = rect.size
        let elapsed = stageElapsed(at: time)
        let anchors = labelLayouts.projectAnchors(at: time) { previous in
            stageRenderer.labelProjection(at: elapsed, canvas: size, previous: previous).mapValues {
                LabelAnchor(point: CGPoint(x: rect.minX + $0.point.x, y: rect.minY + $0.point.y),
                            occluded: $0.occluded, sample: $0.sample)
            }
        }
        var silhouette: CGRect?
        let view = stageRenderer.userView
        if !view.isIdentity {
            // The person has turned the model: columns follow the silhouette at their pitch and zoom, over a whole turn of yaw. The
            // result is cached by a coarse key so it is not rebuilt on every frame of a drag.
            let key = SIMD3<Int>(Int((view.pitch * 20).rounded()), Int((view.zoom * 20).rounded()), Int(size.width))
            if labelLayouts.turnedKey != key || labelLayouts.turned == nil {
                var probe = view
                probe.autoTime = 4 + 0.12 * Float(anchors.count + 8)
                let found = stageRenderer.labelSilhouette(turned: probe, at: Double(probe.autoTime ?? 4), canvas: size)
                labelLayouts.turned = found.map { CGRect(x: $0.minX, y: $0.minY, width: $0.width, height: $0.height) }
                labelLayouts.turnedKey = key
            }
            silhouette = labelLayouts.turned.map { CGRect(x: rect.minX + $0.minX, y: rect.minY + $0.minY, width: $0.width, height: $0.height) }
        } else if let known = labelLayouts.silhouette {
            silhouette = known
        } else {
            // Measured once the whole model has grown in (parts added in later beats included), so a later label's column is
            // never placed over a part that arrives after the first labels; the sway repeats, so the framing is the same.
            let settled = 300 + 0.12 * Double(anchors.count + 8)
            silhouette = stageRenderer.labelSilhouette(at: settled, canvas: size)
                .map { CGRect(x: rect.minX + $0.minX, y: rect.minY + $0.minY, width: $0.width, height: $0.height) }
            labelLayouts.silhouette = .some(silhouette)
        }
        let centre = silhouette?.midX ?? rect.midX
        let origin = max(stageStart, windows.first { $0.index == stageWindow }?.start ?? stageStart)
        return LabelStageInputs(anchors: anchors, silhouette: silhouette) { part, start in
            // The pose where the label first shows, once its part has grown in.
            let probe = max(max(0, start - origin), StageEntry.partGrown(index: part - 1) + 0.15)
            guard let a = stageRenderer.labelProjection(at: probe, canvas: size)[part] else { return nil }
            return Float(rect.minX + a.point.x - centre)
        }
    }
}
