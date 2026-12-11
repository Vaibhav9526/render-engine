import Metal
import simd
import Foundation

struct StudioTargets {
    let color: MTLTexture
    let samples: MTLTexture
    let depth: MTLTexture
    let transparentDepth: MTLTexture?
    let contact: MTLTexture
    let ao: StudioAOTargets

    init?(device: MTLDevice, width: Int, height: Int, sampleCount: Int, needsTransparentDepth: Bool) {
        guard let color = Self.texture(device, .rgba16Float, width, height),
              let depth = Self.attachment(device, .depth32Float, width, height, samples: sampleCount),
              let contact = Self.texture(device, .r16Float, (width + 3) / 4, (height + 3) / 4),
              let ao = StudioAOTargets(device: device, width: width, height: height),
              let samples = sampleCount == 1 ? color :
                  Self.attachment(device, .rgba16Float, width, height, samples: sampleCount) else { return nil }
        self.color = color
        self.samples = samples
        self.depth = depth
        transparentDepth = needsTransparentDepth ? Self.texture(device, .depth32Float, width, height) : nil
        if needsTransparentDepth, transparentDepth == nil { return nil }
        self.contact = contact
        self.ao = ao
    }

    static func texture(_ device: MTLDevice, _ format: MTLPixelFormat, _ width: Int, _ height: Int,
                        read: Bool = true) -> MTLTexture? {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: false)
        d.storageMode = .private
        d.usage = read ? [.renderTarget, .shaderRead] : .renderTarget
        return device.makeTexture(descriptor: d)
    }
    private static func attachment(_ device: MTLDevice, _ format: MTLPixelFormat,
                                   _ width: Int, _ height: Int, samples: Int) -> MTLTexture? {
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: false)
        d.textureType = samples > 1 ? .type2DMultisample : .type2D
        d.sampleCount = samples
        d.storageMode = device.supportsFamily(.apple1) ? .memoryless : .private
        d.usage = .renderTarget
        return device.makeTexture(descriptor: d)
    }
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
    private let sampleCount: Int
    private let room: StudioRoomLighting
    private let shadowPipeline: MTLRenderPipelineState
    private let contactPipeline: MTLRenderPipelineState
    private let groundPipeline: MTLRenderPipelineState
    private let surfacePipeline: MTLRenderPipelineState
    private let transparentDepthPipeline: MTLRenderPipelineState
    private let compositePipeline: MTLRenderPipelineState
    private let depthOn: MTLDepthStencilState
    private let depthOff: MTLDepthStencilState
    private let depthRead: MTLDepthStencilState
    private var shadowMap: MTLTexture?
    private let particles: StudioParticles

    init(device: MTLDevice) throws {
        self.device = device
        sampleCount = [4, 2, 1].first(where: { device.supportsTextureSampleCount($0) }) ?? 1
        let library = try device.makeLibrary(source: StudioShaders.source, options: nil)
        ambientOcclusion = try StudioAmbientOcclusion(device: device, library: library)
        room = try StudioRoomLighting(device: device, library: library)
        particles = try StudioParticles(device: device, sampleCount: sampleCount)
        shadowPipeline = try Self.pipeline(device, library, "studio_light_depth", nil, color: .invalid)
        contactPipeline = try Self.pipeline(device, library, "studio_ground", "studio_contact_mask",
                                            color: .r16Float, depth: false)
        groundPipeline = try Self.pipeline(device, library, "studio_quad", "studio_contact",
                                           color: .rgba16Float, blend: true, samples: sampleCount, groundOpacity: true)
        surfacePipeline = try Self.pipeline(device, library, "studio_mesh", "studio_surface",
                                            color: .rgba16Float, blend: true, samples: sampleCount)
        transparentDepthPipeline = try Self.pipeline(device, library, "studio_mesh", nil, color: .invalid)
        compositePipeline = try Self.pipeline(device, library, "studio_quad", "studio_composite", depth: false)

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
                         blend: Bool = false, samples: Int = 1, groundOpacity: Bool = false) throws -> MTLRenderPipelineState {
        let d = MTLRenderPipelineDescriptor()
        d.label = fragment ?? vertex
        d.vertexFunction = library.makeFunction(name: vertex)
        d.fragmentFunction = fragment.flatMap { library.makeFunction(name: $0) }
        d.depthAttachmentPixelFormat = depth ? .depth32Float : .invalid
        d.rasterSampleCount = samples
        let c = d.colorAttachments[0]!
        c.pixelFormat = color
        c.isBlendingEnabled = blend
        if blend {
            c.sourceRGBBlendFactor = .one
            c.sourceAlphaBlendFactor = groundOpacity ? .blendAlpha : .one
            c.destinationRGBBlendFactor = .oneMinusSourceAlpha
            c.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        }
        return try device.makeRenderPipelineState(descriptor: d)
    }

    func render(_ stage: StudioStage, in viewport: StudioViewport, at time: Float,
                commandBuffer: MTLCommandBuffer) -> MTLTexture? {
        let frame = stage.frame(at: time, viewport: viewport)
        if stage.targets?.color.width != viewport.width || stage.targets?.color.height != viewport.height {
            stage.targets = StudioTargets(device: device, width: viewport.width, height: viewport.height,
                                          sampleCount: sampleCount,
                                          needsTransparentDepth: stage.hasTransparency && !stage.emitters.isEmpty)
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
                                           shadow: SIMD4(frame.shadow.depthRange, 0, Float(viewport.width), Float(viewport.height)),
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
        // No shadows at all (owner's call, 2026-12-12): nothing is drawn into the shadow map, so every surface is lit, there is no
        // ground shadow and no occlusion haze. The shadow passes stay in place, empty, so they can come back as one switch.
        let shadowless = true
        for object in frame.objects where object.opaque && !shadowless {
            Self.draw(object, on: lightEncoder, fragment: false)
        }
        lightEncoder.endEncoding()

        let groundOpacity = shadowless ? 0 : frame.shadow.opacity(eye: frame.eye, forward: frame.forward)
        if groundOpacity > 0 {
            let contactPass = MTLRenderPassDescriptor()
            contactPass.colorAttachments[0].texture = targets.contact
            contactPass.colorAttachments[0].loadAction = .clear
            contactPass.colorAttachments[0].clearColor = MTLClearColor()
            contactPass.colorAttachments[0].storeAction = .store
            guard let contactEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: contactPass) else { return nil }
            contactEncoder.label = "Studio contact shadow mask"
            contactEncoder.setRenderPipelineState(contactPipeline)
            Self.setFrame(&uniforms, on: contactEncoder, fragment: true)
            contactEncoder.setFragmentTexture(shadowMap, index: 0)
            contactEncoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            contactEncoder.endEncoding()
        }

        var ao = StudioAOUniforms(frame: frame, width: viewport.width, height: viewport.height)
        if shadowless {
            // No ambient-occlusion haze either: the occlusion target is cleared to fully open.
            let open = MTLRenderPassDescriptor()
            open.colorAttachments[0].texture = targets.ao.blurred
            open.colorAttachments[0].loadAction = .clear
            open.colorAttachments[0].clearColor = MTLClearColor(red: 1, green: 1, blue: 1, alpha: 1)
            open.colorAttachments[0].storeAction = .store
            commandBuffer.makeRenderCommandEncoder(descriptor: open)?.endEncoding()
        } else {
            guard ambientOcclusion.render(targets.ao, frame: frame, frameUniforms: &uniforms, uniforms: &ao,
                                          depthOn: depthOn, commandBuffer: commandBuffer) else { return nil }
        }

        let live = stage.emitters.isEmpty ? nil : particles.prepare(stage.particles(at: time), frame: frame, viewport: viewport)
        let clearObjects = stage.hasTransparency ? frame.objects.filter { !$0.opaque && $0.material.color.w > 0 } : []
        let transparentDepth = live != nil && !clearObjects.isEmpty ? targets.transparentDepth : nil
        if let transparentDepth {
            let pass = MTLRenderPassDescriptor()
            pass.depthAttachment.texture = transparentDepth
            pass.depthAttachment.loadAction = .clear
            pass.depthAttachment.clearDepth = 1
            pass.depthAttachment.storeAction = .store
            guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return nil }
            encoder.label = "Studio transparent depth for particles"
            encoder.setRenderPipelineState(transparentDepthPipeline)
            encoder.setDepthStencilState(depthOn)
            Self.setFrame(&uniforms, on: encoder, fragment: false)
            for object in clearObjects { Self.draw(object, on: encoder, fragment: false) }
            encoder.endEncoding()
        }

        let colorPass = MTLRenderPassDescriptor()
        colorPass.colorAttachments[0].texture = targets.samples
        colorPass.colorAttachments[0].loadAction = .clear
        colorPass.colorAttachments[0].clearColor = .init(red: 0, green: 0, blue: 0, alpha: 0)
        colorPass.colorAttachments[0].storeAction = sampleCount > 1 ? .multisampleResolve : .store
        if sampleCount > 1 { colorPass.colorAttachments[0].resolveTexture = targets.color }
        colorPass.depthAttachment.texture = targets.depth
        colorPass.depthAttachment.loadAction = .clear
        colorPass.depthAttachment.clearDepth = 1
        colorPass.depthAttachment.storeAction = .dontCare
        guard let colorEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: colorPass) else { return nil }
        colorEncoder.label = "Studio ground, parts and particles"
        Self.setFrame(&uniforms, on: colorEncoder, fragment: true)
        if groundOpacity > 0 {
            colorEncoder.setFragmentTexture(targets.contact, index: 0)
            colorEncoder.setRenderPipelineState(groundPipeline)
            colorEncoder.setDepthStencilState(depthOff)
            colorEncoder.setBlendColor(red: 0, green: 0, blue: 0, alpha: groundOpacity)
            colorEncoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
        colorEncoder.setRenderPipelineState(surfacePipeline)
        colorEncoder.setDepthStencilState(depthOn)
        colorEncoder.setFragmentTexture(shadowMap, index: 0)
        colorEncoder.setFragmentTexture(targets.ao.distance, index: 1)
        colorEncoder.setFragmentTexture(targets.ao.blurred, index: 2)
        colorEncoder.setFragmentTexture(radiance, index: 3)
        colorEncoder.setFragmentTexture(irradiance, index: 4)
        ao.bind(to: colorEncoder)
        for object in frame.objects where object.opaque { Self.draw(object, on: colorEncoder, fragment: true) }
        if let live, let transparentDepth {
            colorEncoder.setDepthStencilState(depthRead)
            particles.draw(live, frame: frame, transparentDepth: transparentDepth, fallback: shadowMap, behind: true, on: colorEncoder)
        }
        if !clearObjects.isEmpty {
            let forward = SIMD4(frame.forward, 0)
            var transparent: [(object: StudioObject, depth: Float)] = []
            for object in clearObjects {
                // Profile and endpoint meshes can be offset from their pivot.
                let index = object.mesh.index
                let localCenter: SIMD3<Float> = (index.low + index.high) * 0.5
                let center = simd_mul(object.model, SIMD4(localCenter, 1))
                transparent.append((object, simd_dot(forward, center)))
            }
            transparent.sort {
                $0.depth == $1.depth ? $0.object.id < $1.object.id : $0.depth > $1.depth
            }
            colorEncoder.setRenderPipelineState(surfacePipeline)
            colorEncoder.setDepthStencilState(depthRead)
            for layer in transparent { Self.draw(layer.object, on: colorEncoder, fragment: true) }
        }
        if let live {
            colorEncoder.setDepthStencilState(depthRead)
            particles.draw(live, frame: frame, transparentDepth: transparentDepth, fallback: shadowMap, behind: false, on: colorEncoder)
        }
        colorEncoder.endEncoding()
        return targets.color
    }

    func composite(_ texture: MTLTexture, opacity: Float, background: MTLClearColor?, on encoder: MTLRenderCommandEncoder) {
        let clear = background ?? MTLClearColor()
        var backdrop = SIMD4(Float(clear.red), Float(clear.green), Float(clear.blue), Float(clear.alpha))
        var fade = opacity
        encoder.setRenderPipelineState(compositePipeline)
        encoder.setFragmentTexture(texture, index: 0)
        encoder.setFragmentBytes(&backdrop, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
        encoder.setFragmentBytes(&fade, length: MemoryLayout<Float>.stride, index: 1)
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
