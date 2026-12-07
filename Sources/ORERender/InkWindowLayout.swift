import CoreGraphics
import OREScene

struct InkWindow {
    let index: Int
    let card: Mark
    let shape: PaperShape
    let start: Double
    let originalBounds: CGRect?
    static let padding: Float = 16

    var bounds: CGRect {
        let r = shape.rect
        return CGRect(x: Double(r.x), y: Double(r.y), width: Double(r.z), height: Double(r.w))
    }

    var body: CGRect {
        let header = Double(shape.headerHeight)
        return CGRect(x: bounds.minX, y: bounds.minY + header, width: bounds.width, height: bounds.height - header)
    }

    var surface: InkSurface {
        let r = shape.rect
        return InkSurface(size: InkPoint(r.z, r.w) + 2 * Self.padding,
                          origin: InkPoint(r.x, r.y) - Self.padding, labelBounds: body)
    }

    func appearance(at time: Double) -> Float {
        StageEntry.cardProgress(elapsed: time - start)
    }

    func repositioned(_ original: Mark) -> Mark {
        guard let originalBounds, originalBounds != bounds else { return original }
        let header = Double(shape.headerHeight)
        let x = body.width / originalBounds.width
        let y = body.height / max(1, originalBounds.height - header)
        func position(_ p: CGPoint) -> CGPoint {
            CGPoint(x: body.minX + (p.x - originalBounds.minX) * x,
                    y: body.minY + (p.y - originalBounds.minY - header) * y)
        }
        var mark = original
        mark.at = mark.at.map(position)
        mark.anchor = mark.anchor.map(position)
        mark.points = mark.points?.map(position)
        mark.rect = mark.rect.map { CGRect(origin: position($0.origin), size: CGSize(width: $0.width * x, height: $0.height * y)) }
        mark.width = mark.width.map { $0 * x }
        mark.height = mark.height.map { $0 * y }
        return mark
    }
}

struct InkWindowLayout {
    let windows: [InkWindow]
    let cards: [Int: InkWindow]
    let ids: [String: Int]
    let host: Int?
    let stageRect: CGRect?

    init(timeline: [(Mark, InkTiming.Placement)], stage: StageScene?, aspect: CGFloat?, stageStart: Double,
         canvas: InkPoint) throws {
        let candidateCards = timeline.filter { $0.0.kind == "card" }
        let rect = stage?.rect
        let frameless = stage?.frameless == true && rect != nil
        let fits = stage?.fitSheet == true && !frameless
        let sourceHost: Int?
        if frameless {
            sourceHost = nil
        } else if let r = rect {
            guard [r.origin.x, r.origin.y].allSatisfy({ $0.isFinite && abs($0) <= 8_192 }),
                  (1...2_048).contains(r.size.width), (1...2_048).contains(r.size.height) else {
                throw InkError("Embedded stage rect needs finite coordinates and a size within 1...2048")
            }
            sourceHost = candidateCards.last { mark, _ in
                guard fits || mark.style == "window", let bounds = Self.rect(mark) else { return false }
                if let cardID = stage?.cardID { return mark.cardID == cardID }
                let center = CGPoint(x: r.midX, y: r.midY)
                return bounds.contains(center)
            }?.1.index
        } else {
            sourceHost = nil
        }
        let host: Int? = sourceHost ?? (fits && rect != nil ? -1 : nil)
        var windows: [InkWindow] = []
        var ids: [String: Int] = [:]
        let requested = rect ?? .zero

        func add(_ source: Mark, index: Int, start: Double, old: CGRect?) throws {
            var mark = source
            mark.style = "window"
            if fits && index == host {
                let size = CGSize(width: Double(canvas.x), height: Double(canvas.y))
                let anchor = old ?? requested
                let ratio = min(max(aspect ?? 1, 0.1), 10)
                let longSide = max(420, requested.width, requested.height) * 1.12
                let w = min(size.width * 0.7, max(420, longSide * min(1, ratio)))
                let h = min(size.height * 0.7, max(320, longSide * min(1, 1 / ratio) + 30))
                mark.rect = CGRect(x: min(max(0, anchor.midX - w / 2), size.width - w),
                                   y: min(max(0, anchor.midY - h / 2), size.height - h), width: w, height: h)
            }
            guard let shape = PaperShape(mark, whiteBody: index == host),
                  shape.rect.z <= canvas.x, shape.rect.w > PaperShape.windowHeaderHeight,
                  shape.rect.w <= canvas.y else {
                throw InkError("Window cards require positive dimensions within the canvas size")
            }
            if let id = mark.cardID {
                guard !id.isEmpty, ids[id] == nil else { throw InkError("Window card IDs must be unique") }
                ids[id] = index
            }
            windows.append(InkWindow(index: index, card: mark, shape: shape, start: start,
                                     originalBounds: fits && index == host ? old : nil))
        }

        for (mark, timing) in candidateCards where mark.style == "window" || timing.index == host {
            try add(mark, index: timing.index, start: timing.start, old: Self.rect(mark))
        }
        if host == -1 {
            var generated = Mark(kind: "card", text: stage?.title, duration: 0.45, advance: 0)
            generated.cardID = stage?.cardID
            try add(generated, index: -1, start: stageStart, old: nil)
        }
        let cards = Dictionary(uniqueKeysWithValues: windows.map { ($0.index, $0) })
        let body = host.flatMap { cards[$0]?.body }
        if let rect, !frameless {
            guard let body, fits || body.intersects(rect) else {
                throw InkError("Embedded stage rect must intersect its window body")
            }
        } else if stage?.cardID != nil {
            throw InkError("A stage with a card ID requires a rect")
        }
        self.windows = windows.sorted { $0.start == $1.start ? $0.index < $1.index : $0.start < $1.start }
        self.cards = cards
        self.ids = ids
        self.host = host
        stageRect = frameless ? rect : (fits ? body : rect)
    }

    /// Older streamed marks have no card ID. Starting inside a visible window associates them with its body.
    func window(for mark: Mark, at time: Double) -> Int? {
        guard mark.kind != "card", mark.kind != "stage3d",
              let point = mark.at ?? mark.points?.first ?? mark.rect.map({ CGPoint(x: $0.midX, y: $0.midY) })
        else { return nil }
        return windows.last { window in
            time >= window.start && (window.originalBounds ?? window.bounds).contains(point)
        }?.index
    }

    private static func rect(_ mark: Mark) -> CGRect? {
        guard let (p, w, h) = Geometry.rectangle(mark) else { return nil }
        return CGRect(x: Double(p.x), y: Double(p.y), width: Double(w), height: Double(h))
    }

}
