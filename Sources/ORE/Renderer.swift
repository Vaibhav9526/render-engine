import Foundation
import Metal
import CoreText
import CoreGraphics
import simd

struct SegGPU { var a: Point; var b: Point; var ta: Float; var tb: Float; var wa: Float; var wb: Float }
struct MapUniforms { var origin: Point; var mapSize: Point; var pxPerPt: Float; var pad: Float = 0 }
struct CompUniforms {
    var rect: SIMD4<Float>
    var viewSize: Point
    var pad0: Point = .zero
    var color: SIMD4<Float>
    var progress: Float
    var soft: Float
    var pad1: Point = .zero
}
struct CursorUniforms { var pos: Point; var viewSize: Point; var color: SIMD4<Float>; var alpha: Float; var scale: Float; var pad: Point = .zero }
struct MeshUniforms { var mvp: float4x4; var model: float4x4; var color: SIMD4<Float>; var light: SIMD4<Float>; var eye: SIMD4<Float> }

/// Everything geometric that can be known before audio starts: stroke paths and natural pen times.
public struct CompiledScene {
    public let scene: Scene
    let paths: [[StrokePath?]]
    let stageTracks: [StageMarkIndex: [StageMark]]
    public let naturals: [[Double]]
    /// Where the guiding cursor should land for each mark (nil: no stop, e.g. unparseable mark).
    public let centers: [[Point?]]

    public init(_ scene: Scene) {
        var paths: [[StrokePath?]] = []
        var naturals: [[Double]] = []
        var centers: [[Point?]] = []
        var counter = 0
        for beat in scene.beats {
            var rowPaths: [StrokePath?] = []
            var rowNat: [Double] = []
            var rowCenters: [Point?] = []
            for mark in beat.marks {
                counter += 1
                switch mark.do {
                case "text":
                    rowPaths.append(nil)
                    let size = Float(mark.size ?? 28)
                    rowCenters.append(mark.at.flatMap(Geometry.point).map { $0 + Point(Float(mark.text?.count ?? 1) * size * 0.25, size * 0.6) })
                    rowNat.append(min(max(0.25 + Double(mark.text?.count ?? 1) * 0.045, 0.4), 2.0))
                case "stage3d":
                    rowPaths.append(nil)
                    rowNat.append(0.8)
                    rowCenters.append(mark.rect.flatMap { $0.count == 4 ? Point(Float($0[0] + $0[2] / 2), Float($0[1] + $0[3] / 2)) : nil })
                default:
                    if let action = StageAction(rawValue: mark.do) {
                        rowPaths.append(nil)
                        rowCenters.append(nil)
                        rowNat.append(action.naturalDuration(mark))
                        continue
                    }
                    let path = Geometry.stroke(for: mark, index: counter)
                    rowPaths.append(path)
                    rowCenters.append(path.map { ($0.bounds.lo + $0.bounds.hi) / 2 })
                    rowNat.append(path.map { naturalPenDuration(length: $0.length) } ?? 0.3)
                }
            }
            paths.append(rowPaths)
            naturals.append(rowNat)
            centers.append(rowCenters)
        }
        self.scene = scene
        self.paths = paths
        self.stageTracks = StageMark.tracks(in: scene)
        self.naturals = naturals
        self.centers = centers
    }

    public func makeTimeline(pacing: PacingConfig = PacingConfig()) -> Timeline {
        Timeline(scene: scene, naturalDurations: naturals, centers: centers, pacing: pacing)
    }
}

private struct StageStyle {
    var rect: SIMD4<Float>
    var meshes: [(index: Int, mesh: GPUMesh)]
    var animation: StageAnimation
    var labels: [StageMarkIndex: StageLabelTexture]
}

private enum Prepared {
    case map(texture: MTLTexture, rect: SIMD4<Float>, color: RGBA)
    case stage(StageStyle)
}

public final class Renderer {
    public let device: MTLDevice
    public let queue: MTLCommandQueue
    public let timeline: Timeline
    /// Shift applied to every scene coordinate, in points (used to centre a fixed canvas on a screen).
    public var offset = SIMD2<Float>(0, 0)

    private let compiled: CompiledScene
    private let mapPipeline: MTLRenderPipelineState
    private let compPipeline: MTLRenderPipelineState
    private let meshPipeline: MTLRenderPipelineState
    private let cursorPipeline: MTLRenderPipelineState
    private let stageLabels: StageLabelPass
    private let depthOn: MTLDepthStencilState
    private let depthOff: MTLDepthStencilState
    private var prepared: [[Prepared?]] = []
    private var preparedScale: Float = 0
    private var meshes: [String: GPUMesh] = [:]
    private var depthTexture: MTLTexture?

