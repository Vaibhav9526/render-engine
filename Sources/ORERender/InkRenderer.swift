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
    var offset: InkPoint = .zero
    var color: SIMD4<Float>
    var progress: Float
    var soft: Float = 0.004
    var dashLength: Float = 0
    var dashPhase: Float = 0
    var dashRadius: Float = 0
    var dashKeyline: Float = 0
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
        do {
            return try InkTimeline.plan(scene).map { ($0.mark, Placement(index: $0.placement.index, start: $0.placement.start, duration: $0.placement.duration)) }
        } catch let error as InkTimelineError {
            throw InkError(error.message)
        }
    }
}

enum InkLayers { case all, cards, content }

struct InkSurface {
    let origin: InkPoint
    let size: InkPoint
    let labelBounds: CGRect

    init(size: InkPoint, origin: InkPoint = .zero, labelBounds: CGRect? = nil) {
        self.origin = origin
        self.size = size
        self.labelBounds = labelBounds ?? CGRect(x: 0, y: 0, width: Double(size.x), height: Double(size.y))
    }

    func quad(_ rect: SIMD4<Float>, color: SIMD4<Float> = .zero, progress: Float = 1) -> CompUniforms {
        CompUniforms(rect: rect, viewSize: size, offset: origin, color: color, progress: progress)
    }
}


private enum InkDrawing {
    case paper(PaperShape, InkMap?)
    case stroke(InkMap, halo: InkMap?, style: PaperInk, color: SIMD4<Float>?, opacity: Float)
    case dash(InkMap, length: Float, radius: Float, animated: Bool, accent: Bool, color: SIMD4<Float>?)
    case tag(InkMap, at: InkPoint, origin: InkPoint?)
    case text(InkMap, color: SIMD4<Float>?, opacity: Float)
    case label(InkMap, ink: SIMD4<Float>, position: InkPoint?, fallback: InkPoint?, part: Int?, handwritten: Bool)
    /// Handwritten text with a thin leader: the default 3D label. Placed by LabelLayout, written on by LabelDefaultWriteOn.
    case note(InkMap, ink: SIMD4<Float>, fallback: InkPoint?, part: Int?, text: String)

    var layer: Int {
        switch self {
        case .paper(let paper, _): return paper.isCard ? 0 : 1
        case .stroke(_, _, let style, _, _): return style == .multiplySwipe ? 2 : 3
        case .dash: return 3
        case .text: return 4
        case .label, .note, .tag: return 5
        }
    }
}

/// Builds reveal maps once from OREScene marks. Draw each frame with the current
/// line-clock time and optional projected anchors in top-left canvas points.
public final class InkRenderer {
    private(set) var penRoutes: [Int: [CGPoint]] = [:]
    public let commandQueue: MTLCommandQueue
    let device: MTLDevice
    let canvas: InkPoint
    let windows: [InkWindow]
    let stageRect: CGRect?
    let stageWindow: Int?
    let stageStart: Double
    /// The model floats on the screen with no card; `stageBacking` is "light", "dark" or nil (see StageScene.backing).
    let framelessStage: Bool
    /// The light card behind a frameless model on a busy screen: labels stay on it and take dark ink (never white on the card).
    var lightCard: CGRect? { framelessStage && stageBacking == "light" ? stageRect?.insetBy(dx: 6, dy: 6) : nil }
    let stageBacking: String?
    /// Maps the script-based stage seconds to the seconds the 3D scene should show. The live app uses wall-clock time here, so the
    /// model keeps turning and running while the ink clock is held (the pen flying to the next label, a beat waiting for its voice).
    public var stageClockOverride: ((Double) -> Double)?
    let answerEnd: Double?
    let stageRenderer: StageRenderer?
    var stageTexture: MTLTexture?
    var windowTextures: [Int: MTLTexture] = [:]
    var canvasSurface: InkSurface { InkSurface(size: canvas) }
    private let scale: Float
    private let paper: PaperPass
    private let inkPipeline: MTLRenderPipelineState
    private let leaderPipeline: MTLRenderPipelineState
    private let notePipeline: MTLRenderPipelineState
    private let backgroundPipeline: MTLRenderPipelineState
    let labelLayouts = LabelLayouts()

    /// The mouse offset of the 3D camera for the frames drawn from now on (no-op without a stage).
    public func setStageView(_ view: StageUserView) { stageRenderer?.userView = view }

    /// The 3D sheet in top-left canvas points while a stage is on screen at `time` (the area that takes mouse drags), else nil.
    public func stageInteractionRect(at time: Double) -> CGRect? {
        guard stageRenderer != nil, let rect = stageRect, time >= stageStart + 0.2 else { return nil }
        return rect
    }

    /// Stage clock (seconds since the 3D sheet started) at a scene time; zero without a stage.
    public func stageClock(at time: Double) -> Double { stageElapsed(at: time) }
    private let drawings: [(drawing: InkDrawing, timing: InkTiming.Placement, window: Int?)]
    private let guideAccent: SIMD4<Float>?
    private let guidePaperTint: SIMD4<Float>?
    /// How each mark draws on, by its timeline index (MarkDrawOn). Marks that are not listed draw linearly.
    private let drawCurves: [Int: MarkDrawOn.Curve]

    private(set) var liveSheet: LiveSheet?

    public convenience init(scene: InkScene, device: MTLDevice? = MTLCreateSystemDefaultDevice(), scale: Float = 2) throws {
        try self.init(scene: scene, device: device, scale: scale, liveSheet: nil)
    }

