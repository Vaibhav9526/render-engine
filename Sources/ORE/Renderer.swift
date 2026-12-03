import Foundation
import Metal
import MetalKit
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

/// Everything geometric that can be known before audio starts: stroke paths and natural pen times.
/// Beats can be appended while a scene plays.
public final class CompiledScene {
    public private(set) var scene: Scene
    fileprivate private(set) var paths: [[StrokePath?]] = []
    public private(set) var naturals: [[Double]] = []
    /// Per-mark advance: how long after a mark starts the next may start (reference values per kind).
    public private(set) var advances: [[Double]] = []
    /// Where the guiding cursor should land for each mark (nil: no stop, e.g. unparseable mark).
    public private(set) var centers: [[Point?]] = []
    private var markCounter = 0

    public init(_ scene: Scene) {
        self.scene = Scene(canvas: scene.canvas, beats: [])
        for beat in scene.beats { _ = append(beat) }
    }

    /// Compile one more beat; returns its natural durations and cursor stops for the timeline.
    @discardableResult
    public func append(_ beat: Beat) -> (naturals: [Double], advances: [Double], centers: [Point?]) {
        var rowPaths: [StrokePath?] = []
        var rowNat: [Double] = []
        var rowAdv: [Double] = []
        var rowCenters: [Point?] = []
        for mark in beat.marks {
            markCounter += 1
            // Durations and advances follow the reference's per-kind values (how long a mark animates, and how long
            // before the next one may start): text 0.4 + 0.015 s per character; arrow = pen + 0.16 / pen + 0.10;
            // dot 0.25 / 0.06; card 0.45 / 0.3; 3D stage 0.35 / 0.12; everything else advances at 0.7x its duration.
            let letters = Double(min(mark.text?.count ?? 0, 120))
            if let action = StageAction(rawValue: mark.do) {
                // Pose, camera and label marks act on a 3D stage; they have no ink of their own.
                rowPaths.append(nil)
                rowCenters.append(nil)
                let d = action.naturalDuration(mark)
                rowNat.append(d)
                rowAdv.append(action == .label3d ? 0.7 * (0.35 + 0.012 * letters) : d * 0.7)
                continue
            }
            if let shape = PaperShape(mark) {
                rowPaths.append(nil)
                rowCenters.append(shape.center)
                rowNat.append(shape.naturalDuration)
                rowAdv.append(shape.kind == .dot ? 0.06 : shape.kind == .card ? 0.3 : shape.naturalDuration * 0.7)
                continue
            }
            switch mark.do {
            case "text":
                rowPaths.append(nil)
                rowNat.append(0.4 + 0.015 * letters)
                rowAdv.append(0.7 * (0.35 + 0.012 * letters))
                let size = Float(mark.size ?? 28)
                rowCenters.append(mark.at.flatMap(Geometry.point).map { $0 + Point(Float(mark.text?.count ?? 1) * size * 0.25, size * 0.6) })
            case "stage3d":
                rowPaths.append(nil)
                rowNat.append(0.35)
                rowAdv.append(0.12)
                rowCenters.append(mark.rect.flatMap { $0.count == 4 ? Point(Float($0[0] + $0[2] / 2), Float($0[1] + $0[3] / 2)) : nil })
            default:
                let path = Geometry.stroke(for: mark, index: markCounter)
                rowPaths.append(path)
                let pen = path.map { naturalPenDuration(length: $0.length) } ?? 0.3
                if mark.do == "highlight" {
                    rowNat.append(0.35); rowAdv.append(0.35 * 0.7)
                } else if mark.do == "arrow" {
                    rowNat.append(pen + 0.16); rowAdv.append(pen + 0.10)
                } else {
                    rowNat.append(pen); rowAdv.append(pen * 0.7)
                }
                rowCenters.append(path.map { ($0.bounds.lo + $0.bounds.hi) / 2 })
            }
        }
        scene.beats.append(beat)
        paths.append(rowPaths)
        naturals.append(rowNat)
        advances.append(rowAdv)
        centers.append(rowCenters)
        return (rowNat, rowAdv, rowCenters)
    }

    public func makeTimeline(pacing: PacingConfig = PacingConfig()) -> Timeline {
        Timeline(scene: scene, naturalDurations: naturals, advances: advances, centers: centers, pacing: pacing)
    }
}

