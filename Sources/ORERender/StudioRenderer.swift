import Metal
import simd
import Foundation

struct StudioTargets {
    let color: MTLTexture
    let depth: MTLTexture
    let ao: StudioAOTargets
    let ids: StudioIDTargets

    init?(device: MTLDevice, width: Int, height: Int, hasTransparency: Bool) {
        guard let color = Self.texture(device, .bgra8Unorm, width, height),
              let depth = Self.texture(device, .depth32Float, width, height, read: false),
              let ao = StudioAOTargets(device: device, width: width, height: height),
              let ids = StudioIDTargets(device: device, width: width, height: height,
                                        hasTransparency: hasTransparency) else { return nil }
        self.color = color
        self.depth = depth
        self.ao = ao
        self.ids = ids
    }

    static func texture(_ device: MTLDevice, _ format: MTLPixelFormat, _ width: Int, _ height: Int,
                        read: Bool = true) -> MTLTexture? {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: false)
        d.storageMode = .private
        d.usage = read ? [.renderTarget, .shaderRead] : .renderTarget
        return device.makeTexture(descriptor: d)
    }
}

struct StudioImage {
    let texture: MTLTexture
    let ids: StudioIDTargets
}

struct StudioFrameUniforms {
    var viewProjection: float4x4
    var lightProjection: float4x4
    var eye: SIMD4<Float>
    var light: SIMD4<Float>
    var ground: SIMD4<Float>
    var shadow: SIMD4<Float>
    var environment: SIMD4<Float>
}

private struct StudioObjectUniforms {
    var model: float4x4
    var normal: float4x4
    var color: SIMD4<Float>
    var surface: SIMD4<Float>
    var effects: SIMD4<Float>
}

final class StudioRenderer {
    private let device: MTLDevice
    private let ambientOcclusion: StudioAmbientOcclusion
    private let outline: StudioOutline
    private let room: StudioRoomLighting
    private let shadowPipeline: MTLRenderPipelineState
    private let groundPipeline: MTLRenderPipelineState
    private let surfacePipeline: MTLRenderPipelineState
    private let compositePipeline: MTLRenderPipelineState
    private let resolvePipeline: MTLRenderPipelineState
    private let depthOn: MTLDepthStencilState
    private let depthOff: MTLDepthStencilState
    private let depthRead: MTLDepthStencilState
    private var shadowMap: MTLTexture?
    private let particles: StudioParticles

    init(device: MTLDevice) throws {
        self.device = device
        let library = try device.makeLibrary(source: StudioShaders.source, options: nil)
        ambientOcclusion = try StudioAmbientOcclusion(device: device, library: library)
        outline = try StudioOutline(device: device, library: library)
        room = try StudioRoomLighting(device: device, library: library)
        particles = try StudioParticles(device: device)
        shadowPipeline = try Self.pipeline(device, library, "studio_light_depth", nil, color: .invalid)
        groundPipeline = try Self.pipeline(device, library, "studio_ground", "studio_contact", blend: true)
        surfacePipeline = try Self.pipeline(device, library, "studio_mesh", "studio_surface", blend: true)
        compositePipeline = try Self.pipeline(device, library, "studio_quad", "studio_composite", depth: false, blend: true)
        resolvePipeline = try Self.pipeline(device, library, "studio_quad", "studio_resolve", depth: false)

        let ds = MTLDepthStencilDescriptor()
        ds.depthCompareFunction = .less
        ds.isDepthWriteEnabled = true
        guard let on = device.makeDepthStencilState(descriptor: ds) else { throw StageError("no studio depth state") }
        ds.isDepthWriteEnabled = false
        guard let read = device.makeDepthStencilState(descriptor: ds) else { throw StageError("no studio read depth state") }
        ds.depthCompareFunction = .always
        guard let off = device.makeDepthStencilState(descriptor: ds) else { throw StageError("no studio overlay depth state") }
        depthOn = on
        depthOff = off
        depthRead = read
    }

    func prepare(on queue: MTLCommandQueue) throws {
        try room.prepare(on: queue)
    }

    static func pipeline(_ device: MTLDevice, _ library: MTLLibrary, _ vertex: String, _ fragment: String?,
                         color: MTLPixelFormat = .bgra8Unorm, depth: Bool = true,
                         blend: Bool = false) throws -> MTLRenderPipelineState {
        let d = MTLRenderPipelineDescriptor()
        d.label = fragment ?? vertex
        d.vertexFunction = library.makeFunction(name: vertex)
        d.fragmentFunction = fragment.flatMap { library.makeFunction(name: $0) }
        d.depthAttachmentPixelFormat = depth ? .depth32Float : .invalid
        let c = d.colorAttachments[0]!
        c.pixelFormat = color
        c.isBlendingEnabled = blend
        if blend {
            c.sourceRGBBlendFactor = .one
            c.sourceAlphaBlendFactor = .one
            c.destinationRGBBlendFactor = .oneMinusSourceAlpha
            c.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        }
        return try device.makeRenderPipelineState(descriptor: d)
    }

