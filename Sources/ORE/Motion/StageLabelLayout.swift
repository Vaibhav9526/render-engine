import simd

struct StageLabelAnchor {
    let id: StageMarkIndex
    let point: Point
    let size: Point
    let side: LabelSide3D
    let progress: Float
}

struct StageLabelPlacement {
    let anchor: StageLabelAnchor
    let origin: Point
    let leaderEnd: Point
}

enum StageLabelLayout {
    static func project(_ position: SIMD4<Float>, viewProjection: float4x4, rect: SIMD4<Float>) -> Point? {
        let clip = viewProjection * position
        guard clip.w > 0 else { return nil }
        let ndc = clip / clip.w
        guard abs(ndc.x) <= 1, abs(ndc.y) <= 1, ndc.z >= 0, ndc.z <= 1 else { return nil }
        return Point(rect.x + (ndc.x + 1) * rect.z / 2, rect.y + (1 - ndc.y) * rect.w / 2)
    }

    static func place(_ anchors: [StageLabelAnchor], in rect: SIMD4<Float>) -> [StageLabelPlacement] {
        let inset: Float = 8
        let gap: Float = 4
        let top = rect.y + inset
        let bottom = rect.y + rect.w - inset
        return [LabelSide3D.left, .right].flatMap { side in
            var height: Float = 0
            let fitting = anchors.filter { anchor in
                guard anchor.side == side, anchor.size.x + 2 * inset <= rect.z,
                      height + anchor.size.y <= bottom - top else { return false }
                height += anchor.size.y + gap
                return true
            }.sorted { lhs, rhs in
                if lhs.point.y != rhs.point.y { return lhs.point.y < rhs.point.y }
                if lhs.id.beat != rhs.id.beat { return lhs.id.beat < rhs.id.beat }
                return lhs.id.mark < rhs.id.mark
            }

            var next = top
            var positions: [Float] = []
            for anchor in fitting {
                let y = max(next, anchor.point.y - anchor.size.y / 2)
                positions.append(y)
                next = y + anchor.size.y + gap
            }
            next = bottom
            for i in fitting.indices.reversed() {
                positions[i] = min(positions[i], next - fitting[i].size.y)
                next = positions[i] - gap
            }

            return zip(fitting, positions).map { anchor, y in
                let x = side == .left ? rect.x + inset : rect.x + rect.z - inset - anchor.size.x
                let edge = side == .left ? x + anchor.size.x : x
                return StageLabelPlacement(anchor: anchor, origin: Point(x, y),
                                           leaderEnd: Point(edge, y + anchor.size.y / 2))
            }
        }
    }
}
