import Metal
import Foundation

package enum StudioProbeLayout {
    package static let radianceSize = 128
    package static let irradianceSize = 16
    package static let radianceLevels = 7

    package static func extent(level: Int) -> Int { radianceSize >> level }
    package static func roughness(level: Int) -> Float { Float(level) / Float(radianceLevels - 1) }
}

final class StudioRoomLighting {
    private let device: MTLDevice
    private let radiancePipeline: MTLComputePipelineState
    private let diffusePipeline: MTLComputePipelineState
    private(set) var radiance: MTLTexture?
    private(set) var irradiance: MTLTexture?

    init(device: MTLDevice, library: MTLLibrary) throws {
        self.device = device
        guard let radiance = library.makeFunction(name: "studio_bake_radiance"),
              let diffuse = library.makeFunction(name: "studio_bake_irradiance") else {
            throw EngineError("missing studio room probe kernels")
        }
        radiancePipeline = try device.makeComputePipelineState(function: radiance)
        diffusePipeline = try device.makeComputePipelineState(function: diffuse)
    }

    func prepare(on queue: MTLCommandQueue) throws {
        guard radiance == nil else { return }
        guard let radianceCube = cube(size: StudioProbeLayout.radianceSize, levels: StudioProbeLayout.radianceLevels),
              let irradianceCube = cube(size: StudioProbeLayout.irradianceSize, levels: 1),
              let buffer = queue.makeCommandBuffer(),
              let encoder = buffer.makeComputeCommandEncoder() else {
            throw EngineError("no studio room probe resources")
        }
        buffer.label = "Bake studio room probes"
        encoder.setComputePipelineState(radiancePipeline)
        for level in 0..<StudioProbeLayout.radianceLevels {
            guard let view = faces(radianceCube, level: level) else {
                encoder.endEncoding()
                throw EngineError("no studio radiance face view")
            }
            var roughness = StudioProbeLayout.roughness(level: level)
            encoder.setBytes(&roughness, length: MemoryLayout<Float>.stride, index: 0)
            dispatch(encoder, texture: view, extent: StudioProbeLayout.extent(level: level), pipeline: radiancePipeline)
        }
        guard let diffuseFaces = faces(irradianceCube, level: 0) else {
            encoder.endEncoding()
            throw EngineError("no studio irradiance face view")
        }
        encoder.setComputePipelineState(diffusePipeline)
        dispatch(encoder, texture: diffuseFaces, extent: StudioProbeLayout.irradianceSize, pipeline: diffusePipeline)
        encoder.endEncoding()
        buffer.commit()
        buffer.waitUntilCompleted()
        if let error = buffer.error { throw error }
        guard buffer.status == .completed else { throw EngineError("studio room probe baking did not finish") }
        radiance = radianceCube
        irradiance = irradianceCube
    }

    private func cube(size: Int, levels: Int) -> MTLTexture? {
        let d = MTLTextureDescriptor.textureCubeDescriptor(pixelFormat: .rgba16Float, size: size, mipmapped: levels > 1)
        d.mipmapLevelCount = levels
        d.storageMode = .private
        d.usage = [.shaderRead, .shaderWrite, .pixelFormatView]
        return device.makeTexture(descriptor: d)
    }

    private func faces(_ cube: MTLTexture, level: Int) -> MTLTexture? {
        cube.makeTextureView(pixelFormat: .rgba16Float, textureType: .type2DArray,
                             levels: level..<(level + 1), slices: 0..<6)
    }

    private func dispatch(_ encoder: MTLComputeCommandEncoder, texture: MTLTexture, extent: Int,
                          pipeline: MTLComputePipelineState) {
        let width = pipeline.threadExecutionWidth
        let height = min(8, pipeline.maxTotalThreadsPerThreadgroup / width)
        encoder.setTexture(texture, index: 0)
        encoder.dispatchThreads(MTLSize(width: extent, height: extent, depth: 6),
                                threadsPerThreadgroup: MTLSize(width: width, height: height, depth: 1))
    }
}
