import Metal
import simd

package struct StudioCameraRays {
    package let origin: SIMD3<Float>
    package let x: SIMD3<Float>
    package let y: SIMD3<Float>

    package init(viewProjection: float4x4, eye: SIMD3<Float>, forward: SIMD3<Float>) {
        let inverse = viewProjection.inverse
        func ray(_ x: Float, _ y: Float) -> SIMD3<Float> {
            let near = inverse * SIMD4(x, y, 0, 1)
            let delta = SIMD3(near.x, near.y, near.z) / near.w - eye
            return delta / simd_dot(delta, forward)
        }
        origin = ray(-1, 1)
        x = ray(1, 1) - origin
        y = ray(-1, -1) - origin
    }
}

struct StudioAOTargets {
    let distance: MTLTexture
    let depth: MTLTexture
    let raw: MTLTexture
    let blurred: MTLTexture

    init?(device: MTLDevice, width: Int, height: Int) {
        let w = (width + 1) / 2, h = (height + 1) / 2
        guard let distance = StudioTargets.texture(device, .r32Float, w, h),
              let depth = StudioTargets.texture(device, .depth32Float, w, h, read: false),
              let raw = StudioTargets.texture(device, .r16Float, w, h),
              let blurred = StudioTargets.texture(device, .r16Float, w, h) else { return nil }
        self.distance = distance
        self.depth = depth
        self.raw = raw
        self.blurred = blurred
    }
}

struct StudioAOUniforms {
    var eyeRadius: SIMD4<Float>
    var forwardStrength: SIMD4<Float>
    var rayOrigin: SIMD4<Float>
    var rayX: SIMD4<Float>
    var rayY: SIMD4<Float>
    var targetSize: SIMD2<Float>

    init(frame: StudioFrame, width: Int, height: Int) {
        let rays = StudioCameraRays(viewProjection: frame.viewProjection, eye: frame.eye, forward: frame.forward)
        eyeRadius = SIMD4(frame.eye, max(0.2 * frame.shadow.radius, 1e-5))
        forwardStrength = SIMD4(frame.forward, 2.2)
        rayOrigin = SIMD4(rays.origin, 0)
        rayX = SIMD4(rays.x, 0)
        rayY = SIMD4(rays.y, 0)
        targetSize = SIMD2(Float(width), Float(height))
    }

    mutating func bind(to encoder: MTLRenderCommandEncoder) {
        encoder.setFragmentBytes(&self, length: MemoryLayout<Self>.stride, index: 3)
    }
}

final class StudioAmbientOcclusion {
    private let distancePipeline: MTLRenderPipelineState
    private let occlusionPipeline: MTLRenderPipelineState
    private let blurPipeline: MTLRenderPipelineState

    init(device: MTLDevice, library: MTLLibrary) throws {
        distancePipeline = try StudioRenderer.pipeline(device, library, "studio_mesh", "studio_distance", color: .r32Float)
        occlusionPipeline = try StudioRenderer.pipeline(device, library, "studio_quad", "studio_ao", color: .r16Float, depth: false)
        blurPipeline = try StudioRenderer.pipeline(device, library, "studio_quad", "studio_ao_blur", color: .r16Float, depth: false)
    }

    func render(_ targets: StudioAOTargets, frame: StudioFrame, frameUniforms: inout StudioFrameUniforms,
                uniforms: inout StudioAOUniforms, depthOn: MTLDepthStencilState,
                commandBuffer: MTLCommandBuffer) -> Bool {
        let pass = Self.pass(targets.distance)
        pass.depthAttachment.texture = targets.depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = 1
        pass.depthAttachment.storeAction = .dontCare
        guard let distance = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return false }
        distance.label = "Studio camera distance"
        distance.setRenderPipelineState(distancePipeline)
        distance.setDepthStencilState(depthOn)
        StudioRenderer.setFrame(&frameUniforms, on: distance, fragment: false)
        uniforms.bind(to: distance)
        for object in frame.objects where object.opaque && object.color.w >= 1 {
            StudioRenderer.draw(object, on: distance, fragment: false)
        }
        distance.endEncoding()

        guard let occlusion = commandBuffer.makeRenderCommandEncoder(descriptor: Self.pass(targets.raw)) else { return false }
        occlusion.label = "Studio ambient occlusion"
        occlusion.setRenderPipelineState(occlusionPipeline)
        occlusion.setFragmentTexture(targets.distance, index: 0)
        uniforms.bind(to: occlusion)
        occlusion.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        occlusion.endEncoding()

        guard let blur = commandBuffer.makeRenderCommandEncoder(descriptor: Self.pass(targets.blurred)) else { return false }
        blur.label = "Studio ambient occlusion blur"
        blur.setRenderPipelineState(blurPipeline)
        blur.setFragmentTexture(targets.distance, index: 0)
        blur.setFragmentTexture(targets.raw, index: 1)
        uniforms.bind(to: blur)
        blur.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        blur.endEncoding()
        return true
    }

    private static func pass(_ color: MTLTexture) -> MTLRenderPassDescriptor {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = color
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = .init(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        return pass
    }
}
