import Foundation
import Metal
import OREScene
import simd

/// One live particle in normalised stage coordinates, ready to draw as a soft point sprite.
struct ParticleSample: Equatable {
    var position: SIMD3<Float>
    var size: Float
    /// Premultiplied colour.
    var color: SIMD4<Float>
}

/// A deterministic particle system. Particle slot k of an emitter is reborn every `life` seconds, offset by k * life / count; its
/// launch direction, speed and spawn point come from a hash of (emitter seed, slot, cycle). So the whole field is a pure function of
/// the stage clock: same time, same particles, in snapshots, live frames and after a seek, and nothing is left running when the clock
/// stops.
enum ParticleField {
    static func hash(_ a: UInt32, _ b: UInt32, _ c: UInt32) -> UInt32 {
        var h = a &* 0x9E3779B1 ^ (b &+ 0x7F4A7C15) &* 0x85EBCA6B ^ (c &+ 0x165667B1) &* 0xC2B2AE35
        h ^= h >> 15; h = h &* 0x2C1B3C6D; h ^= h >> 12; h = h &* 0x297A2D39; h ^= h >> 15
        return h
    }

    static func unitRandom(_ seed: UInt32, _ slot: UInt32, _ cycle: UInt32, _ channel: UInt32) -> Float {
        Float(hash(seed &+ channel &* 0x1000193, slot, cycle) >> 8) / Float(1 << 24)
    }

    static func rgb(_ hex: String?, fallback: SIMD3<Float>) -> SIMD3<Float> {
        guard let hex, let normal = StageEmitter.hex(hex), let value = StageMaterial.parseHex(normal) else { return fallback }
        return StageMaterial.rgb(value)
    }

    /// The live particles of `emitter` at stage time `time`. `center` and `radius` are the stage's normalisation (world to unit).
    static func samples(of emitter: StageEmitter, at time: Float, center: SIMD3<Float>, radius: Float) -> [ParticleSample] {
        guard time.isFinite, radius > 0 else { return [] }
        let start = Float(emitter.start ?? 0)
        let life = Float(emitter.life)
        let count = emitter.particleCount
        let spacing = life / Float(count)
        let seed = UInt32(truncatingIfNeeded: emitter.seed ?? 7) &+ 0x51ED27
        let origin = SIMD3<Float>(Float(emitter.pos[0]), Float(emitter.pos[1]), Float(emitter.pos[2]))
        var dir = SIMD3<Float>(0, 1, 0)
        if let d = emitter.dir, d.count == 3 {
            let v = SIMD3<Float>(Float(d[0]), Float(d[1]), Float(d[2]))
            if simd_length(v) > 1e-5 { dir = simd_normalize(v) }
        }
        let helper: SIMD3<Float> = abs(dir.y) < 0.99 ? SIMD3(0, 1, 0) : SIMD3(1, 0, 0)
        let side = simd_normalize(simd_cross(dir, helper)), up = simd_cross(dir, side)
        let spread = Float(emitter.spread ?? 20) * .pi / 180
        let cosSpread = cos(spread)
        let speeds = emitter.speed ?? [1, 2]
        let gravity = Float(emitter.gravity ?? 0), drag = Float(emitter.drag ?? 0)
        let sizes = emitter.size ?? [0.05, 0.02]
        let alphas = emitter.alpha ?? [1, 0]
        let c0 = rgb(emitter.color?.first, fallback: SIMD3(1, 0.8, 0.4))
        let c1 = rgb(emitter.color?.last, fallback: c0)
        let glow = emitter.glow == true
        var out: [ParticleSample] = []
        out.reserveCapacity(count)
        for k in 0..<count {
            let age0 = time - start - Float(k) * spacing
            guard age0 >= 0 else { continue }
            let cycle = (age0 / life).rounded(.down)
            let age = age0 - cycle * life
            let slot = UInt32(k), c = UInt32(truncatingIfNeeded: Int(min(cycle, 1_000_000)))
            let cosT = 1 - unitRandom(seed, slot, c, 1) * (1 - cosSpread)
            let sinT = sqrt(max(0, 1 - cosT * cosT))
            let phi = 2 * Float.pi * unitRandom(seed, slot, c, 2)
            let heading = dir * cosT + (side * cos(phi) + up * sin(phi)) * sinT
            let speed = Float(speeds[0]) + (Float(speeds[1]) - Float(speeds[0])) * unitRandom(seed, slot, c, 3)
            let disc = Float(emitter.radius ?? 0) * sqrt(unitRandom(seed, slot, c, 4))
            let angle = 2 * Float.pi * unitRandom(seed, slot, c, 5)
            let spawn = origin + SIMD3(cos(angle), 0, sin(angle)) * disc
            let travel = drag > 1e-4 ? (1 - exp(-drag * age)) / drag : age
            let world = spawn + heading * speed * travel + SIMD3(0, 0.5 * gravity * age * age, 0)
            let a = age / life
            let size = Float(sizes[0]) + (Float(sizes[1]) - Float(sizes[0])) * a
            let alpha = (Float(alphas[0]) + (Float(alphas[1]) - Float(alphas[0])) * a) * min(1, a / 0.06)
            let colour = c0 + (c1 - c0) * a
            guard world.x.isFinite, world.y.isFinite, world.z.isFinite else { continue }
            out.append(ParticleSample(position: (world - center) / radius, size: size / radius,
                                      color: SIMD4(colour * alpha, glow ? alpha : alpha)))
        }
        return out
    }

