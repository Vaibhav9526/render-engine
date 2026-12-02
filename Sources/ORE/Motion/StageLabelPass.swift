import Metal
import simd

struct StageLabelTexture {
    let texture: MTLTexture
    let size: Point
    let color: RGBA
}

private struct LeaderUniforms {
    var start: Point
    var end: Point
    var color: SIMD4<Float>
    var pixelSize: Float
}

struct StageLabelPass {
    let pipeline: MTLRenderPipelineState
    let textPipeline: MTLRenderPipelineState

    func draw(frame: StageFrame, textures: [StageMarkIndex: StageLabelTexture], rect: SIMD4<Float>,
              viewSize: Point, scale: Float, encoder: MTLRenderCommandEncoder) {
        let anchors = frame.labels.compactMap { timing -> StageLabelAnchor? in
            let event = timing.event
            guard timing.progress > 0, let text = textures[event.index] else { return nil }
            let position: SIMD4<Float>
            if let id = event.mark.partID {
                guard let index = frame.partIndices[id], let model = frame.models[index], model.color.a > 0 else { return nil }
                position = model.localToWorld * SIMD4(stageVector(event.mark.anchor) ?? .zero, 1)
            } else {
                guard let anchor = stageVector(event.mark.anchor) else { return nil }
                position = SIMD4(anchor, 1)
            }
            guard let point = StageLabelLayout.project(position, viewProjection: frame.view.viewProjection, rect: rect) else { return nil }
            let side = event.mark.side ?? (point.x < rect.x + rect.z / 2 ? .left : .right)
            return StageLabelAnchor(id: event.index, point: point, size: text.size, side: side, progress: timing.progress)
        }
        let placements = StageLabelLayout.place(anchors, in: rect)
        guard !placements.isEmpty else { return }

        encoder.setRenderPipelineState(pipeline)
        for placement in placements {
            guard let text = textures[placement.anchor.id] else { continue }
            let a = placement.anchor.point
            let b = a + (placement.leaderEnd - a) * placement.anchor.progress
            let lo = simd_min(a, b) - 5, hi = simd_max(a, b) + 5
            let size = hi - lo
            var quad = CompUniforms(rect: SIMD4(lo.x, lo.y, size.x, size.y), viewSize: viewSize,
                                    color: .zero, progress: 0, soft: 0)
            var color = text.color.simd
            color.w *= placement.anchor.progress
            var leader = LeaderUniforms(start: a, end: b, color: color, pixelSize: 1 / scale)
            encoder.setVertexBytes(&quad, length: MemoryLayout<CompUniforms>.stride, index: 0)
            encoder.setFragmentBytes(&quad, length: MemoryLayout<CompUniforms>.stride, index: 0)
            encoder.setFragmentBytes(&leader, length: MemoryLayout<LeaderUniforms>.stride, index: 1)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }

        encoder.setRenderPipelineState(textPipeline)
        for placement in placements {
            guard let text = textures[placement.anchor.id] else { continue }
            let origin = placement.origin
            var quad = CompUniforms(rect: SIMD4(origin.x, origin.y, text.size.x, text.size.y), viewSize: viewSize,
                                    color: text.color.simd, progress: placement.anchor.progress, soft: 0.004)
            encoder.setVertexBytes(&quad, length: MemoryLayout<CompUniforms>.stride, index: 0)
            encoder.setFragmentBytes(&quad, length: MemoryLayout<CompUniforms>.stride, index: 0)
            encoder.setFragmentTexture(text.texture, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
    }

    static let shader = """
    struct LeaderU { float2 start; float2 end; float4 color; float pixelSize; };

    fragment float4 stage_leader(CompOut in [[stage_in]], constant CompU& quad [[buffer(0)]],
                                 constant LeaderU& leader [[buffer(1)]]) {
        float2 p = quad.rect.xy + in.uv * quad.rect.zw;
        float2 segment = leader.end - leader.start;
        float2 local = p - leader.start;
        float t = saturate(dot(local, segment) / max(dot(segment, segment), 1e-6));
        float line = length(local - segment * t) - 0.65;
        float dotEdge = length(local) - 2.2;
        float d = min(line, dotEdge);
        float ink = saturate(0.5 - d / leader.pixelSize) * leader.color.a;
        float halo = saturate(0.5 - (d - 0.8) / leader.pixelSize) * leader.color.a * 0.62;
        return float4(leader.color.rgb * ink + halo * (1.0 - ink), ink + halo * (1.0 - ink));
    }
    """
}
