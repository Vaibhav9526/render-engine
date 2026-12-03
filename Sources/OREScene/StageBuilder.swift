import CoreGraphics
import Foundation
import simd

/// Turns the model's `stage3d` mark into a renderable `StageScene` and sizes the sheet it sits on from the model's real
/// extents, so tall, wide and tiny models are never squeezed into a rectangle that clips them.
public enum StageBuilder {
    public static let minimumSheet = CGSize(width: 420, height: 320)
    public static let maximumFraction: CGFloat = 0.7
    public static let margin: CGFloat = 16

    private static func vector(_ values: [Double]?) -> SIMD3<Float>? {
        guard let v = values, v.count >= 3, v.prefix(3).allSatisfy({ $0.isFinite }) else { return nil }
        return SIMD3(Float(v[0]), Float(v[1]), Float(v[2]))
    }

    /// The agent's parts (kind, pos, scale, rot, mat, color) as renderer parts. Unknown kinds and materials are the
    /// renderer's to fall back on; nothing here throws.
    public static func parts(from mark: Mark) -> [StagePart] {
        (mark.parts ?? []).prefix(40).map { p in
            StagePart(kind: p.kind, pos: vector(p.pos), scale: vector(p.scale), rot: vector(p.rot), mat: p.mat, color: p.color)
        }
    }

    /// Half-sizes of the parts along x (width), y (height) and z (depth), from positions and scales.
    public static func extents(of parts: [StagePart]) -> SIMD3<Float> {
        guard !parts.isEmpty else { return SIMD3(1, 1, 1) }
        var lo = SIMD3<Float>(repeating: .greatestFiniteMagnitude), hi = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
        for part in parts {
            let center = part.pos ?? .zero
            let scale = part.scale ?? SIMD3(repeating: 1)
            // An unrotated part keeps its shape; a rotated one can reach up to its largest half-size in any direction.
            let rotated = (part.rot ?? .zero) != .zero
            let reach = rotated ? SIMD3<Float>(repeating: max(abs(scale.x), abs(scale.y), abs(scale.z)) * 0.5)
                                : SIMD3<Float>(abs(scale.x), abs(scale.y), abs(scale.z)) * 0.5
            lo = simd_min(lo, center - reach)
            hi = simd_max(hi, center + reach)
        }
        return simd_max(hi - lo, SIMD3(repeating: 0.001))
    }

    /// The sheet: aspect follows the object (a tall object gets a tall sheet), at least 420 x 320 points, at most 70% of
    /// the canvas, centred on the model's requested rectangle (or the right of the screen) and kept on the canvas.
    public static func sheetRect(parts: [StagePart], requested: CGRect?, canvas: CGSize) -> CGRect {
        let size = extents(of: parts)
        let wide = Double(size.x + 0.5 * size.z)
        let tall = Double(size.y * 0.9 + 0.35 * size.z)
        let aspect = min(max(wide / max(tall, 0.001), 0.55), 2.0)
        let maxW = canvas.width * maximumFraction, maxH = canvas.height * maximumFraction
        var height = min(max(canvas.height * 0.5, minimumSheet.height), maxH)
        var width = height * CGFloat(aspect)
        if width > maxW { width = maxW; height = width / CGFloat(aspect) }
        width = max(width, minimumSheet.width)
        height = max(height, minimumSheet.height)
        width = min(width, canvas.width - 2 * margin)
        height = min(height, canvas.height - 2 * margin)
        let center = requested.map { CGPoint(x: $0.midX, y: $0.midY) } ?? CGPoint(x: canvas.width * 0.68, y: canvas.height * 0.46)
        let x = min(max(center.x - width / 2, margin), canvas.width - width - margin)
        let y = min(max(center.y - height / 2, margin), canvas.height - height - margin)
        return CGRect(x: x, y: y, width: width, height: height).integral
    }

    /// The scene for a reply: if one beat carries a `stage3d` mark, the stage, its sheet and its start time (the start of that
    /// beat) are set. Further stage marks are ignored.
    public static func inkScene(width: Int, height: Int, beats: [Beat], lineDurations: [Double]) -> InkScene {
        var scene = InkScene(width: width, height: height, beats: beats, lineDurations: lineDurations)
        var start = 0.0
        for (index, beat) in beats.enumerated() {
            if let mark = beat.marks.first(where: { $0.kind == "stage3d" }) {
                let parts = parts(from: mark)
                guard !parts.isEmpty else { break }
                scene.stage = StageScene(parts: parts)
                scene.stageStart = start
                scene.stageRect = sheetRect(parts: parts, requested: mark.rect, canvas: CGSize(width: width, height: height))
                break
            }
            start += index < lineDurations.count ? lineDurations[index] : 0
        }
        return scene
    }
}
