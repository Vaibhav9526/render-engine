import AppKit
import Metal
import OREScene
import simd

struct InkError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

struct CompUniforms {
    var rect: SIMD4<Float>
    var viewSize: InkPoint
    var pad0: InkPoint = .zero
    var color: SIMD4<Float>
    var progress: Float
    var soft: Float = 0.004
    var pad1: InkPoint = .zero
}

private struct InkLeaderUniforms {
    var start: InkPoint
    var end: InkPoint
    var color: SIMD4<Float>
}

enum InkTiming {
    struct Placement {
        let index: Int
        let start: Double
        let duration: Double
    }

    static func plan(_ scene: InkScene) throws -> [(Mark, Placement)] {
        if let durations = scene.lineDurations {
            guard durations.count == scene.beats.count, durations.allSatisfy({ (0...3_600).contains($0) }) else {
                throw InkError("Provide one finite line duration per beat")
            }
        }
        var time = 0.0
        var output: [(Mark, Placement)] = []
        for (index, beat) in scene.beats.enumerated() {
            guard beat.marks.allSatisfy({ (0...3_600).contains($0.duration) && (0...3_600).contains($0.advance) }) else {
                throw InkError("Mark duration and advance must be finite and nonnegative")
            }
            let natural = beat.marks.dropLast().reduce(0) { $0 + $1.advance } + (beat.marks.last?.duration ?? 0)
            let length = scene.lineDurations?[index] ?? natural
            let line = LinePlanner.plan(beat.marks, lineDuration: length)
            for mark in line.marks {
                output.append((beat.marks[mark.index], Placement(
                    index: output.count, start: time + mark.start, duration: mark.duration)))
            }
            let end = line.marks.last.map { $0.start + $0.duration } ?? 0
            time += max(length, end)
        }
        return output
    }
}

enum InkLayers { case all, cards, content }

private enum InkDrawing {
    case paper(PaperShape, InkMap?)
    case stroke(InkMap, halo: InkMap?, style: PaperInk, color: SIMD4<Float>?, opacity: Float)
    case text(InkMap, color: SIMD4<Float>?, opacity: Float)
    case chip(InkMap, fill: SIMD4<Float>, position: InkPoint?, fallback: InkPoint?, part: Int?)

    var layer: Int {
        switch self {
        case .paper(let paper, _): return paper.kind == .card ? 0 : 1
        case .stroke(_, _, let style, _, _): return style == .multiplySwipe ? 2 : 3
        case .text: return 4
        case .chip: return 5
        }
    }
}

/// Builds reveal maps once from OREScene marks. Draw each frame with the current
/// line-clock time and optional projected anchors in top-left canvas points.
public final class InkRenderer {
    public let commandQueue: MTLCommandQueue
    let device: MTLDevice
    let canvas: InkPoint
    let snapshotStage: StageScene?
    let snapshotStageStart: Double
    private let scale: Float
    private let paper: PaperPass
    private let inkPipeline: MTLRenderPipelineState
    private let leaderPipeline: MTLRenderPipelineState
    private let backgroundPipeline: MTLRenderPipelineState
    private let drawings: [(drawing: InkDrawing, timing: InkTiming.Placement)]