    func render(_ stage: StudioStage, in viewport: StudioViewport, at time: Float,
                commandBuffer: MTLCommandBuffer) -> StudioImage? {
        let frame = stage.frame(at: time, viewport: viewport)
        if stage.targets?.color.width != viewport.width || stage.targets?.color.height != viewport.height {
            stage.targets = StudioTargets(device: device, width: viewport.width, height: viewport.height,
                                          hasTransparency: stage.hasTransparency)
        }
        if shadowMap == nil {
            let size = StudioShadowFrame.mapSize
            shadowMap = StudioTargets.texture(device, .depth32Float, size, size)
        }
        guard let targets = stage.targets, let shadowMap,
              let radiance = room.radiance, let irradiance = room.irradiance else { return nil }

        var uniforms = StudioFrameUniforms(viewProjection: frame.viewProjection,
                                           lightProjection: frame.shadow.viewProjection, eye: SIMD4(frame.eye, 1),
                                           light: SIMD4(frame.shadow.direction, frame.shadow.radius), ground: frame.shadow.ground,
                                           shadow: SIMD4(frame.shadow.depthRange, 3.0, 0, 0),
                                           environment: SIMD4(cos(frame.yaw), sin(frame.yaw), 0, 0))
        let lightPass = MTLRenderPassDescriptor()
        lightPass.depthAttachment.texture = shadowMap
        lightPass.depthAttachment.loadAction = .clear
        lightPass.depthAttachment.clearDepth = 1
        lightPass.depthAttachment.storeAction = .store
        guard let lightEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: lightPass) else { return nil }
        lightEncoder.label = "Studio shadow map"
        lightEncoder.setRenderPipelineState(shadowPipeline)
        lightEncoder.setDepthStencilState(depthOn)
        Self.setFrame(&uniforms, on: lightEncoder, fragment: false)
        for object in frame.objects where object.opaque {
            Self.draw(object, on: lightEncoder, fragment: false)
        }
        lightEncoder.endEncoding()

        var ao = StudioAOUniforms(frame: frame, width: viewport.width, height: viewport.height)
        guard ambientOcclusion.render(targets.ao, frame: frame, frameUniforms: &uniforms, uniforms: &ao,
                                      depthOn: depthOn, commandBuffer: commandBuffer) else { return nil }

        let colorPass = MTLRenderPassDescriptor()
        colorPass.colorAttachments[0].texture = targets.color
        colorPass.colorAttachments[0].loadAction = .clear
        colorPass.colorAttachments[0].clearColor = .init(red: 0, green: 0, blue: 0, alpha: 0)
        colorPass.colorAttachments[0].storeAction = .store
        colorPass.depthAttachment.texture = targets.depth
        colorPass.depthAttachment.loadAction = .clear
        colorPass.depthAttachment.clearDepth = 1
        let live = stage.emitters.isEmpty ? nil : stage.particles(at: time)
        colorPass.depthAttachment.storeAction = live == nil ? .dontCare : .store
        guard let colorEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: colorPass) else { return nil }
        colorEncoder.label = "Studio ground and parts"
        Self.setFrame(&uniforms, on: colorEncoder, fragment: true)
        colorEncoder.setFragmentTexture(shadowMap, index: 0)
        colorEncoder.setRenderPipelineState(groundPipeline)
        colorEncoder.setDepthStencilState(depthOff)
        colorEncoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        colorEncoder.setRenderPipelineState(surfacePipeline)
        colorEncoder.setDepthStencilState(depthOn)
        colorEncoder.setFragmentTexture(targets.ao.distance, index: 1)
        colorEncoder.setFragmentTexture(targets.ao.blurred, index: 2)
        colorEncoder.setFragmentTexture(radiance, index: 3)
        colorEncoder.setFragmentTexture(irradiance, index: 4)
        ao.bind(to: colorEncoder)
        for object in frame.objects where object.opaque { Self.draw(object, on: colorEncoder, fragment: true) }
        if stage.hasTransparency {
            let forward = SIMD4(frame.forward, 0)
            let transparent = frame.objects.filter { !$0.opaque }.sorted {
                simd_dot(forward, $0.model.columns.3) > simd_dot(forward, $1.model.columns.3)
            }
            colorEncoder.setDepthStencilState(depthRead)
            for object in transparent { Self.draw(object, on: colorEncoder, fragment: true) }
        }
        colorEncoder.endEncoding()
        if let live {
            particles.encode(smoke: live.smoke, glow: live.glow, viewProjection: frame.viewProjection, viewportHeight: viewport.height,
                             color: targets.color, depth: targets.depth, depthState: depthRead, on: commandBuffer)
        }
        guard outline.render(targets.ids, objects: frame.objects, frame: &uniforms, depthState: depthOn,
                             commandBuffer: commandBuffer) else { return nil }
        return StudioImage(texture: targets.color, ids: targets.ids)
    }

    func composite(_ image: StudioImage, opacity: Float, on encoder: MTLRenderCommandEncoder) {
        outline.bind(image, opacity: opacity, to: encoder)
        encoder.setRenderPipelineState(compositePipeline)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
    }

    func resolve(_ texture: MTLTexture, on encoder: MTLRenderCommandEncoder) {
        encoder.setRenderPipelineState(resolvePipeline)
        encoder.setFragmentTexture(texture, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
    }

    static func setFrame(_ uniforms: inout StudioFrameUniforms, on encoder: MTLRenderCommandEncoder, fragment: Bool) {
        let size = MemoryLayout<StudioFrameUniforms>.stride
        encoder.setVertexBytes(&uniforms, length: size, index: 1)
        if fragment { encoder.setFragmentBytes(&uniforms, length: size, index: 1) }
    }

    static func draw(_ object: StudioObject, on encoder: MTLRenderCommandEncoder, fragment: Bool) {
        var u = StudioObjectUniforms(model: object.model, normal: object.normal, color: object.material.color,
                                     surface: object.material.surface, effects: object.material.effects)
        let size = MemoryLayout<StudioObjectUniforms>.stride
        encoder.setVertexBuffer(object.mesh.vertexBuffer, offset: 0, index: 0)
        encoder.setVertexBytes(&u, length: size, index: 2)
        if fragment { encoder.setFragmentBytes(&u, length: size, index: 2) }
        encoder.drawIndexedPrimitives(type: .triangle, indexCount: object.mesh.indexCount, indexType: .uint32,
                                      indexBuffer: object.mesh.indexBuffer, indexBufferOffset: 0)
    }
}