    init(scene: InkScene, device: MTLDevice?, scale: Float, liveSheet: LiveSheet?) throws {
        guard (1...2048).contains(scene.width), (1...2048).contains(scene.height), (1...2).contains(scale),
              scene.beats.count <= 128, scene.beats.reduce(0, { $0 + $1.marks.count }) <= 256 else {
            throw InkError("Ink canvas needs dimensions within 1...2048 and at most 256 marks")
        }
        var scene = try scene.withAgentStage()
        self.liveSheet = liveSheet
        self.liveSheet?.placeStage(in: &scene)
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
        answerEnd = scene.answerEnd
        guideAccent = InkColor.parse(scene.guideAccent)
        guidePaperTint = InkColor.parse(scene.guidePaperTint)
        guard scene.answerEnd.map({ $0.isFinite && $0 >= 0 }) ?? true else {
            throw InkError("Answer end must be finite and nonnegative")
        }
        stageStart = scene.stageStart ?? 0
        guard stageStart.isFinite else { throw InkError("Stage start must be finite") }
        let stage = try scene.stage.map { try StageRenderer(scene: $0, queue: queue) }
        stageRenderer = stage
        let layout = try InkWindowLayout(timeline: timeline, stage: scene.stage, aspect: stage?.projectedAspect,
                                         stageStart: stageStart, canvas: canvas)
        windows = layout.windows
        stageRect = layout.stageRect
        framelessStage = scene.stage?.frameless == true && scene.stage?.rect != nil
        stageBacking = scene.stage?.backing
        stageWindow = layout.host
        let library = try device.makeLibrary(source: InkShaders.source + PaperShaders.source, options: nil)
        paper = try PaperPass(device: device, library: library)

        func pipeline(_ vertex: String, _ fragment: String, map: Bool = false, dash: Bool = false) throws -> MTLRenderPipelineState {
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = library.makeFunction(name: vertex)
            d.fragmentFunction = library.makeFunction(name: fragment)
            let color = d.colorAttachments[0]!
            color.pixelFormat = map || dash ? .rg16Float : .bgra8Unorm
            if dash { d.depthAttachmentPixelFormat = .depth32Float }
            color.isBlendingEnabled = !dash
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
        notePipeline = try pipeline("comp_vertex", "ink_note")
        backgroundPipeline = try pipeline("comp_vertex", "ink_backdrop")
        let depth = MTLDepthStencilDescriptor()
        depth.depthCompareFunction = .less
        depth.isDepthWriteEnabled = true
        guard let nearestDepth = device.makeDepthStencilState(descriptor: depth) else { throw InkError("Could not prepare dash maps") }
        let builder = InkTextureBuilder(device: device, pipeline: try pipeline("map_vertex", "map_fragment", map: true),
                                        dashPipeline: try pipeline("map_vertex", "dash_map", dash: true),
                                        nearestDepth: nearestDepth, canvas: canvas, scale: scale)
        var prepared: [(InkDrawing, InkTiming.Placement, Int?)] = []
        var chipIndex = 0
        var sketchLabels: [CGRect] = []
        // The sketch's boxes: a word written across one of their edges is moved clear of it (below).
        let boxes: [CGRect] = timeline.compactMap { item in
            guard item.0.kind == "rect", let (o, w, h) = Geometry.rectangle(item.0) else { return nil }
            return CGRect(x: Double(o.x), y: Double(o.y), width: Double(w), height: Double(h))
        }
        let arrows = timeline.flatMap { item -> [(CGPoint, CGPoint)] in
            guard item.0.kind == "arrow", let points = item.0.points else { return [] }
            return Array(zip(points, points.dropFirst()))
        }
        let cardEntries = layout.windows.map { ($0.card, InkTiming.Placement(index: $0.index, start: $0.start, duration: 0.45)) }
        for (source, timing) in timeline.filter({ layout.cards[$0.1.index] == nil }) + cardEntries {
            if let a = source.alpha, !(0...1).contains(a) { throw InkError("Ink alpha must be within 0...1") }
            let windowCard = layout.cards[timing.index]
            let isWindow = windowCard != nil
            let isLabel = source.kind == "label3d" || source.kind == "chip"
            let window = windowCard?.index ?? source.cardID.flatMap { layout.ids[$0] }
                ?? (isLabel && source.partID != nil ? layout.host : nil)
                ?? layout.window(for: source, at: timing.start)
            if !isWindow, source.kind != "stage3d", let id = source.cardID, layout.ids[id] == nil {
                throw InkError("Unknown window card ID '\(id)'")
            }
            var mark = source
            if !isWindow, let window, let card = layout.cards[window] { mark = card.repositioned(source) }
            if let shape = windowCard?.shape ?? PaperShape(mark) {
                let available = shape.rect.z - 24
                let title = try builder.text(shape.title, at: .zero, font: InkFonts.label,
                                             size: isWindow ? 13 : 15, maxWidth: available)
                prepared.append((.paper(shape, title), timing, window))
            } else if mark.kind == "tag", let at = mark.at.flatMap(Geometry.point), let text = mark.text,
                      let map = try builder.text(String(text.prefix(80)), at: .zero, font: "Barlow-SemiBold",
                                                 size: min(max(mark.size ?? 16, 12), 23),
                                                 maxWidth: min(canvas.x - 28, 232)) {
                // Keep the tag off real screen text: the best of twelve spots around the target (OCR boxes from the app).
                var origin: InkPoint?
                if let busy = scene.busyRects, !busy.isEmpty {
                    let size = CGSize(width: CGFloat(map.rect.z + 22), height: CGFloat(map.rect.w + 10))
                    let point = CGPoint(x: CGFloat(at.x), y: CGFloat(at.y))
                    let target = busy.filter { $0.insetBy(dx: -2, dy: -2).contains(point) }.min { $0.width * $0.height < $1.width * $1.height }
                        ?? CGRect(x: point.x, y: point.y, width: 0, height: 0)
                    let spot = TagPlacement.origin(size: size, target: target, busy: busy, canvas: CGSize(width: Double(canvas.x), height: Double(canvas.y)))
                    origin = InkPoint(Float(spot.x), Float(spot.y))
                }
                prepared.append((.tag(map, at: at, origin: origin), timing, window))
            } else if mark.kind == "text", let point = mark.at.flatMap(Geometry.point), let text = mark.text {
                let font = mark.font == "barlow" ? InkFonts.label : InkFonts.handwriting
                let size = min(max(mark.size ?? 26, 8), 90)
                let right = window.flatMap { layout.cards[$0] }.map { Float($0.body.maxX) - 6 } ?? canvas.x
                if var map = try builder.text(String(text.prefix(256)), at: point, font: font, size: size,
                                              maxWidth: right - point.x) {
                    var rect = CGRect(x: Double(map.rect.x), y: Double(map.rect.y), width: Double(map.rect.z), height: Double(map.rect.w))
                    let shift = Self.clearOfEdges(rect, boxes: boxes)
                    rect = rect.offsetBy(dx: CGFloat(shift.x), dy: CGFloat(shift.y))
                    if window == nil {
                        if let occupied = sketchLabels.first(where: { $0.intersects(rect) }) {
                            rect.origin = TagPlacement.origin(size: rect.size, target: occupied, busy: sketchLabels + boxes,
                                                              canvas: CGSize(width: scene.width, height: scene.height))
                        }
                        if !arrows.isEmpty {
                            rect = Self.clearOfArrows(rect, arrows: arrows, busy: sketchLabels + boxes,
                                                      canvas: CGRect(x: 0, y: 0, width: scene.width, height: scene.height))
                        }
                        sketchLabels.append(rect.insetBy(dx: -3, dy: -2))
                    }
                    if window == nil {
                        penRoutes[timing.index] = [CGPoint(x: rect.minX, y: rect.midY), CGPoint(x: rect.maxX, y: rect.midY)]
                    }
                    map = InkMap(texture: map.texture, rect: SIMD4(Float(rect.minX), Float(rect.minY), map.rect.z, map.rect.w))
                    prepared.append((.text(map, color: InkColor.parse(mark.color), opacity: Float(mark.alpha ?? 1)), timing, window))
                }
            } else if isLabel, let title = mark.text, !title.isEmpty {
                let label = String(title.prefix(60))
                if mark.kind != "chip" && mark.style != "chip" {
                    let size = min(max(mark.size ?? 20, 8), 48)
                    if let map = try builder.text(label, at: .zero, font: InkFonts.handwriting, size: size,
                                                  maxWidth: min(canvas.x - 44, 216), glyphwise: true) {
                        prepared.append((.note(map, ink: InkColor.parse(mark.color) ?? InkColor.dark,
                                               fallback: mark.anchor.flatMap(Geometry.point), part: mark.partID, text: label),
                                         timing, window))
                    }
                } else {
                    let text = InkLabelChip.text(label, number: mark.number ?? chipIndex + 1)
                    let ink = InkLabelChip.fill(mark.color, index: chipIndex)
                    chipIndex += 1
                    if let map = try builder.text(text, at: .zero, font: "Barlow-SemiBold", size: 16,
                                                  maxWidth: min(canvas.x - 44, 216)) {
                        prepared.append((.label(map, ink: ink, position: mark.at.flatMap(Geometry.point),
                                                fallback: mark.anchor.flatMap(Geometry.point), part: mark.partID,
                                                handwritten: false), timing, window))
                    }
                }
            } else if let stroke = Geometry.stroke(for: mark, index: timing.index),
                      let map = try builder.stroke(stroke, dashed: Geometry.isDashed(mark), on: buffer) {
                if window == nil, !Geometry.isGuide(mark), source.screenLocation == nil {
                    penRoutes[timing.index] = stroke.points.map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) }
                }
                if Geometry.isDashed(mark), let radius = stroke.halfWidths.first {
                    let guide = Geometry.isGuide(mark)
                    let closed = guide || ["ellipse", "circle", "rect"].contains(mark.kind)
                    // A capsule is a solid line (dash length 0), amber or blue by the same accent rule as the ring.
                    let length = mark.kind == "capsule" ? 0 : (closed ? max(12, (stroke.length / 12).rounded() * 12) : stroke.length)
                    let color = InkColor.parse(mark.color) ?? (mark.kind == "underline" ? guideAccent : nil)
                    prepared.append((.dash(map, length: length, radius: radius, animated: mark.animate ?? (guide && mark.kind != "capsule"),
                                           accent: guide, color: color), timing, window))
                    if mark.kind == "arrow", let head = Geometry.arrowhead(for: stroke, width: radius),
                       let tip = try builder.stroke(head, on: buffer) {
                        let headTiming = InkTiming.Placement(index: timing.index,
                            start: timing.start + timing.duration * 0.82, duration: timing.duration * 0.18)
                        prepared.append((.stroke(tip, halo: nil, style: .plain, color: color, opacity: 1), headTiming, window))
                    }
                    continue
                }
                if let tint = InkColor.parse(mark.tint), ["curve", "ellipse", "circle", "rect"].contains(mark.kind),
                   let fill = try builder.fill(stroke) {
                    prepared.append((.stroke(fill, halo: nil, style: .plain, color: tint, opacity: mark.kind == "rect" ? 0.16 : 0.82), timing, window))
                }
                let style = PaperInk(mark)
                let isHighlight = mark.kind == "highlight"
                var halo: InkMap?
                if mark.halo ?? !isHighlight {
                    var broad = stroke
                    broad.halfWidths = stroke.halfWidths.map { $0 + 1.9 }
                    halo = try builder.stroke(broad, on: buffer)
                }
                let color = InkColor.parse(mark.color) ?? (mark.kind == "underline" ? guideAccent : nil)
                    ?? (isHighlight ? SIMD4(1, 0.83, 0.29, 1) : nil)
                let opacity = Float(mark.alpha ?? (isHighlight ? 0.69 : 0.96))
                prepared.append((.stroke(map, halo: halo, style: style, color: color, opacity: opacity), timing, window))
            }
        }
        // Fit the page to rasterized ink, including measured text, without changing the pen timeline.
        var bounds = CGRect.null
        if stage == nil && StageBuilder.frameless {
            for (drawing, _, _) in prepared {
                let r: SIMD4<Float>
                switch drawing {
                case .stroke(let m, _, _, _, _), .text(let m, _, _), .dash(let m, _, _, _, _, _): r = m.rect
                case .paper(let shape, _): r = shape.rect
                default: continue
                }
                bounds = bounds.union(CGRect(x: CGFloat(r.x), y: CGFloat(r.y), width: CGFloat(r.z), height: CGFloat(r.w)))
            }
        }
        var page = Self.page(scene: scene, ink: bounds, tiles: StageBuilder.backdropTiles, tone: StageBuilder.backdropLuminance)
        if stage == nil, self.liveSheet != nil {
            page = self.liveSheet?.sketchPage(page, canvas: CGSize(width: scene.width, height: scene.height))
        }
        if let page, let shape = PaperShape(page) {
            let title = try builder.text(shape.title, at: .zero, font: InkFonts.label, size: 13, maxWidth: shape.rect.z - 24)
            let start = stage == nil ? timeline.first?.1.start ?? 0 : stageStart
            prepared.append((.paper(shape, title), InkTiming.Placement(index: -1, start: start, duration: 0.01), nil))
        }
        drawCurves = MarkReveal.curves(timeline)
        drawings = prepared.sorted { lhs, rhs in
            lhs.0.layer == rhs.0.layer ? lhs.1.index < rhs.1.index : lhs.0.layer < rhs.0.layer
        }
        buffer.commit()
        buffer.waitUntilCompleted()
        if let error = buffer.error { throw error }
    }

    static func page(scene: InkScene, ink: CGRect, tiles: BackdropTiles?, tone: Double?) -> Mark? {
        let canvas = CGSize(width: scene.width, height: scene.height)
        var page = Mark(kind: "card", duration: 0, advance: 0)
        page.style = "window"
        let body: CGRect
        if let stage = scene.stage {
            guard stage.frameless == true, stage.backing == "light", let rect = stage.rect else { return nil }
            body = rect
            page.text = stage.title ?? "3D model"
        } else {
            guard !ink.isNull, !ink.isEmpty else { return nil }
            let marks = scene.beats.flatMap { $0.marks }
            guard !marks.contains(where: { ["point", "tag", "ring", "capsule", "marquee", "highlight", "underline", "card"].contains($0.kind) }),
                  let first = marks.first(where: { ["curve", "circle", "ellipse", "rect", "line", "arrow"].contains($0.kind) }) else { return nil }
            let busy = (tiles?.busyShare(in: ink, canvas: canvas) ?? 0) >= BackdropTiles.busyShare
            let background = tiles?.luminance(in: ink, canvas: canvas) ?? tone
            if !busy {
                guard let background else { return nil }
                let colors = marks.compactMap { InkColor.parse($0.color ?? $0.tint) }
                let matching = colors.filter { abs(Double(InkColor.luminance($0)) - background) < ModelTone.mergeGap }
                guard !colors.isEmpty, Double(matching.count) >= ModelTone.mergeShare * Double(colors.count) else { return nil }
            }
            let diagram = marks.contains { $0.kind == "rect" || $0.kind == "arrow" }
            page.board = diagram ? "grid" : "dot"
            page.text = first.text ?? (diagram ? "diagram" : "sketch")
            body = ink.insetBy(dx: -30, dy: -26)
        }
        let header = CGFloat(PaperShape.windowHeaderHeight)
        var rect = body.insetBy(dx: -8, dy: -8)
        rect.origin.y -= header
        rect.size.height += header
        page.rect = rect.intersection(CGRect(origin: .zero, size: canvas).insetBy(dx: 6, dy: 6)).integral
        return page
    }

    /// Draw the full-canvas ink into a BGRA8 pass without depth. Use InkLiveCompositor for window cards. Stage projections override static
    /// snapshot anchors. Missing entries hide chips for parts yet to appear.
    public func encode(at time: Double, on encoder: MTLRenderCommandEncoder, backdrop: InkBackdrop,
                       projectedParts: [Int: CGPoint]? = nil) {
        drawLayers(.all, at: time, on: encoder, backdrop: backdrop, projectedParts: projectedParts)
    }

    func drawLayers(_ layers: InkLayers, at time: Double, on encoder: MTLRenderCommandEncoder,
                    backdrop: InkBackdrop, projectedParts: [Int: CGPoint]? = nil,
                    labelInputs: LabelStageInputs? = nil, window: InkWindow? = nil) {
        guard time.isFinite else { return }
        let surface = window?.surface ?? canvasSurface
        let cards = drawings.compactMap { entry -> SIMD4<Float>? in
            guard entry.window == window?.index, time >= entry.timing.start,
                  case .paper(let shape, _) = entry.drawing, shape.isCard else { return nil }
            return shape.rect
        } + (window == nil ? lightCard.map { [SIMD4(Float($0.minX), Float($0.minY), Float($0.width), Float($0.height))] } ?? [] : [])
        let onPaper = window == nil && drawings.first?.timing.index == -1 && !cards.isEmpty
        let (notes, _) = layers == .cards ? ([:], []) : notePlacements(time: time, group: window?.index, surface: surface,
                                                                       inputs: labelInputs ?? projectedParts.map(Self.inputs))
        for (index, entry) in drawings.enumerated() where entry.window == window?.index {
            let (drawing, timing) = (entry.drawing, entry.timing)
            if layers == .cards && drawing.layer != 0 || layers == .content && drawing.layer == 0 { continue }
            guard time >= timing.start else { continue }
            // The mark's own draw-on curve (capsule, underline, ring, marquee) shapes the reveal along the stroke.
            var curve: MarkDrawOn.Curve?
            switch drawing {
            case .stroke, .dash: curve = drawCurves[timing.index]
            default: break
            }
            let progress = MarkReveal.fraction(curve, time: time, start: timing.start, duration: timing.duration)
            guard progress > 0 || (drawing.layer == 0 && window != nil) else { continue }
            switch drawing {
            case .paper(let shape, let title):
                let isWindow = shape.kind == .window
                draw(shape, progress: isWindow ? 1 : progress, surface: surface, on: encoder)
                if let title {
                    let x = isWindow ? (shape.rect.z - title.rect.z) / 2 : 12
                    let origin = InkPoint(shape.rect.x + x, shape.rect.y + (shape.headerHeight - title.rect.w) / 2)
                    let color = isWindow ? PaperShape.windowTitle : SIMD4(0.13, 0.16, 0.20, progress)
                    draw(title, at: origin, color: color, progress: 1, surface: surface, on: encoder)
                }
            case .stroke(let map, let halo, let style, let explicit, let opacity):
                let defaultInk = adaptive(map.rect, backdrop: backdrop, cards: cards)
                var color = explicit ?? defaultInk
                if onPaper && halo != nil && InkColor.luminance(color) > 0.78 { color = InkColor.dark }
                color.w *= opacity
                let renderedStyle = style == .multiplySwipe && defaultInk == InkColor.light ? PaperInk.swipe : style
                if renderedStyle == .swipe { color.w *= 0.60 }
                if let halo, !onPaper {
                    let keyline = InkColor.luminance(color) > 0.55
                        ? SIMD4<Float>(0.025, 0.04, 0.07, 0.60 * color.w)
                        : SIMD4<Float>(1, 1, 1, 0.48 * color.w)
                    draw(halo, color: keyline, progress: progress, surface: surface, on: encoder)
                }
                draw(map, color: color, progress: progress, style: renderedStyle, surface: surface, on: encoder)
            case .dash(let map, let length, let radius, let animated, let accent, let explicit):
                let ink = adaptive(map.rect, backdrop: backdrop, cards: cards)
                let color = accent ? (guideAccent ?? (ink == InkColor.light ? InkColor.guideAmber : InkColor.guideBlue)) : (explicit ?? ink)
                let elapsed = max(0, time - timing.start)
                let phase = animated ? Float((elapsed * MarkDrawOn.dashSpeed).truncatingRemainder(dividingBy: 12)) : 0
                draw(map, color: color, progress: progress, dash: SIMD4(length, phase, radius, accent ? 1 : 0),
                     surface: surface, on: encoder)
            case .tag(let map, let at, let origin):
                drawTag(map, at: at, origin: origin, elapsed: Float(time - timing.start), surface: surface, on: encoder)
            case .text(let map, let explicit, let opacity):
                var color = explicit ?? adaptive(map.rect, backdrop: backdrop, cards: cards)
                if onPaper && InkColor.luminance(color) > 0.72 { color = InkColor.dark }
                color.w *= opacity
                draw(map, color: color, progress: progress, surface: surface, on: encoder)
            case .note(let map, let ink, _, let part, let text):
                guard let placed = notes[index] else { continue }
                // A frameless model sits on the real screen: the label ink follows that screen, white on dark and dark on light.
                // Judged where the label is placed, not where its text was first laid out.
                let at = SIMD4(placed.origin.x, placed.origin.y, placed.size.x, placed.size.y)
                let noteInk = framelessStage ? adaptive(at, backdrop: backdrop, cards: cards) : ink
                drawNote(map, ink: noteInk, characters: text.count, placed: placed, elapsed: time - noteStart(timing.start, part: part),
                         surface: surface, on: encoder)
            case .label(let map, let ink, let position, let fallback, let part, let handwritten):
                let anchor: InkPoint?
                if let part, let projectedParts {
                    anchor = projectedParts[part].flatMap(Geometry.point)
                } else {
                    anchor = fallback
                }
                guard let anchor else { continue }
                drawLabel(map, ink: ink, requested: position, anchor: anchor, handwritten: handwritten,
                          progress: progress, surface: surface, on: encoder)
            }
        }
    }

    func drawBackdrop(_ texture: MTLTexture, rect: CGRect? = nil, opacity: Float = 1, surface: InkSurface? = nil,
                      on encoder: MTLRenderCommandEncoder) {
        let r = rect.map { SIMD4(Float($0.minX), Float($0.minY), Float($0.width), Float($0.height)) }
            ?? SIMD4(0, 0, canvas.x, canvas.y)
        var quad = (surface ?? canvasSurface).quad(r, progress: opacity)
        encoder.setRenderPipelineState(backgroundPipeline)
        encoder.setVertexBytes(&quad, length: MemoryLayout<CompUniforms>.stride, index: 0)
        encoder.setFragmentBytes(&quad, length: MemoryLayout<CompUniforms>.stride, index: 0)
        encoder.setFragmentTexture(texture, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
    }

    private func adaptive(_ rect: SIMD4<Float>, backdrop: InkBackdrop, cards: [SIMD4<Float>]) -> SIMD4<Float> {
        let center = InkPoint(rect.x + rect.z / 2, rect.y + rect.w / 2)
        if cards.contains(where: { center.x >= $0.x && center.x <= $0.x + $0.z
                                 && center.y >= $0.y && center.y <= $0.y + $0.w }) { return InkColor.dark }
        return InkColor.adapt(backdrop.luminance(in: rect, canvas: canvas))
    }

    private func draw(_ shape: PaperShape, progress: Float, surface: InkSurface, on encoder: MTLRenderCommandEncoder) {
        let padding = shape.kind == .window ? InkWindow.padding : PaperPass.shapePadding
        let r = shape.rect + SIMD4(-padding, -padding, 2 * padding, 2 * padding)
        var quad = surface.quad(r, progress: progress)
        let finish: Float = shape.kind == .dot ? 0.25 : 0.35
        paper.draw(shape, paperTint: shape.kind == .card ? guidePaperTint : nil,
                   elapsed: progress * finish, scale: scale, quad: &quad, encoder: encoder)
    }

    private func draw(_ map: InkMap, at origin: InkPoint? = nil, color: SIMD4<Float>, progress: Float,
                      style: PaperInk = .plain, zoom: Float = 1, dash: SIMD4<Float> = .zero, surface: InkSurface, on encoder: MTLRenderCommandEncoder) {
        let at = origin ?? InkPoint(map.rect.x, map.rect.y)
        var quad = surface.quad(SIMD4(at.x, at.y, map.rect.z * zoom, map.rect.w * zoom), color: color, progress: progress)
        quad.dashLength = dash.x
        quad.dashPhase = dash.y
        quad.dashRadius = dash.z
        quad.dashKeyline = dash.w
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

    private func drawTag(_ map: InkMap, at: InkPoint, origin placed: InkPoint?, elapsed: Float, surface: InkSurface,
                         on encoder: MTLRenderCommandEncoder) {
        // The tag pops as a spring: scale 0.7 up through 1.04 to 1 in 0.25 s while it fades in (MarkDrawOn).
        let progress = Float(MarkDrawOn.tagOpacity(elapsed: Double(elapsed)))
        let zoom = Float(MarkDrawOn.tagScale(elapsed: Double(elapsed)))
        let padding = InkPoint(11, 5)
        let size = InkPoint(map.rect.z, map.rect.w) + padding * 2
        let bounds = surface.labelBounds
        let lo = InkPoint(Float(bounds.minX), Float(bounds.minY)) + 6
        let hi = InkPoint(Float(bounds.maxX), Float(bounds.maxY)) - size - 6
        let requested = at - InkPoint(size.x / 2, size.y + 40)
        let base = simd_min(simd_max(placed ?? requested, lo), simd_max(lo, hi))
        let origin = base + size * (1 - zoom) / 2
        let chip = PaperShape(chip: SIMD4(origin.x, origin.y, size.x * zoom, size.y * zoom), color: InkColor.guideAmber)
        draw(chip, progress: progress, surface: surface, on: encoder)
        var ink = InkColor.dark
        ink.w = progress
        draw(map, at: origin + padding * zoom, color: ink, progress: 1, zoom: zoom, surface: surface, on: encoder)
    }

    /// Label inputs from bare projected points (the public encode path): nothing is known to be occluded.
    static func inputs(_ projected: [Int: CGPoint]) -> LabelStageInputs {
        LabelStageInputs(anchors: projected.mapValues { LabelAnchor(point: $0, occluded: false) }, silhouette: nil) { _, _ in nil }
    }

    /// Lays out every default (handwritten) 3D label of one window group for this frame, and returns the headings and other text
    /// they have to stay clear of.
    func notePlacements(time: Double, group: Int?, surface: InkSurface,
                        inputs: LabelStageInputs?, layout: Bool = true) -> ([Int: LabelPlacement], [CGRect]) {
        var requests: [LabelRequest] = []
        var fallback: [Int: InkPoint] = [:]
        var obstacles: [CGRect] = []
        for (index, entry) in drawings.enumerated() where entry.window == group && time >= entry.timing.start {
            switch entry.drawing {
            case .note(let map, _, let anchor, let part, _):
                // A label waits until its part has grown in.
                let start = noteStart(entry.timing.start, part: part)
                guard time >= start else { continue }
                requests.append(LabelRequest(key: index, part: part ?? -1, size: InkPoint(map.rect.z, map.rect.w), start: start))
                if let anchor { fallback[index] = anchor }
            case .text(let map, _, _):
                obstacles.append(CGRect(x: Double(map.rect.x), y: Double(map.rect.y), width: Double(map.rect.z), height: Double(map.rect.w)))
            case .paper(let shape, let title?):
                let isWindow = shape.kind == .window
                let x = isWindow ? (shape.rect.z - title.rect.z) / 2 : 12
                obstacles.append(CGRect(x: Double(shape.rect.x + x), y: Double(shape.rect.y + (shape.headerHeight - title.rect.w) / 2),
                                        width: Double(title.rect.z), height: Double(title.rect.w)))
            default: break
            }
        }
        guard layout, !requests.isEmpty else { return ([:], obstacles) }
        let placements = labelLayouts.layout(for: group).update(time: time, requests: requests, inputs: inputs,
                                                                fallbackAnchors: fallback, bounds: group == nil ? (lightCard ?? surface.labelBounds) : surface.labelBounds,
                                                                obstacles: obstacles)
        return (placements, obstacles)
    }

    /// When a default label really starts: its time in the script, but not before its part has finished growing.
    func noteStart(_ start: Double, part: Int?) -> Double {
        guard stageRenderer != nil else { return start }
        let origin = max(stageStart, windows.first { $0.index == stageWindow }?.start ?? stageStart)
        return StageEntry.labelStart(requested: start, stageOrigin: origin, partID: part)
    }

    /// Where each revealed 3D part is on the canvas at `time` (parts not yet grown in are left out): the guide flies to each new one.
    public func partPoints(at time: Double) -> [Int: CGPoint] {
        guard let stageRenderer, let rect = stageRect, time >= stageStart else { return [:] }
        return stageRenderer.projectedParts(at: time - stageStart, canvas: rect.size).mapValues { CGPoint(x: rect.minX + $0.x, y: rect.minY + $0.y) }
    }

    static func clearOfArrows(_ label: CGRect, arrows: [(CGPoint, CGPoint)], busy: [CGRect], canvas: CGRect) -> CGRect {
        func touches(_ rect: CGRect) -> Bool {
            let r = rect.insetBy(dx: -6, dy: -6)
            return arrows.contains { a, b in
                guard max(a.x, b.x) >= r.minX, min(a.x, b.x) <= r.maxX,
                      max(a.y, b.y) >= r.minY, min(a.y, b.y) <= r.maxY else { return false }
                // Project the rectangle onto the normal of the connector.
                let dx = b.x - a.x, dy = b.y - a.y
                let offset = (r.midX - a.x) * dy - (r.midY - a.y) * dx
                return abs(offset) * 2 <= abs(dy) * r.width + abs(dx) * r.height
            }
        }
        guard touches(label) else { return label }
        for distance in stride(from: CGFloat(12), through: 96, by: 12) {
            for (x, y) in [(0, -distance), (0, distance), (-distance, 0), (distance, 0)] {
                let candidate = label.offsetBy(dx: x, dy: y)
                if canvas.contains(candidate), !touches(candidate), !busy.contains(where: candidate.intersects) { return candidate }
            }
        }
        return label
    }

    /// How far to move a word so it sits cleanly: a word that starts or is centred inside a box (the model writes a box's word at
    /// its middle, so it runs off to the right) goes to the middle of the smallest such box, when it fits with 8 points to spare;
    /// a word crossing the edge of a box it is not in moves just above or below that box. Zero otherwise.
    static func clearOfEdges(_ text: CGRect, boxes: [CGRect]) -> InkPoint {
        let pad: CGFloat = 8
        let start = CGPoint(x: text.minX + 1, y: text.midY), mid = CGPoint(x: text.midX, y: text.midY)
        if let box = boxes.filter({ ($0.contains(start) || $0.contains(mid)) && text.width <= $0.width - 2 * pad && text.height <= $0.height - 2 * pad })
            .min(by: { $0.width * $0.height < $1.width * $1.height }) {
            // Keep inset headings above the contents of a diagram panel.
            if box.insetBy(dx: pad, dy: pad).contains(text), text.maxY <= box.minY + box.height / 3 { return .zero }
            return InkPoint(Float(box.midX - text.midX), Float(box.midY - text.midY))
        }
        guard let box = boxes.first(where: { $0.intersects(text) && !$0.insetBy(dx: 3, dy: 3).contains(text) && !text.contains($0) }) else { return .zero }
        let dy = mid.y < box.midY ? box.minY - 6 - text.maxY : box.maxY + 6 - text.minY
        return InkPoint(0, Float(dy))
    }

    /// What the default labels would look like at `time`, without drawing: used by the spin-stability test.
    public func labelDebug(at time: Double) -> [LabelDebug] {
        guard time.isFinite else { return [] }
        let group = stageWindow
        let surface = windows.first { $0.index == group }?.surface ?? canvasSurface
        let (placements, _) = notePlacements(time: time, group: group, surface: surface, inputs: stageLabelInputs(at: time))
        return placements.keys.sorted().compactMap { key -> LabelDebug? in
            guard let p = placements[key], case .note(_, _, _, let part, let text) = drawings[key].drawing else { return nil }
            return LabelDebug(text: text, part: part ?? -1, isLeft: p.side == .left, rect: p.rect,
                              anchor: CGPoint(x: Double(p.anchor.x), y: Double(p.anchor.y)), attach: CGPoint(x: Double(p.attach.x), y: Double(p.attach.y)),
                              alpha: p.alpha, occluded: p.occluded)
        }
    }

    /// Headings and other text the labels avoid at `time`, in canvas points.
    public func labelObstacles(at time: Double) -> [CGRect] {
        let group = stageWindow
        let surface = windows.first { $0.index == group }?.surface ?? canvasSurface
        return notePlacements(time: time, group: group, surface: surface, inputs: nil, layout: false).1
    }

    private func drawNote(_ map: InkMap, ink: SIMD4<Float>, characters: Int, placed: LabelPlacement, elapsed: Double, surface: InkSurface,
                          on encoder: MTLRenderCommandEncoder) {
        let write = LabelWriteOn.state(elapsed: elapsed, characters: characters)
        guard write.leaderProgress > 0 else { return }
        let alpha = placed.alpha
        let anchor = placed.anchor
        var reach = placed.attach - anchor
        let length = simd_length(reach)
        // The settle pushes the end a point or two past the label edge and back.
        if length > 1e-3 { reach *= (length + write.leaderOvershoot * (write.leaderProgress >= 1 ? 1 : 0)) / length }
        let end = anchor + reach * write.leaderProgress
        let lineLo = simd_min(anchor, end) - 5
        let extent = simd_max(anchor, end) - lineLo + 5
        var quad = surface.quad(SIMD4(lineLo.x, lineLo.y, extent.x, extent.y), progress: 1)
        var leader = InkLeaderUniforms(start: anchor, end: end, color: SIMD4(ink.x, ink.y, ink.z, ink.w * alpha))
        encoder.setRenderPipelineState(leaderPipeline)
        encoder.setVertexBytes(&quad, length: MemoryLayout<CompUniforms>.stride, index: 0)
        encoder.setFragmentBytes(&quad, length: MemoryLayout<CompUniforms>.stride, index: 0)
        encoder.setFragmentBytes(&leader, length: MemoryLayout<InkLeaderUniforms>.stride, index: 1)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        guard write.visibleCharacters > 0 else { return }
        let unit = Float(1.0 / Double(max(1, characters)))
        let fraction = Float(min(1, write.visibleCharacters / Double(max(1, characters))))
        var text = surface.quad(SIMD4(placed.origin.x, placed.origin.y, map.rect.z, map.rect.w),
                                color: SIMD4(ink.x, ink.y, ink.z, ink.w * alpha), progress: fraction)
        var pen = SIMD3<Float>(fraction, 2 * unit, write.penStrength)
        encoder.setRenderPipelineState(notePipeline)
        encoder.setVertexBytes(&text, length: MemoryLayout<CompUniforms>.stride, index: 0)
        encoder.setFragmentBytes(&text, length: MemoryLayout<CompUniforms>.stride, index: 0)
        encoder.setFragmentBytes(&pen, length: MemoryLayout<SIMD3<Float>>.stride, index: 1)
        encoder.setFragmentTexture(map.texture, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
    }

    private func drawLabel(_ map: InkMap, ink: SIMD4<Float>, requested: InkPoint?, anchor: InkPoint,
                           handwritten: Bool, progress: Float, surface: InkSurface, on encoder: MTLRenderCommandEncoder) {
        let padding = handwritten ? InkPoint(2, 1) : InkLabelChip.padding
        let size = InkPoint(map.rect.z, map.rect.w) + 2 * padding
        let bounds = surface.labelBounds
        let lo = InkPoint(Float(bounds.minX), Float(bounds.minY)) + 8
        let hi = InkPoint(Float(bounds.maxX), Float(bounds.maxY)) - size - 8
        let defaultX = anchor.x < Float(bounds.midX) ? anchor.x - 45 - size.x : anchor.x + 45
        let preferred = requested ?? InkPoint(defaultX, anchor.y - 36)
        let origin = simd_min(simd_max(preferred, lo), simd_max(hi, lo))
        let attach = simd_min(simd_max(anchor, origin + 4), origin + size - 4)
        let end = anchor + (attach - anchor) * progress
        let lineLo = simd_min(anchor, end) - 5
        let extent = simd_max(anchor, end) - lineLo + 5
        var quad = surface.quad(SIMD4(lineLo.x, lineLo.y, extent.x, extent.y), progress: progress)
        var leader = InkLeaderUniforms(start: anchor, end: end, color: SIMD4(ink.x, ink.y, ink.z, ink.w * progress))
        encoder.setRenderPipelineState(leaderPipeline)
        encoder.setVertexBytes(&quad, length: MemoryLayout<CompUniforms>.stride, index: 0)
        encoder.setFragmentBytes(&quad, length: MemoryLayout<CompUniforms>.stride, index: 0)
        encoder.setFragmentBytes(&leader, length: MemoryLayout<InkLeaderUniforms>.stride, index: 1)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        if handwritten {
            draw(map, at: origin + padding, color: leader.color, progress: progress, surface: surface, on: encoder)
        } else {
            draw(PaperShape(chip: SIMD4(origin.x, origin.y, size.x, size.y), color: ink), progress: progress,
                 surface: surface, on: encoder)
            draw(map, at: origin + padding + InkPoint(0, 0.8), color: SIMD4(0.12, 0.13, 0.18, 0.45 * progress),
                 progress: 1, surface: surface, on: encoder)
            draw(map, at: origin + padding, color: SIMD4(1, 1, 1, progress), progress: 1, surface: surface, on: encoder)
        }
    }
}


/// One placed default label, for headless checks.
public struct LabelDebug {
    public let text: String
    public let part: Int
    public let isLeft: Bool
    public let rect: CGRect
    public let anchor: CGPoint
    public let attach: CGPoint
    public let alpha: Float
    public let occluded: Bool
}
