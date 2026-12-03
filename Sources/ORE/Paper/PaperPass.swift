import Metal

private struct PaperInkUniforms {
    var origin: Point
    var effect: UInt32
    var modulation: UInt32 = 0
}

private struct PaperShapeUniforms {
    var base: SIMD4<Float>
    var accent: SIMD4<Float>
    var size: Point
    var radius: Float
    var elapsed: Float
    var kind: UInt32
    var board: UInt32
    var wash: UInt32
    var header: Float
}

struct PaperPass {
    private let shapePipeline: MTLRenderPipelineState
    private let inkPipeline: MTLRenderPipelineState
    private let multiplyPipeline: MTLRenderPipelineState
    private let uncoveredPipeline: MTLRenderPipelineState
    static let shapePadding: Float = 4

    init(device: MTLDevice, library: MTLLibrary) throws {
        func pipeline(_ fragment: String, source: MTLBlendFactor = .one,
                      destination: MTLBlendFactor = .oneMinusSourceAlpha,
                      preserveAlpha: Bool = false) throws -> MTLRenderPipelineState {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "comp_vertex")
            descriptor.fragmentFunction = library.makeFunction(name: fragment)
            descriptor.depthAttachmentPixelFormat = .depth32Float
            let color = descriptor.colorAttachments[0]!
            color.pixelFormat = .bgra8Unorm
            color.isBlendingEnabled = true
            color.sourceRGBBlendFactor = source
            color.destinationRGBBlendFactor = destination
            color.sourceAlphaBlendFactor = .one
            color.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            if preserveAlpha { color.writeMask = [.red, .green, .blue] }
            return try device.makeRenderPipelineState(descriptor: descriptor)
        }

        shapePipeline = try pipeline("paper_shape")
        inkPipeline = try pipeline("paper_ink")
        multiplyPipeline = try pipeline("paper_ink", source: .zero, destination: .sourceColor, preserveAlpha: true)
        uncoveredPipeline = try pipeline("paper_ink", source: .oneMinusDestinationAlpha, destination: .one)
    }

    func draw(_ shape: PaperShape, elapsed: Float, scale: Float, quad: inout CompUniforms,
              encoder: MTLRenderCommandEncoder) {
        var style = PaperShapeUniforms(base: shape.base.simd, accent: shape.accent.simd,
                                      size: Point(shape.rect.z, shape.rect.w), radius: shape.radius, elapsed: elapsed,
                                      kind: shape.kind.rawValue, board: shape.board.shaderValue,
                                      wash: shape.wash ? 1 : 0,
                                      header: shape.title.isEmpty ? 0 : PaperShape.headerHeight)
        quad.soft = 1 / scale
        encoder.setRenderPipelineState(shapePipeline)
        encoder.setVertexBytes(&quad, length: MemoryLayout<CompUniforms>.stride, index: 0)
        encoder.setFragmentBytes(&quad, length: MemoryLayout<CompUniforms>.stride, index: 0)
        encoder.setFragmentBytes(&style, length: MemoryLayout<PaperShapeUniforms>.stride, index: 1)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
    }

    func draw(_ ink: PaperInk, origin: Point, texture: MTLTexture, quad: inout CompUniforms,
              encoder: MTLRenderCommandEncoder) {
        var style = PaperInkUniforms(origin: origin, effect: ink == .grain ? 1 : 2)
        encoder.setVertexBytes(&quad, length: MemoryLayout<CompUniforms>.stride, index: 0)
        encoder.setFragmentBytes(&quad, length: MemoryLayout<CompUniforms>.stride, index: 0)
        encoder.setFragmentTexture(texture, index: 0)

        if ink == .multiplySwipe {
            // Multiply on the covered destination first, while preserving its alpha for the second pass.
            // Add source color over any uncovered fraction so transparent overlay targets retain the ink.
            style.modulation = 1
            encoder.setRenderPipelineState(multiplyPipeline)
            encoder.setFragmentBytes(&style, length: MemoryLayout<PaperInkUniforms>.stride, index: 1)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            style.modulation = 0
        }
        encoder.setRenderPipelineState(ink == .multiplySwipe ? uncoveredPipeline : inkPipeline)
        encoder.setFragmentBytes(&style, length: MemoryLayout<PaperInkUniforms>.stride, index: 1)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
    }
}