    /// Where an emitter's particles reach, for framing: its origin and the apex of a typical particle, each with room for the spray.
    static func framing(of emitter: StageEmitter) -> [(SIMD3<Float>, Float)] {
        let origin = SIMD3<Float>(Float(emitter.pos[0]), Float(emitter.pos[1]), Float(emitter.pos[2]))
        var dir = SIMD3<Float>(0, 1, 0)
        if let d = emitter.dir, d.count == 3 {
            let v = SIMD3<Float>(Float(d[0]), Float(d[1]), Float(d[2]))
            if simd_length(v) > 1e-5 { dir = simd_normalize(v) }
        }
        let life = Float(emitter.life), speed = Float((emitter.speed ?? [1, 2]).reduce(0, +) / 2)
        let t = life * 0.6
        let apex = origin + dir * speed * t + SIMD3(0, 0.5 * Float(emitter.gravity ?? 0) * t * t, 0)
        let lateral = speed * t * sin(Float(emitter.spread ?? 20) * .pi / 180) + Float(emitter.radius ?? 0)
        let room = max(0.05, lateral * 0.7 + Float(emitter.size?.max() ?? 0.05))
        return [(origin, room), (apex, room)]
    }
}

/// The point-sprite pass that draws particles into the studio colour target, depth-tested against the model.
final class StudioParticles {
    private struct Uniforms {
        var viewProjection: float4x4
        var pointScale: Float
        var pad: SIMD3<Float> = .zero
    }
    static let capacity = StageEmitter.maxPerStage * StageEmitter.maxParticles
    private let glowPipeline: MTLRenderPipelineState
    private let smokePipeline: MTLRenderPipelineState
    private var buffers: [MTLBuffer] = []
    private var slot = 0