    public init(device: MTLDevice, compiled: CompiledScene, timeline: Timeline) throws {
        self.device = device
        self.compiled = compiled
        self.timeline = timeline
        guard let q = device.makeCommandQueue() else { throw EngineError("no command queue") }
        queue = q
        let lib = try device.makeLibrary(source: Shaders.source + "\n" + StageLabelPass.shader, options: nil)

        func pipeline(_ vs: String, _ fs: String, color: MTLPixelFormat, depth: Bool, blend: Bool, minBlend: Bool = false) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = lib.makeFunction(name: vs)
            d.fragmentFunction = lib.makeFunction(name: fs)
            d.colorAttachments[0].pixelFormat = color
            if depth { d.depthAttachmentPixelFormat = .depth32Float }
            if minBlend {
                let c = d.colorAttachments[0]!
                c.isBlendingEnabled = true
                c.rgbBlendOperation = .min
                c.alphaBlendOperation = .min
                c.sourceRGBBlendFactor = .one; c.destinationRGBBlendFactor = .one
                c.sourceAlphaBlendFactor = .one; c.destinationAlphaBlendFactor = .one
            } else if blend {
                let c = d.colorAttachments[0]!
                c.isBlendingEnabled = true
                c.rgbBlendOperation = .add; c.alphaBlendOperation = .add
                c.sourceRGBBlendFactor = .one; c.sourceAlphaBlendFactor = .one
                c.destinationRGBBlendFactor = .oneMinusSourceAlpha; c.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            }
            return try device.makeRenderPipelineState(descriptor: d)
        }
        mapPipeline = try pipeline("map_vertex", "map_fragment", color: .rg16Float, depth: false, blend: false, minBlend: true)
        compPipeline = try pipeline("comp_vertex", "comp_fragment", color: .bgra8Unorm, depth: true, blend: true)
        meshPipeline = try pipeline("v3", "f3", color: .bgra8Unorm, depth: true, blend: true)
        cursorPipeline = try pipeline("cursor_vertex", "cursor_fragment", color: .bgra8Unorm, depth: true, blend: true)
        stageLabels = StageLabelPass(pipeline: try pipeline("comp_vertex", "stage_leader", color: .bgra8Unorm,
                                                          depth: true, blend: true), textPipeline: compPipeline)

