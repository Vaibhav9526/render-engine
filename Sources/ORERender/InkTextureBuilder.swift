import AppKit
import CoreText
import Metal
import simd

struct InkMap {
    let texture: MTLTexture
    let rect: SIMD4<Float>
}

private struct InkSegment {
    var a: InkPoint
    var b: InkPoint
    var start: Float
    var end: Float
    var widthA: Float
    var widthB: Float
}

private struct InkMapUniforms {
    var origin: InkPoint
    var size: InkPoint
    var scale: Float
    var pad: Float = 0
}

struct InkTextureBuilder {
    let device: MTLDevice
    let pipeline: MTLRenderPipelineState
    let dashPipeline: MTLRenderPipelineState
    let nearestDepth: MTLDepthStencilState
    let canvas: InkPoint
    let scale: Float

    func stroke(_ stroke: StrokePath, dashed: Bool = false, on buffer: MTLCommandBuffer) throws -> InkMap? {
        let b = stroke.bounds
        let lo = simd_max(b.lo - 2, .zero)
        let hi = simd_min(b.hi + 2, canvas)
        let size = hi - lo
        guard size.x > 0, size.y > 0 else { return nil }
        let packed = (1..<stroke.points.count).map { i in
            InkSegment(a: stroke.points[i - 1], b: stroke.points[i], start: stroke.along[i - 1], end: stroke.along[i],
                       widthA: stroke.halfWidths[i - 1], widthB: stroke.halfWidths[i])
        }
        let width = Int(ceil(size.x * scale)), height = Int(ceil(size.y * scale))
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rg16Float, width: width,
                                                             height: height, mipmapped: false)
        desc.usage = [.renderTarget, .shaderRead]
        desc.storageMode = .private
        guard let tex = device.makeTexture(descriptor: desc),
              let segments = device.makeBuffer(bytes: packed, length: packed.count * MemoryLayout<InkSegment>.stride,
                                                options: .storageModeShared) else {
            throw InkError("Could not allocate ink time map")
        }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = tex
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 1, green: dashed ? 6 : 1, blue: 0, alpha: 0)
        if dashed {
            let depth = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float, width: width,
                                                                height: height, mipmapped: false)
            depth.usage = .renderTarget
            depth.storageMode = .private
            guard let distance = device.makeTexture(descriptor: depth) else { throw InkError("Could not allocate dash depth") }
            pass.depthAttachment.texture = distance
            pass.depthAttachment.loadAction = .clear
            pass.depthAttachment.clearDepth = 1
            pass.depthAttachment.storeAction = .dontCare
        }
        guard let enc = buffer.makeRenderCommandEncoder(descriptor: pass) else { throw InkError("Could not build ink time map") }
        var u = InkMapUniforms(origin: lo, size: InkPoint(Float(width), Float(height)), scale: scale)
        enc.setRenderPipelineState(dashed ? dashPipeline : pipeline)
        if dashed { enc.setDepthStencilState(nearestDepth) }
        enc.setVertexBytes(&u, length: MemoryLayout<InkMapUniforms>.stride, index: 0)
        enc.setFragmentBytes(&u, length: MemoryLayout<InkMapUniforms>.stride, index: 0)
        enc.setVertexBuffer(segments, offset: 0, index: 1)
        enc.setFragmentBuffer(segments, offset: 0, index: 1)
        enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: packed.count)
        enc.endEncoding()
        return InkMap(texture: tex, rect: SIMD4(lo.x, lo.y, Float(width) / scale, Float(height) / scale))
    }

    func text(_ text: String, at point: InkPoint, font: String, size: CGFloat, maxWidth: Float, glyphwise: Bool = false) throws -> InkMap? {
        guard !text.isEmpty, maxWidth >= 8 else { return nil }
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName(font as CFString, size, nil)
        ]
        var line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
        if CTLineGetTypographicBounds(line, nil, nil, nil) > Double(maxWidth) {
            let ellipsis = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: attrs))
            guard let truncated = CTLineCreateTruncatedLine(line, Double(maxWidth), .end, ellipsis) else { return nil }
            line = truncated
        }
        var ascent: CGFloat = 0, descent: CGFloat = 0
        let width = Int(ceil((CTLineGetTypographicBounds(line, &ascent, &descent, nil) + 4) * Double(scale)))
        let height = Int(ceil((ascent + descent + 4) * CGFloat(scale)))
        guard width > 0, height > 0 else { return nil }
        var coverage = [UInt8](repeating: 0, count: width * height)
        let didDraw = coverage.withUnsafeMutableBytes { raw -> Bool in
            guard let context = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return false }
            context.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
            context.textPosition = CGPoint(x: 2, y: 2 + descent)
            CTLineDraw(line, context)
            return true
        }
        guard didDraw else { throw InkError("Could not rasterize CoreText") }
        var pixels = [Float16](repeating: 0, count: coverage.count * 2)
        // Reveal coordinate per pixel column: plain x, or (glyphwise) the letter index plus the position inside the letter.
        let column: [Float] = glyphwise ? Self.glyphColumns(line, text: text, width: width, scale: scale)
                                        : (0..<width).map { Float($0) / Float(width) }
        for i in coverage.indices {
            pixels[2 * i] = Float16(column[i % width])
            pixels[2 * i + 1] = Float16(1 - Float(coverage[i]) / 255)
        }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rg16Float, width: width,
                                                                   height: height, mipmapped: false)
        descriptor.usage = .shaderRead
        guard let texture = device.makeTexture(descriptor: descriptor) else { throw InkError("Could not allocate text map") }
        texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0,
                        withBytes: pixels, bytesPerRow: width * 4)
        return InkMap(texture: texture, rect: SIMD4(point.x, point.y, Float(width) / scale, Float(height) / scale))
    }

    /// Maps each pixel column of a text line to glyph progress in 0...1: letter k of N covers (k/N ... (k+1)/N), linear in x inside it.
    /// Letter edges come from CoreText caret offsets at grapheme boundaries, so ligatures, accents and non-Latin scripts get one
    /// unit per visible character. When the offsets are not monotonic (right to left or mixed direction text) the map falls back to a
    /// plain left to right sweep over the line's ink.
    static func glyphColumns(_ line: CTLine, text: String, width: Int, scale: Float) -> [Float] {
        let plain = (0..<width).map { Float($0) / Float(width) }
        let range = CTLineGetStringRange(line)
        let shown = range.location + range.length
        var offsets: [Float] = []
        var utf16 = 0
        for character in text {
            offsets.append(utf16 < shown ? Float(CTLineGetOffsetForStringIndex(line, utf16, nil)) : Float.nan)
            utf16 += String(character).utf16.count
        }
        let total = Float(CTLineGetTypographicBounds(line, nil, nil, nil))
        guard offsets.count > 0 else { return plain }
        // Characters cut off by the ellipsis share the last cell: their start is the line end.
        offsets = offsets.map { $0.isNaN ? total : $0 }
        var edges = offsets.map { 2 + $0 }          // text is drawn 2 points in from the left of the map
        edges.append(2 + total)
        for i in 1..<edges.count where edges[i] < edges[i - 1] - 0.01 { return plain }
        guard edges.last! > edges.first! else { return plain }
        let n = Float(edges.count - 1)
        var result = [Float](repeating: 0, count: width)
        var k = 0
        for x in 0..<width {
            let point = (Float(x) + 0.5) / scale
            if point <= edges[0] { result[x] = 0; continue }
            while k < edges.count - 2, point >= edges[k + 1] { k += 1 }
            if point >= edges[edges.count - 1] { result[x] = 1; continue }
            let span = max(edges[k + 1] - edges[k], 1e-4)
            result[x] = (Float(k) + min(1, max(0, (point - edges[k]) / span))) / n
        }
        return result
    }
}