    init(device: MTLDevice) throws {
        let library = try device.makeLibrary(source: Self.source, options: nil)
        func pipeline(additive: Bool) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = library.makeFunction(name: "studio_particle_vertex")
            d.fragmentFunction = library.makeFunction(name: additive ? "studio_particle_glow" : "studio_particle_smoke")
            d.depthAttachmentPixelFormat = .depth32Float
            let c = d.colorAttachments[0]!
            c.pixelFormat = .bgra8Unorm
            c.isBlendingEnabled = true
            c.sourceRGBBlendFactor = .one
            c.sourceAlphaBlendFactor = .one
            c.destinationRGBBlendFactor = .oneMinusSourceAlpha
            c.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            return try device.makeRenderPipelineState(descriptor: d)
        }
        glowPipeline = try pipeline(additive: true)
        smokePipeline = try pipeline(additive: false)
        for _ in 0..<4 {
            guard let b = device.makeBuffer(length: Self.capacity * MemoryLayout<SIMD4<Float>>.stride * 2, options: .storageModeShared) else {
                throw StageError("no particle buffer")
            }
            buffers.append(b)
        }
    }

    /// Draws `smoke` then `glow` samples over `color`, hidden behind the model by `depth`.
    func encode(smoke: [ParticleSample], glow: [ParticleSample], viewProjection: float4x4, viewportHeight: Int,
                color: MTLTexture, depth: MTLTexture, depthState: MTLDepthStencilState, on commandBuffer: MTLCommandBuffer) {
        let total = smoke.count + glow.count
        guard total > 0 else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = color
        pass.colorAttachments[0].loadAction = .load
        pass.colorAttachments[0].storeAction = .store
        pass.depthAttachment.texture = depth
        pass.depthAttachment.loadAction = .load
        pass.depthAttachment.storeAction = .dontCare
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.label = "Studio particles"
        slot = (slot + 1) % buffers.count
        let buffer = buffers[slot]
        let pointer = buffer.contents().bindMemory(to: SIMD4<Float>.self, capacity: Self.capacity * 2)
        var index = 0
        for sample in smoke + glow {
            guard index < Self.capacity else { break }
            pointer[index * 2] = SIMD4(sample.position, sample.size)
            pointer[index * 2 + 1] = sample.color
            index += 1
        }
        var uniforms = Uniforms(viewProjection: viewProjection, pointScale: Float(viewportHeight) / (2 * tan(StageFraming.fov / 2)))
        encoder.setDepthStencilState(depthState)
        encoder.setVertexBuffer(buffer, offset: 0, index: 0)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        let smokeCount = min(smoke.count, Self.capacity)
        if smokeCount > 0 {
            encoder.setRenderPipelineState(smokePipeline)
            encoder.drawPrimitives(type: .point, vertexStart: 0, vertexCount: smokeCount)
        }
        if index > smokeCount {
            encoder.setRenderPipelineState(glowPipeline)
            encoder.drawPrimitives(type: .point, vertexStart: smokeCount, vertexCount: index - smokeCount)
        }
        encoder.endEncoding()
    }

    static let source = """
    #include <metal_stdlib>
    using namespace metal;
    struct Uniforms { float4x4 viewProjection; float pointScale; float3 pad; };
    struct PointOut { float4 position [[position]]; float size [[point_size]]; float4 color; };
    vertex PointOut studio_particle_vertex(uint vid [[vertex_id]], constant float4 *data [[buffer(0)]],
                                           constant Uniforms &u [[buffer(1)]]) {
        float4 a = data[vid * 2], c = data[vid * 2 + 1];
        PointOut o;
        o.position = u.viewProjection * float4(a.xyz, 1);
        o.size = clamp(a.w * u.pointScale / max(o.position.w, 0.01), 1.0, 160.0);
        o.color = c;
        return o;
    }
    fragment float4 studio_particle_smoke(PointOut in [[stage_in]], float2 pc [[point_coord]]) {
        float d = length(pc - 0.5) * 2.0;
        float a = smoothstep(1.0, 0.15, d);
        return in.color * a;
    }
    fragment float4 studio_particle_glow(PointOut in [[stage_in]], float2 pc [[point_coord]]) {
        float d = length(pc - 0.5) * 2.0;
        float halo = pow(max(0.0, 1.0 - d), 2.2);
        float core = smoothstep(0.35, 0.0, d);
        float3 hot = mix(in.color.rgb, float3(in.color.a), core * 0.6);
        float k = min(1.0, halo + core);
        // Colour brighter than its coverage: on a dark backdrop it adds light, on paper it still reads as a hot orange dot.
        return float4(hot * k * 1.25, in.color.a * k);
    }
    """
}
