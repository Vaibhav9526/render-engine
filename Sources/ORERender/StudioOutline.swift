import Metal

struct StudioIDTargets {
    let opaque: MTLTexture
    let clear: MTLTexture?
    let depth: MTLTexture

    init?(device: MTLDevice, width: Int, height: Int, hasTransparency: Bool) {
        guard let opaque = StudioTargets.texture(device, .r32Uint, width, height),
              let depth = StudioTargets.texture(device, .depth32Float, width, height, read: false) else { return nil }
        self.opaque = opaque
        self.depth = depth
        if hasTransparency {
            guard let target = StudioTargets.texture(device, .r32Uint, width, height) else { return nil }
            clear = target
        } else {
            clear = nil
        }
    }
}

private struct StudioInkUniforms {
    var opacity: Float
    var hasTransparency: UInt32
}

final class StudioOutline {
    private let idPipeline: MTLRenderPipelineState

    init(device: MTLDevice, library: MTLLibrary) throws {
        idPipeline = try StudioRenderer.pipeline(device, library, "studio_mesh", "studio_id", color: .r32Uint)
    }

    func render(_ targets: StudioIDTargets, objects: [StudioObject], frame: inout StudioFrameUniforms,
                depthState: MTLDepthStencilState, commandBuffer: MTLCommandBuffer) -> Bool {
        func drawIDs(to texture: MTLTexture, opaque: Bool, depthLoad: MTLLoadAction, depthStore: MTLStoreAction) -> Bool {
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = texture
            pass.colorAttachments[0].loadAction = .clear
            pass.colorAttachments[0].clearColor = .init(red: 0, green: 0, blue: 0, alpha: 0)
            pass.colorAttachments[0].storeAction = .store
            pass.depthAttachment.texture = targets.depth
            pass.depthAttachment.loadAction = depthLoad
            pass.depthAttachment.clearDepth = 1
            pass.depthAttachment.storeAction = depthStore
            guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return false }
            encoder.label = opaque ? "Studio opaque IDs" : "Studio transparent IDs"
            encoder.setRenderPipelineState(idPipeline)
            encoder.setDepthStencilState(depthState)
            StudioRenderer.setFrame(&frame, on: encoder, fragment: false)
            for object in objects where object.opaque == opaque {
                var id = object.id
                encoder.setFragmentBytes(&id, length: MemoryLayout<UInt32>.stride, index: 0)
                StudioRenderer.draw(object, on: encoder, fragment: false)
            }
            encoder.endEncoding()
            return true
        }

        let hasTransparency = targets.clear != nil
        guard drawIDs(to: targets.opaque, opaque: true, depthLoad: .clear,
                      depthStore: hasTransparency ? .store : .dontCare) else { return false }
        guard let clear = targets.clear else { return true }
        return drawIDs(to: clear, opaque: false, depthLoad: .load, depthStore: .dontCare)
    }

    func bind(_ image: StudioImage, opacity: Float, to encoder: MTLRenderCommandEncoder) {
        var uniforms = StudioInkUniforms(opacity: opacity, hasTransparency: image.ids.clear == nil ? 0 : 1)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<StudioInkUniforms>.stride, index: 0)
        encoder.setFragmentTexture(image.texture, index: 0)
        encoder.setFragmentTexture(image.ids.opaque, index: 1)
        encoder.setFragmentTexture(image.ids.clear ?? image.ids.opaque, index: 2)
    }
}