private enum Prepared {
    case map(texture: MTLTexture, rect: SIMD4<Float>, color: RGBA)
    case paper(PaperShape, title: (texture: MTLTexture, rect: SIMD4<Float>, color: RGBA)?)
    case stage(StudioStage)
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
    private let studio: StudioRenderer
    private let cursorPipeline: MTLRenderPipelineState
    private let followerPipeline: MTLRenderPipelineState
    private let followerGlyph: MTLTexture?
    private let depthOff: MTLDepthStencilState
    private var prepared: [[Prepared?]] = []
    private var preparedScale: Float = 0
    private var meshes: [String: GPUMesh] = [:]
    private var depthTexture: MTLTexture?
    private let paperPass: PaperPass
    private let labelPass: StageLabelPass
    /// Every 3D stage with its part definitions, so motion and labels can be rebuilt as beats stream in.
    private var stageEntries: [(stage: StudioStage, defs: [Part3D], index: StageMarkIndex)] = []
    /// Pen texture per mark (grain / swipe), keyed like `halos`.
    private var inks: [Int: PaperInk] = [:]
    private var layers = Array(repeating: [(beat: Int, mark: Int)](), count: PaperLayer.allCases.count)
    private var drawOrder: [(beat: Int, mark: Int)] = []
    /// What is behind the overlay; lets default ink adapt. Set before beats are appended.
    public var backdrop: Backdrop?
    /// Contrast halos drawn under a stroke, keyed by beat and mark.
    private var halos: [Int: (texture: MTLTexture, rect: SIMD4<Float>, color: SIMD4<Float>)] = [:]
    private var settledVersion = -1
    private var settledScale: Float = 0

    public init(device: MTLDevice, compiled: CompiledScene, timeline: Timeline) throws {
        Fonts.ensureRegistered()
        self.device = device
        self.compiled = compiled
        self.timeline = timeline
        guard let q = device.makeCommandQueue() else { throw EngineError("no command queue") }
        queue = q
        let lib = try device.makeLibrary(source: Shaders.source + "\n" + PaperShaders.source + "\n" + StageLabelPass.shader, options: nil)
        paperPass = try PaperPass(device: device, library: lib)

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
        studio = try StudioRenderer(device: device)
        labelPass = StageLabelPass(pipeline: try pipeline("comp_vertex", "stage_leader", color: .bgra8Unorm, depth: true, blend: true),
                                   textPipeline: compPipeline)
        cursorPipeline = try pipeline("cursor_vertex", "cursor_fragment", color: .bgra8Unorm, depth: true, blend: true)
        followerPipeline = try pipeline("comp_vertex", "follower_fragment", color: .bgra8Unorm, depth: true, blend: true)
        if let url = Bundle.module.url(forResource: "play-tri", withExtension: "png", subdirectory: "UI/reference") {
            followerGlyph = try? MTKTextureLoader(device: device).newTexture(URL: url, options: [.SRGB: false])
        } else {
            followerGlyph = nil
        }

        let off = MTLDepthStencilDescriptor()
        off.depthCompareFunction = .always
        off.isDepthWriteEnabled = false
        depthOff = device.makeDepthStencilState(descriptor: off)!
    }

    // MARK: Preparation (everything heavy happens here, ahead of the first frame)

    public func prepare(scale: Float) throws {
        guard scale != preparedScale else { return }
        preparedScale = scale
        prepared = []
        halos = [:]
        inks = [:]
        stageEntries = []
        layers = Array(repeating: [], count: PaperLayer.allCases.count)
        drawOrder = []
        try prepareNewBeats()
    }