        let on = MTLDepthStencilDescriptor()
        on.depthCompareFunction = .less
        on.isDepthWriteEnabled = true
        let off = MTLDepthStencilDescriptor()
        off.depthCompareFunction = .always
        off.isDepthWriteEnabled = false
        depthOn = device.makeDepthStencilState(descriptor: on)!
        depthOff = device.makeDepthStencilState(descriptor: off)!
    }

    // MARK: Preparation (everything heavy happens here, ahead of the first frame)

    public func prepare(scale: Float) throws {
        guard scale != preparedScale else { return }
        preparedScale = scale
        prepared = []
        guard let cb = queue.makeCommandBuffer() else { throw EngineError("no command buffer") }
        for (i, beat) in compiled.scene.beats.enumerated() {
            var row: [Prepared?] = []
            for (k, mark) in beat.marks.enumerated() {
                let color = RGBA(hex: mark.color, fallback: mark.do == "highlight" ? RGBA(r: 1, g: 0.86, b: 0.25, a: 0.5) : .ink)
                switch mark.do {
                case "text":
                    row.append(makeTextMap(mark, color: color, scale: scale))
                case "stage3d":
                    let events = compiled.stageTracks[StageMarkIndex(beat: i, mark: k)] ?? []
                    row.append(makeStage(mark, events: events, scale: scale))
                default:
                    if let path = compiled.paths[i][k], let tex = buildMap(path, scale: scale, commandBuffer: cb) {
                        let b = path.bounds
                        let lo = b.lo - 2
                        let size = (b.hi + 2) - lo
                        var c = color
                        if let a = mark.alpha { c.a = Float(a) }
                        row.append(.map(texture: tex, rect: SIMD4(lo.x, lo.y, size.x, size.y), color: c))
                    } else {
                        row.append(nil)
                    }
                }
            }
            prepared.append(row)
        }
        cb.commit()
        cb.waitUntilCompleted()
    }

    private func buildMap(_ path: StrokePath, scale: Float, commandBuffer: MTLCommandBuffer) -> MTLTexture? {
        let b = path.bounds
        let origin = b.lo - 2
        let extent = (b.hi + 2) - origin
        let w = min(Int((extent.x * scale).rounded(.up)), 8192), h = min(Int((extent.y * scale).rounded(.up)), 8192)
        guard w > 0, h > 0 else { return nil }
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rg16Float, width: w, height: h, mipmapped: false)
        desc.usage = [.renderTarget, .shaderRead]
        desc.storageMode = .private
        guard let tex = device.makeTexture(descriptor: desc) else { return nil }

        var segs: [SegGPU] = []
        for i in 1..<path.points.count {
            segs.append(SegGPU(a: path.points[i - 1], b: path.points[i], ta: path.along[i - 1], tb: path.along[i],
                               wa: path.halfWidths[i - 1], wb: path.halfWidths[i]))
        }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = tex
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 1, green: 1, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        guard let enc = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        var u = MapUniforms(origin: origin, mapSize: Point(Float(w), Float(h)), pxPerPt: scale)
        enc.setRenderPipelineState(mapPipeline)
        enc.setVertexBytes(&u, length: MemoryLayout<MapUniforms>.stride, index: 0)
        enc.setFragmentBytes(&u, length: MemoryLayout<MapUniforms>.stride, index: 0)
        segs.withUnsafeBytes {
            enc.setVertexBytes($0.baseAddress!, length: $0.count, index: 1)
            enc.setFragmentBytes($0.baseAddress!, length: $0.count, index: 1)
        }
        enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: segs.count)
        enc.endEncoding()
        return tex
    }

    /// Text is rasterised with CoreText; its reveal time is left-to-right, like handwriting.
    private func makeTextMap(_ mark: Mark, color: RGBA, scale: Float, origin: Point? = nil,
                             maxWidth: Double? = nil) -> Prepared? {
        guard let text = mark.text, let at = origin ?? mark.at.flatMap(Geometry.point) else { return nil }
        let size = CGFloat(mark.size ?? (origin == nil ? 28 : 18))
        guard size > 0, size.isFinite else { return nil }
        let font = CTFontCreateWithName((mark.font ?? "Noteworthy-Bold") as CFString, size, nil)
        // CoreText's own keys keep the renderer free of an AppKit dependency.
        let attrs: [NSAttributedString.Key: Any] = [NSAttributedString.Key(kCTFontAttributeName as String): font]
        var line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
        if let maxWidth, CTLineGetTypographicBounds(line, nil, nil, nil) > maxWidth {
            let ellipsis = CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: attrs))
            guard let truncated = CTLineCreateTruncatedLine(line, maxWidth, .end, ellipsis) else { return nil }
            line = truncated
        }
        var ascent: CGFloat = 0, descent: CGFloat = 0, leading: CGFloat = 0
        let width = CTLineGetTypographicBounds(line, &ascent, &descent, &leading)
        let ptW = Float(ceil(width)) + 8, ptH = Float(ceil(ascent + descent)) + 8
        let pxW = Int((ptW * scale).rounded(.up)), pxH = Int((ptH * scale).rounded(.up))
        guard pxW > 0, pxH > 0 else { return nil }

        var coverage = [UInt8](repeating: 0, count: pxW * pxH)
        coverage.withUnsafeMutableBytes { raw in
            guard let ctx = CGContext(data: raw.baseAddress, width: pxW, height: pxH, bitsPerComponent: 8, bytesPerRow: pxW,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return }
            ctx.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
            ctx.textPosition = CGPoint(x: 4, y: 4 + descent)
            CTLineDraw(line, ctx)
        }
        // Bitmap memory is already top-down; pack RG half floats (r = left-to-right reveal time, g = 1 - coverage).
        var texels = [Float16](repeating: 0, count: pxW * pxH * 2)
        for y in 0..<pxH {
            let src = y * pxW
            for x in 0..<pxW {
                let cov = Float(coverage[src + x]) / 255
                let i = (y * pxW + x) * 2
                texels[i] = Float16(Float(x) / Float(pxW - 1))
                texels[i + 1] = Float16(1 - cov)
            }
        }
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rg16Float, width: pxW, height: pxH, mipmapped: false)
        desc.usage = .shaderRead
        guard let tex = device.makeTexture(descriptor: desc) else { return nil }
        tex.replace(region: MTLRegionMake2D(0, 0, pxW, pxH), mipmapLevel: 0, withBytes: texels, bytesPerRow: pxW * 4)
        // `at` is the text's top-left in scene points.
        return .map(texture: tex, rect: SIMD4(at.x - 4, at.y - 4, ptW, ptH), color: color)
    }

    private func mesh(_ kind: String) -> GPUMesh? {
        if let m = meshes[kind] { return m }
        guard let m = GPUMesh(MeshFactory.make(kind), device: device) else { return nil }
        meshes[kind] = m
        return m
    }

    private func makeStage(_ mark: Mark, events: [StageMark], scale: Float) -> Prepared? {
        guard let r = mark.rect, r.count == 4, r.allSatisfy({ Float($0).isFinite }),
              r[2] > 0, r[3] > 0 else { return nil }
        let parts = mark.parts ?? []
        let meshes: [(Int, GPUMesh)] = parts.enumerated().compactMap { index, part in
            guard part.kind != "group", let mesh = mesh(part.kind) else { return nil }
            return (index, mesh)
        }
        var labels: [StageMarkIndex: StageLabelTexture] = [:]
        let labelWidth = r[2] * 0.38 - 8
        if labelWidth > 0 {
            for event in events where event.action == .label3d {
                var label = event.mark
                guard let text = label.text, !text.isEmpty else { continue }
                label.size = min(72, max(6, label.size ?? 18))
                let color = RGBA(hex: label.color)
                if case let .map(texture, rect, tint)? = makeTextMap(label, color: color, scale: scale,
                                                                    origin: .zero, maxWidth: labelWidth) {
                    labels[event.index] = StageLabelTexture(texture: texture, size: Point(rect.z, rect.w), color: tint)
                }
            }
        }
        let animation = StageAnimation(parts: parts, camera: mark.camera ?? Camera3D(), events: events)
        return .stage(StageStyle(rect: SIMD4(Float(r[0]), Float(r[1]), Float(r[2]), Float(r[3])),
                                 meshes: meshes, animation: animation, labels: labels))
    }

    // MARK: Frame

    private func ensureDepth(width: Int, height: Int) -> MTLTexture? {
        if let d = depthTexture, d.width == width, d.height == height { return d }
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float, width: width, height: height, mipmapped: false)
        desc.usage = .renderTarget
        desc.storageMode = .private
        depthTexture = device.makeTexture(descriptor: desc)
        return depthTexture
    }

    /// Encode one frame at session time `time`. The caller presents and commits the returned buffer.
    public func encodeFrame(target: MTLTexture, viewSize: Point, scale: Float, time: Double,
                            clear: MTLClearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)) -> MTLCommandBuffer? {
        guard let cb = queue.makeCommandBuffer(), let depth = ensureDepth(width: target.width, height: target.height) else { return nil }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = clear
        pass.colorAttachments[0].storeAction = .store
        pass.depthAttachment.texture = depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.clearDepth = 1
        pass.depthAttachment.storeAction = .dontCare
        guard let enc = cb.makeRenderCommandEncoder(descriptor: pass) else { return nil }

        for i in prepared.indices {
            for k in prepared[i].indices {
                guard let item = prepared[i][k], let p = timeline.progress(beat: i, mark: k, at: time),
                      timeline.plans[i][k].start <= time else { continue }
                switch item {
                case .map(let tex, let rect, let color):
                    enc.setDepthStencilState(depthOff)
                    enc.setRenderPipelineState(compPipeline)
                    var u = CompUniforms(rect: SIMD4(rect.x + offset.x, rect.y + offset.y, rect.z, rect.w), viewSize: viewSize,
                                         color: color.simd, progress: Float(p), soft: 0.004)
                    enc.setVertexBytes(&u, length: MemoryLayout<CompUniforms>.stride, index: 0)
                    enc.setFragmentBytes(&u, length: MemoryLayout<CompUniforms>.stride, index: 0)
                    enc.setFragmentTexture(tex, index: 0)
                    enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
                case .stage(let stage):
                    drawStage(stage, enc: enc, scale: scale, stageStart: timeline.plans[i][k].start,
                              time: time, target: target, viewSize: viewSize)
                }
            }
        }
        drawCursor(enc: enc, viewSize: viewSize, time: time)
        enc.endEncoding()
        return cb
    }

    /// Where the pen tip is for a cursor state: on the arc while flying, at the stroke head while inking.
    private func cursorPosition(_ c: CursorState) -> Point {
        switch c.phase {
        case .flying(let u):
            let e = Float(u * u * u * (u * (u * 6 - 15) + 10))
            let a = c.leg.from, b = c.leg.to
            let d = b - a
            let normal = simd_length(d) > 1e-3 ? Point(-d.y, d.x) / simd_length(d) : Point(0, 0)
            let ctrl = (a + b) / 2 + normal * simd_length(d) * 0.18
            let w0 = (1 - e) * (1 - e), w1 = 2 * (1 - e) * e, w2 = e * e
            return a * w0 + ctrl * w1 + b * w2
        case .drawing(let p):
            if let path = compiled.paths[c.beat][c.mark] {
                let f = Float(p)
                let idx = path.along.firstIndex(where: { $0 >= f }) ?? (path.points.count - 1)
                return path.points[idx]
            }
            // Text has no centreline: the pen sweeps left to right along the baseline.
            if c.beat < prepared.count, c.mark < prepared[c.beat].count, case .map(_, let r, _)? = prepared[c.beat][c.mark] {
                return Point(r.x + Float(p) * r.z, r.y + r.w * 0.65)
            }
            return c.leg.to
        case .resting:
            return c.leg.to
        }
    }

    private func drawCursor(enc: MTLRenderCommandEncoder, viewSize: Point, time: Double) {
        guard let c = timeline.cursorState(at: time), c.alpha > 0.001 else { return }
        let p = cursorPosition(c) + offset
        var u = CursorUniforms(pos: p, viewSize: viewSize, color: SIMD4(0.10, 0.10, 0.12, 1), alpha: c.alpha, scale: 1)
        enc.setDepthStencilState(depthOff)
        enc.setRenderPipelineState(cursorPipeline)
        enc.setVertexBytes(&u, length: MemoryLayout<CursorUniforms>.stride, index: 0)
        enc.setFragmentBytes(&u, length: MemoryLayout<CursorUniforms>.stride, index: 0)
        enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
    }

    private func drawStage(_ s: StageStyle, enc: MTLRenderCommandEncoder, scale: Float, stageStart: Double,
                           time: Double, target: MTLTexture, viewSize: Point) {
        let x = Int(((s.rect.x + offset.x) * scale).rounded()), y = Int(((s.rect.y + offset.y) * scale).rounded())
        let w = Int((s.rect.z * scale).rounded()), h = Int((s.rect.w * scale).rounded())
        let cx = max(x, 0), cy = max(y, 0)
        let cw = min(w - (cx - x), target.width - cx), ch = min(h - (cy - y), target.height - cy)
        guard cw > 0, ch > 0 else { return }
        enc.setViewport(MTLViewport(originX: Double(x), originY: Double(y), width: Double(w), height: Double(h), znear: 0, zfar: 1))
        enc.setScissorRect(MTLScissorRect(x: cx, y: cy, width: cw, height: ch))
        enc.setRenderPipelineState(meshPipeline)
        enc.setDepthStencilState(depthOn)
        enc.setCullMode(.none)

        let frame = s.animation.frame(stageStart: stageStart, time: time, aspect: s.rect.z / s.rect.w, timeline: timeline)
        let light = simd_normalize(SIMD3<Float>(0.5, 0.9, 0.7))

        for (index, mesh) in s.meshes {
            guard let part = frame.models[index] else { continue }
            let model = part.localToWorld
            var u = MeshUniforms(mvp: frame.view.viewProjection * model, model: model, color: part.color.simd,
                                 light: SIMD4(light, part.glow), eye: SIMD4(frame.view.eye, 1))
            enc.setVertexBuffer(mesh.vertexBuffer, offset: 0, index: 0)
            enc.setVertexBytes(&u, length: MemoryLayout<MeshUniforms>.stride, index: 1)
            enc.setFragmentBytes(&u, length: MemoryLayout<MeshUniforms>.stride, index: 1)
            enc.drawIndexedPrimitives(type: .triangle, indexCount: mesh.indexCount, indexType: .uint32,
                                      indexBuffer: mesh.indexBuffer, indexBufferOffset: 0)
        }
        enc.setViewport(MTLViewport(originX: 0, originY: 0, width: Double(target.width), height: Double(target.height), znear: 0, zfar: 1))
        enc.setScissorRect(MTLScissorRect(x: 0, y: 0, width: target.width, height: target.height))
        if !frame.labels.isEmpty {
            enc.setDepthStencilState(depthOff)
            let rect = SIMD4(Float(x) / scale, Float(y) / scale, Float(w) / scale, Float(h) / scale)
            stageLabels.draw(frame: frame, textures: s.labels, rect: rect, viewSize: viewSize, scale: scale, encoder: enc)
        }
    }
}

public struct EngineError: Error, CustomStringConvertible {
    public let description: String
    init(_ d: String) { description = d }
}