    public init(scene: InkScene, device: MTLDevice? = MTLCreateSystemDefaultDevice(), scale: Float = 2) throws {
        guard (1...2048).contains(scene.width), (1...2048).contains(scene.height), (1...2).contains(scale),
              scene.beats.count <= 128, scene.beats.reduce(0, { $0 + $1.marks.count }) <= 256 else {
            throw InkError("Ink canvas needs dimensions within 1...2048 and at most 256 marks")
        }
        let timeline = try InkTiming.plan(scene)
        guard let device, let queue = device.makeCommandQueue(), let buffer = queue.makeCommandBuffer() else {
            throw InkError("Metal is unavailable")
        }
        InkFonts.ensureRegistered()
        let canvas = InkPoint(Float(scene.width), Float(scene.height))
        self.device = device
        self.commandQueue = queue
        self.canvas = canvas
        self.scale = scale
        snapshotStage = scene.stage
        snapshotStageStart = scene.stageStart ?? 0
        guard snapshotStageStart.isFinite else { throw InkError("Stage start must be finite") }
        let library = try device.makeLibrary(source: InkShaders.source + PaperShaders.source, options: nil)
        paper = try PaperPass(device: device, library: library)

        func pipeline(_ vertex: String, _ fragment: String, map: Bool = false) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = library.makeFunction(name: vertex)
            d.fragmentFunction = library.makeFunction(name: fragment)
            let color = d.colorAttachments[0]!
            color.pixelFormat = map ? .rg16Float : .bgra8Unorm
            color.isBlendingEnabled = true
            color.sourceRGBBlendFactor = .one
            color.sourceAlphaBlendFactor = .one
            color.destinationRGBBlendFactor = map ? .one : .oneMinusSourceAlpha
            color.destinationAlphaBlendFactor = map ? .one : .oneMinusSourceAlpha
            color.rgbBlendOperation = map ? .min : .add
            color.alphaBlendOperation = map ? .min : .add
            return try device.makeRenderPipelineState(descriptor: d)
        }
        inkPipeline = try pipeline("comp_vertex", "comp_fragment")
        leaderPipeline = try pipeline("comp_vertex", "ink_leader")
        backgroundPipeline = try pipeline("comp_vertex", "ink_backdrop")
        let builder = InkTextureBuilder(device: device, pipeline: try pipeline("map_vertex", "map_fragment", map: true),
                                        canvas: canvas, scale: scale)
        var prepared: [(InkDrawing, InkTiming.Placement)] = []
        var chipIndex = 0
        for (mark, timing) in timeline {
            if let a = mark.alpha, !(0...1).contains(a) { throw InkError("Ink alpha must be within 0...1") }
            if let shape = PaperShape(mark) {
                let available = shape.rect.z - 24
                let title = try builder.text(shape.title, at: .zero, font: InkFonts.label, size: 15, maxWidth: available)
                prepared.append((.paper(shape, title), timing))
            } else if mark.kind == "text", let point = mark.at.flatMap(Geometry.point), let text = mark.text {
                let font = mark.font == "barlow" ? InkFonts.label : InkFonts.handwriting
                let size = min(max(mark.size ?? 26, 8), 90)
                if let map = try builder.text(String(text.prefix(256)), at: point, font: font, size: size,
                                              maxWidth: canvas.x - point.x) {
                    prepared.append((.text(map, color: InkColor.parse(mark.color), opacity: Float(mark.alpha ?? 1)), timing))
                }
            } else if ["label3d", "chip"].contains(mark.kind), let title = mark.text, !title.isEmpty {
                let text = InkLabelChip.text(String(title.prefix(60)), number: mark.number ?? chipIndex + 1)
                let fill = InkLabelChip.fill(mark.color, index: chipIndex)
                chipIndex += 1
                if let map = try builder.text(text, at: .zero, font: "Barlow-SemiBold", size: 16,
                                              maxWidth: min(canvas.x - 44, 216)) {
                    prepared.append((.chip(map, fill: fill, position: mark.at.flatMap(Geometry.point),
                                           fallback: mark.anchor.flatMap(Geometry.point), part: mark.partID), timing))
                }
            } else if let stroke = Geometry.stroke(for: mark, index: timing.index),
                      let map = try builder.stroke(stroke, on: buffer) {
                let style = PaperInk(mark)
                let isHighlight = mark.kind == "highlight"
                var halo: InkMap?
                if mark.halo ?? !isHighlight {
                    var broad = stroke
                    broad.halfWidths = stroke.halfWidths.map { $0 + 1.9 }
                    halo = try builder.stroke(broad, on: buffer)
                }
                let color = InkColor.parse(mark.color) ?? (isHighlight ? SIMD4(1, 0.83, 0.29, 1) : nil)
                let opacity = Float(mark.alpha ?? (isHighlight ? 0.69 : 0.96))
                prepared.append((.stroke(map, halo: halo, style: style, color: color, opacity: opacity), timing))
            }
        }
        drawings = prepared.sorted { lhs, rhs in
            lhs.0.layer == rhs.0.layer ? lhs.1.index < rhs.1.index : lhs.0.layer < rhs.0.layer
        }
        buffer.commit()
        buffer.waitUntilCompleted()
        if let error = buffer.error { throw error }
    }

    /// Draw into a BGRA8 pass without depth. Stage projections override static
    /// snapshot anchors. Missing entries hide chips for parts yet to appear.
    public func encode(at time: Double, on encoder: MTLRenderCommandEncoder, backdrop: InkBackdrop,
                       projectedParts: [Int: CGPoint]? = nil) {
        drawLayers(.all, at: time, on: encoder, backdrop: backdrop, projectedParts: projectedParts)
    }

    func drawLayers(_ layers: InkLayers, at time: Double, on encoder: MTLRenderCommandEncoder,
                    backdrop: InkBackdrop, projectedParts: [Int: CGPoint]? = nil) {
        guard time.isFinite else { return }
        let cards = drawings.compactMap { entry -> SIMD4<Float>? in
            guard time > entry.timing.start, case .paper(let shape, _) = entry.drawing,
                  shape.kind == .card else { return nil }
            return shape.rect
        }
        for (drawing, timing) in drawings {
            if layers == .cards && drawing.layer != 0 || layers == .content && drawing.layer == 0 { continue }
            guard time >= timing.start else { continue }
            let progress = timing.duration > 0 ? Float(min(1, (time - timing.start) / timing.duration)) : 1
            guard progress > 0 else { continue }
            switch drawing {
            case .paper(let shape, let title):
                draw(shape, progress: progress, on: encoder)
                if let title {
                    let origin = InkPoint(shape.rect.x + 12, shape.rect.y + (PaperShape.headerHeight - title.rect.w) / 2)
                    draw(title, at: origin, color: SIMD4(0.13, 0.16, 0.20, progress), progress: 1, on: encoder)
                }
            case .stroke(let map, let halo, let style, let explicit, let opacity):
                let defaultInk = adaptive(map.rect, backdrop: backdrop, cards: cards)
                var color = explicit ?? defaultInk
                color.w *= opacity
                let renderedStyle = style == .multiplySwipe && defaultInk == InkColor.light ? PaperInk.swipe : style
                if renderedStyle == .swipe { color.w *= 0.60 }
                if let halo {
                    let keyline = InkColor.luminance(color) > 0.55
                        ? SIMD4<Float>(0.025, 0.04, 0.07, 0.60 * color.w)
                        : SIMD4<Float>(1, 1, 1, 0.48 * color.w)
                    draw(halo, color: keyline, progress: progress, on: encoder)
                }
                draw(map, color: color, progress: progress, style: renderedStyle, on: encoder)
            case .text(let map, let explicit, let opacity):
                var color = explicit ?? adaptive(map.rect, backdrop: backdrop, cards: cards)
                color.w *= opacity
                draw(map, color: color, progress: progress, on: encoder)
            case .chip(let map, let fill, let position, let fallback, let part):
                let anchor: InkPoint?
                if let part, let projectedParts {
                    anchor = projectedParts[part].flatMap(Geometry.point)
                } else {
                    anchor = fallback
                }
                guard let anchor else { continue }
                drawChip(map, fill: fill, requested: position, anchor: anchor, progress: progress, on: encoder)
            }
        }
    }

    func drawBackdrop(_ texture: MTLTexture, on encoder: MTLRenderCommandEncoder) {
        var quad = CompUniforms(rect: SIMD4(0, 0, canvas.x, canvas.y), viewSize: canvas, color: .zero, progress: 1)
        encoder.setRenderPipelineState(backgroundPipeline)
        encoder.setVertexBytes(&quad, length: MemoryLayout<CompUniforms>.stride, index: 0)
        encoder.setFragmentTexture(texture, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
    }

    private func adaptive(_ rect: SIMD4<Float>, backdrop: InkBackdrop, cards: [SIMD4<Float>]) -> SIMD4<Float> {
        let center = InkPoint(rect.x + rect.z / 2, rect.y + rect.w / 2)
        if cards.contains(where: { center.x >= $0.x && center.x <= $0.x + $0.z
                                 && center.y >= $0.y && center.y <= $0.y + $0.w }) { return InkColor.dark }
        return InkColor.adapt(backdrop.luminance(in: rect, canvas: canvas))
    }

    private func draw(_ shape: PaperShape, progress: Float, on encoder: MTLRenderCommandEncoder) {
        let padding = PaperPass.shapePadding
        let r = shape.rect + SIMD4(-padding, -padding, 2 * padding, 2 * padding)
        var quad = CompUniforms(rect: r, viewSize: canvas, color: .zero, progress: progress)
        let finish: Float = shape.kind == .dot ? 0.25 : 0.35
        paper.draw(shape, elapsed: progress * finish, scale: scale, quad: &quad, encoder: encoder)
    }

    private func draw(_ map: InkMap, at origin: InkPoint? = nil, color: SIMD4<Float>, progress: Float,
                      style: PaperInk = .plain, on encoder: MTLRenderCommandEncoder) {
        let at = origin ?? InkPoint(map.rect.x, map.rect.y)
        var quad = CompUniforms(rect: SIMD4(at.x, at.y, map.rect.z, map.rect.w), viewSize: canvas,
                                color: color, progress: progress)
        if style == .plain {
            encoder.setRenderPipelineState(inkPipeline)
            encoder.setVertexBytes(&quad, length: MemoryLayout<CompUniforms>.stride, index: 0)
            encoder.setFragmentBytes(&quad, length: MemoryLayout<CompUniforms>.stride, index: 0)
            encoder.setFragmentTexture(map.texture, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        } else {
            paper.draw(style, origin: at, texture: map.texture, quad: &quad, encoder: encoder)
        }
    }

    private func drawChip(_ map: InkMap, fill: SIMD4<Float>, requested: InkPoint?, anchor: InkPoint,
                          progress: Float, on encoder: MTLRenderCommandEncoder) {
        let size = InkPoint(map.rect.z, map.rect.w) + 2 * InkLabelChip.padding
        let defaultX = anchor.x < canvas.x / 2 ? anchor.x - 45 - size.x : anchor.x + 45
        let preferred = requested ?? InkPoint(defaultX, anchor.y - 36)
        let origin = simd_min(simd_max(preferred, InkPoint(repeating: 8)),
                              simd_max(canvas - size - 8, .zero))
        let attach = simd_min(simd_max(anchor, origin + 4), origin + size - 4)
        let end = anchor + (attach - anchor) * progress
        let lo = simd_min(anchor, end) - 5
        let extent = simd_max(anchor, end) - lo + 5
        var quad = CompUniforms(rect: SIMD4(lo.x, lo.y, extent.x, extent.y), viewSize: canvas,
                                color: .zero, progress: progress)
        var leader = InkLeaderUniforms(start: anchor, end: end, color: SIMD4(fill.x, fill.y, fill.z, progress))
        encoder.setRenderPipelineState(leaderPipeline)
        encoder.setVertexBytes(&quad, length: MemoryLayout<CompUniforms>.stride, index: 0)
        encoder.setFragmentBytes(&quad, length: MemoryLayout<CompUniforms>.stride, index: 0)
        encoder.setFragmentBytes(&leader, length: MemoryLayout<InkLeaderUniforms>.stride, index: 1)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        draw(PaperShape(chip: SIMD4(origin.x, origin.y, size.x, size.y), color: fill), progress: progress, on: encoder)
        draw(map, at: origin + InkLabelChip.padding + InkPoint(0, 0.8),
             color: SIMD4(0.12, 0.13, 0.18, 0.45 * progress), progress: 1, on: encoder)
        draw(map, at: origin + InkLabelChip.padding, color: SIMD4(1, 1, 1, progress), progress: 1, on: encoder)
    }
}