    /// Build GPU data for beats appended since the last call (streamed scenes). Call on the render thread.
    public func prepareNewBeats() throws {
        guard preparedScale > 0, prepared.count < compiled.scene.beats.count else { return }
        guard let cb = queue.makeCommandBuffer() else { throw EngineError("no command buffer") }
        for i in prepared.count..<compiled.scene.beats.count {
            var row: [Prepared?] = []
            for (k, mark) in compiled.scene.beats[i].marks.enumerated() {
                let color = PaperInk.color(for: mark)
                layers[PaperLayer(mark).rawValue].append((i, k))
                inks[i * 10_000 + k] = PaperInk(mark)
                if let shape = PaperShape(mark) {
                    row.append(.paper(shape, title: makePaperTitle(shape, scale: preparedScale)))
                    continue
                }
                switch mark.do {
                case "text":
                    if case .map(let tex, let rect, let c)? = makeTextMap(mark, color: color, scale: preparedScale) {
                        row.append(.map(texture: tex, rect: rect, color: adaptedInk(c, mark: mark, rect: rect)))
                    } else {
                        row.append(nil)
                    }
                case "stage3d":
                    let stage = makeStage(mark, at: StageMarkIndex(beat: i, mark: k))
                    if stage != nil { try studio.prepare(on: queue) }
                    row.append(stage)
                default:
                    if let path = compiled.paths[i][k], let tex = buildMap(path, scale: preparedScale, commandBuffer: cb) {
                        let b = path.bounds
                        let lo = b.lo - 2
                        let size = (b.hi + 2) - lo
                        var c = adaptedInk(color, mark: mark, rect: SIMD4(lo.x, lo.y, size.x, size.y))
                        if let a = mark.alpha { c.a = Float(a) }
                        if mark.halo ?? (mark.do != "highlight"), c.a > 0.5, let h = makeHalo(path, ink: c, scale: preparedScale, commandBuffer: cb) {
                            halos[i * 10_000 + k] = h
                        }
                        row.append(.map(texture: tex, rect: SIMD4(lo.x, lo.y, size.x, size.y), color: c))
                    } else {
                        row.append(nil)
                    }
                }
            }
            prepared.append(row)
        }
        drawOrder = layers.flatMap { $0 }
        refreshStageMotion()
        cb.commit()
        cb.waitUntilCompleted()
    }

    /// Rebuild each stage's motion model and label textures from the marks seen so far (beats keep arriving while it plays).
    private func refreshStageMotion() {
        let tracks = StageMark.tracks(in: compiled.scene)
        for entry in stageEntries {
            let events = tracks[entry.index] ?? []
            entry.stage.animation = StageAnimation(parts: entry.defs, camera: entry.stage.camera, events: events)
            for event in events where event.action == .label3d && entry.stage.labelTextures[event.index] == nil {
                var label = event.mark
                guard let text = label.text, !text.isEmpty else { continue }
                label.size = min(72, max(8, label.size ?? 18))
                let width = Double(entry.stage.rect.z) * 0.38 - 8
                guard width > 0, let t = renderText(text, at: .zero, font: label.font ?? Fonts.handwriting, size: CGFloat(label.size ?? 18),
                                                    scale: preparedScale, maxWidth: width) else { continue }
                let rect = SIMD4(entry.stage.rect.x, entry.stage.rect.y, entry.stage.rect.z, entry.stage.rect.w)
                entry.stage.labelTextures[event.index] = StageLabelTexture(
                    texture: t.texture, size: Point(t.rect.z, t.rect.w), color: adaptedInk(.ink, mark: label, rect: rect))
            }
        }
    }

    /// Default (unstyled) ink turns near-white over dark content so it never disappears; explicit colours are left alone.
    /// The colour ink of `hex` (nil = default ink) would be drawn in over the current backdrop, for tests and tools.
    public func inkColor(hex: String?, in rect: SIMD4<Float>) -> RGBA {
        var m = Mark(do: "line")
        m.color = hex
        return adaptedInk(RGBA(hex: hex, fallback: .ink), mark: m, rect: rect)
    }

    func adaptedInk(_ c: RGBA, mark: Mark, rect: SIMD4<Float>) -> RGBA {
        guard let backdrop, mark.do != "highlight" else { return c }
        // Unstyled ink and any near-black ink (the prompt's default #1b1b22) flip over dark content; coloured ink does not.
        let luma = 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b
        guard mark.color == nil || luma < 0.2 else { return c }
        return backdrop.luminance(in: rect) < 0.42 ? RGBA(r: 0.96, g: 0.96, b: 0.97, a: c.a) : c
    }

    /// A slightly fatter copy of the stroke in a contrasting colour, so ink stays readable over any content.
    private func makeHalo(_ path: StrokePath, ink: RGBA, scale: Float, commandBuffer: MTLCommandBuffer) -> (texture: MTLTexture, rect: SIMD4<Float>, color: SIMD4<Float>)? {
        var fat = path
        fat.halfWidths = path.halfWidths.map { $0 + 2.4 }
        guard let tex = buildMap(fat, scale: scale, commandBuffer: commandBuffer) else { return nil }
        let b = fat.bounds
        let lo = b.lo - 2, size = (b.hi + 2) - lo
        let luma = 0.2126 * ink.r + 0.7152 * ink.g + 0.0722 * ink.b
        let color: SIMD4<Float> = luma < 0.55 ? SIMD4(1, 1, 1, 0.4) : SIMD4(0.03, 0.055, 0.12, 0.4)
        return (tex, SIMD4(lo.x, lo.y, size.x, size.y), color)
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
        // setBytes is limited to 4 KB (128 segments); a long stroke needs a real buffer.
        guard let segBuffer = device.makeBuffer(bytes: segs, length: segs.count * MemoryLayout<SegGPU>.stride, options: .storageModeShared) else { enc.endEncoding(); return nil }
        enc.setVertexBuffer(segBuffer, offset: 0, index: 1)
        enc.setFragmentBuffer(segBuffer, offset: 0, index: 1)
        enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: segs.count)
        enc.endEncoding()
        return tex
    }

    /// Text is rasterised with CoreText; its reveal time is left-to-right, like handwriting.
    private func makeTextMap(_ mark: Mark, color: RGBA, scale: Float) -> Prepared? {
        guard let text = mark.text, let at = mark.at.flatMap(Geometry.point),
              let t = renderText(text, at: at, font: mark.font ?? Fonts.handwriting, size: CGFloat(mark.size ?? 28), scale: scale) else { return nil }
        return .map(texture: t.texture, rect: t.rect, color: color)
    }

    /// Card titles: small label text, truncated with an ellipsis and centred in the header strip.
    private func makePaperTitle(_ shape: PaperShape, scale: Float) -> (texture: MTLTexture, rect: SIMD4<Float>, color: RGBA)? {
        let maxWidth = Double(shape.rect.z - PaperShape.padding * 2)
        guard shape.kind == .card, !shape.title.isEmpty, maxWidth > 0, shape.rect.w >= PaperShape.headerHeight,
              let t = renderText(shape.title, at: Point(shape.rect.x + PaperShape.padding, shape.rect.y), font: Fonts.label, size: 13,
                                 scale: scale, maxWidth: maxWidth, centerHeight: PaperShape.headerHeight) else { return nil }
        return (t.texture, t.rect, .ink)
    }

    private func renderText(_ text: String, at: Point, font name: String, size: CGFloat, scale: Float,
                            maxWidth: Double? = nil, centerHeight: Float? = nil) -> (texture: MTLTexture, rect: SIMD4<Float>)? {
        let font = CTFontCreateWithName(name as CFString, size, nil)
        // CoreText's own keys keep the renderer free of an AppKit dependency.
        let attrs: [NSAttributedString.Key: Any] = [NSAttributedString.Key(kCTFontAttributeName as String): font]
        var line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
        if let maxWidth, CTLineGetTypographicBounds(line, nil, nil, nil) > maxWidth {
            let ellipsis = CTLineCreateWithAttributedString(NSAttributedString(string: "\u{2026}", attributes: attrs))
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
                texels[i] = Float16(Float(x) / Float(max(1, pxW - 1)))
                texels[i + 1] = Float16(1 - cov)
            }
        }
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rg16Float, width: pxW, height: pxH, mipmapped: false)
        desc.usage = .shaderRead
        guard let tex = device.makeTexture(descriptor: desc) else { return nil }
        tex.replace(region: MTLRegionMake2D(0, 0, pxW, pxH), mipmapLevel: 0, withBytes: texels, bytesPerRow: pxW * 4)
        // `at` is the text's top-left in scene points.
        let y = centerHeight.map { at.y + ($0 - ptH) / 2 } ?? at.y - 4
        return (tex, SIMD4(at.x - 4, y, ptW, ptH))
    }

    private func mesh(_ kind: String) -> GPUMesh? {
        if let m = meshes[kind] { return m }
        guard let m = GPUMesh(MeshFactory.make(kind), device: device) else { return nil }
        meshes[kind] = m
        return m
    }

    private func makeStage(_ mark: Mark, at index: StageMarkIndex) -> Prepared? {
        guard let r = mark.rect, r.count == 4 else { return nil }
        func v3(_ a: [Double]?, _ d: Float) -> SIMD3<Float> {
            guard let a, a.count >= 3 else { return SIMD3(repeating: d) }
            return SIMD3(Float(a[0]), Float(a[1]), Float(a[2]))
        }
        // Keep only parts whose shape is known, so the motion model and the studio index them identically.
        let defs = (mark.parts ?? []).filter { mesh($0.kind) != nil }
        let parts: [StudioPart] = defs.enumerated().map { index, p in
            StudioPart(mesh: mesh(p.kind)!, pos: v3(p.pos, 0), scale: v3(p.scale, 1), rot: v3(p.rot, 0), spin: v3(p.spin, 0),
                       color: RGBA(hex: p.color, fallback: RGBA(r: 0.45, g: 0.6, b: 0.95, a: 1)),
                       delay: Float(p.delay ?? 0), bob: Float(p.bob ?? 0), id: UInt32(p.id ?? index + 1))
        }
        let cam = mark.camera ?? Camera3D()
        let stage = StudioStage(rect: SIMD4(Float(r[0]), Float(r[1]), Float(r[2]), Float(r[3])), parts: parts, camera: cam)
        stageEntries.append((stage, defs, index))
        return .stage(stage)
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

    /// True when drawing this frame would reproduce the last one: nothing is animating and no plan has changed
    /// since the last settled frame was drawn. The overlay then skips encoding and presenting entirely.
    public func canSkipFrame(at time: Double, scale: Float) -> Bool {
        let animating = timeline.isAnimating(at: time) { [prepared] i, k in
            if i < prepared.count, k < prepared[i].count, case .stage? = prepared[i][k] { return true }
            return false
        }
        return !animating && settledVersion == timeline.version && settledScale == scale
    }

    /// Encode one frame at session time `time`. The caller presents and commits the returned buffer.
    public func encodeFrame(target: MTLTexture, viewSize: Point, scale: Float, time: Double,
                            clear: MTLClearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0),
                            pick: StudioPickRequest? = nil) -> MTLCommandBuffer? {
        guard let cb = queue.makeCommandBuffer(), let depth = ensureDepth(width: target.width, height: target.height) else { return nil }
        let animating = timeline.isAnimating(at: time) { [prepared] i, k in
            if i < prepared.count, k < prepared[i].count, case .stage? = prepared[i][k] { return true }
            return false
        }
        // Remember the plan this frame was drawn from, but only if nothing on it is still moving.
        if !animating { settledVersion = timeline.version; settledScale = scale } else { settledVersion = -1 }
        var stages: [ObjectIdentifier: StudioImage] = [:]
        var pickCandidates: [StudioPickCandidate] = []
        for i in prepared.indices {
            for k in prepared[i].indices {
                guard case .stage(let stage)? = prepared[i][k],
                      timeline.progress(beat: i, mark: k, at: time) != nil,
                      timeline.plans[i][k].start <= time,
                      let viewport = StudioViewport(rect: stage.rect, offset: offset, scale: scale,
                                                    targetWidth: target.width, targetHeight: target.height)
                else { continue }
                let age = Float(time - timeline.plans[i][k].start)
                stage.motionContext = (timeline.plans[i][k].start, time, timeline)
                guard let image = studio.render(stage, in: viewport, at: age, commandBuffer: cb) else { continue }
                stages[ObjectIdentifier(stage)] = image
                if pick != nil { pickCandidates.append(.init(beat: i, mark: k, image: image)) }
            }
        }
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

        for (i, k) in drawOrder {
            guard i < prepared.count, k < prepared[i].count, let item = prepared[i][k],
                  let p = timeline.progress(beat: i, mark: k, at: time), timeline.plans[i][k].start <= time else { continue }
            let elapsed = Float(time - timeline.plans[i][k].start)
            switch item {
            case .map(let tex, let rect, let color):
                let ink = inks[i * 10_000 + k] ?? .plain
                let progress = (ink == .swipe || ink == .multiplySwipe) ? min(1, elapsed / 0.35) : Float(p)
                if ink == .plain, let h = halos[i * 10_000 + k] {   // contrast outline under the ink
                    drawMap(h.texture, h.rect, h.color, ink: .plain, progress: Float(p), viewSize: viewSize, enc: enc)
                }
                drawMap(tex, rect, color.simd, ink: ink, progress: progress, viewSize: viewSize, enc: enc)
            case .paper(let shape, let title):
                let pad = PaperPass.shapePadding
                let rect = shape.rect + SIMD4(offset.x - pad, offset.y - pad, pad * 2, pad * 2)
                var quad = CompUniforms(rect: rect, viewSize: viewSize, color: .zero, progress: Float(p), soft: 0)
                enc.setDepthStencilState(depthOff)
                paperPass.draw(shape, elapsed: elapsed, scale: scale, quad: &quad, encoder: enc)
                if let title {
                    drawMap(title.texture, title.rect, title.color.simd, ink: .plain, progress: 1, opacity: Float(p), viewSize: viewSize, enc: enc)
                }
            case .stage(let stage):
                if let image = stages[ObjectIdentifier(stage)] {
                    drawStage(image, enc: enc, target: target)
                    if let frame = stage.lastFrame, !stage.labelTextures.isEmpty {
                        enc.setDepthStencilState(depthOff)
                        let r = SIMD4(stage.rect.x + offset.x, stage.rect.y + offset.y, stage.rect.z, stage.rect.w)
                        labelPass.draw(frame: frame, textures: stage.labelTextures, rect: r, viewSize: viewSize, scale: scale, encoder: enc)
                    }
                }
            }
        }
        drawCursor(enc: enc, viewSize: viewSize, time: time)
        enc.endEncoding()
        if let pick { StudioPicking.encode(pick, candidates: pickCandidates, into: cb) }
        return cb
    }

    /// Composite one prepared map: plain ink through the reveal shader, grain/swipe through the paper pass.
    private func drawMap(_ texture: MTLTexture, _ rect: SIMD4<Float>, _ color: SIMD4<Float>, ink: PaperInk, progress: Float,
                         opacity: Float = 1, viewSize: Point, enc: MTLRenderCommandEncoder) {
        var c = color
        c.w *= opacity
        let r = rect + SIMD4(offset.x, offset.y, 0, 0)
        var u = CompUniforms(rect: r, viewSize: viewSize, color: c, progress: progress, soft: 0.004)
        enc.setDepthStencilState(depthOff)
        if ink == .plain {
            enc.setRenderPipelineState(compPipeline)
            enc.setVertexBytes(&u, length: MemoryLayout<CompUniforms>.stride, index: 0)
            enc.setFragmentBytes(&u, length: MemoryLayout<CompUniforms>.stride, index: 0)
            enc.setFragmentTexture(texture, index: 0)
            enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        } else {
            paperPass.draw(ink, origin: Point(rect.x, rect.y), texture: texture, quad: &u, encoder: enc)
        }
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
        enc.setDepthStencilState(depthOff)
        enc.setRenderPipelineState(cursorPipeline)
        func draw(_ pos: Point, color: SIMD4<Float>, alpha: Float, dot: Bool) {
            var u = CursorUniforms(pos: pos, viewSize: viewSize, color: color, alpha: alpha, scale: 1, pad: Point(dot ? 1 : 0, 0))
            enc.setVertexBytes(&u, length: MemoryLayout<CursorUniforms>.stride, index: 0)
            enc.setFragmentBytes(&u, length: MemoryLayout<CursorUniforms>.stride, index: 0)
            enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
        // A softer dot trails the pointer a moment behind, so motion reads even when the pointer is small.
        if let behind = timeline.cursorState(at: time - 0.09) {
            let color = SIMD4<Float>(0.176, 0.424, 0.875, 1)
            let trail = cursorPosition(behind) + offset
            draw(trail, color: color, alpha: c.alpha * (followerGlyph == nil ? 0.55 : 0.25), dot: true)
            if let followerGlyph {
                var glyph = CompUniforms(rect: SIMD4(trail.x - 8, trail.y - 8, 16, 16), viewSize: viewSize,
                                         color: SIMD4(color.x, color.y, color.z, c.alpha * 0.7), progress: 1, soft: 0)
                enc.setRenderPipelineState(followerPipeline)
                enc.setVertexBytes(&glyph, length: MemoryLayout<CompUniforms>.stride, index: 0)
                enc.setFragmentBytes(&glyph, length: MemoryLayout<CompUniforms>.stride, index: 0)
                enc.setFragmentTexture(followerGlyph, index: 0)
                enc.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
            }
        }
        enc.setRenderPipelineState(cursorPipeline)
        draw(p, color: SIMD4(0.10, 0.10, 0.12, 1), alpha: c.alpha, dot: false)
    }

    private func drawStage(_ image: StudioImage, enc: MTLRenderCommandEncoder, target: MTLTexture) {
        studio.composite(image, on: enc, target: target)
    }
}

public struct EngineError: Error, CustomStringConvertible {
    public let description: String
    init(_ d: String) { description = d }
}
