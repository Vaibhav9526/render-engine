import Foundation

public enum PaperBoard: String, Codable {
    case plain, grid, dot

    var shaderValue: UInt32 {
        switch self {
        case .plain: return 0
        case .grid: return 1
        case .dot: return 2
        }
    }
}

public enum PaperTint: String, Codable {
    case gold, blue, red, green

    var color: RGBA {
        switch self {
        case .gold: return RGBA(hex: "#FEEA3D", alpha: 0.12)
        case .blue: return RGBA(hex: "#0F7FFF", alpha: 0.08)
        case .red: return RGBA(hex: "#FF5A4C", alpha: 0.08)
        case .green: return RGBA(hex: "#26C281", alpha: 0.10)
        }
    }
}

public enum InkTool: String, Codable {
    case marker, pencil

    var width: Float { self == .marker ? 8 : 1.8 }
    var opacity: Float { self == .marker ? 0.9 : 0.85 }
}

public enum InkSurface: String, Codable {
    case sky
}

private extension RGBA {
    init(hex: String, alpha: Float) {
        self.init(hex: hex)
        a = alpha
    }
}

enum PaperInk {
    case plain, grain, swipe, multiplySwipe

    init(_ mark: Mark) {
        if mark.do == "highlight" {
            self = mark.surface == .sky ? .swipe : .multiplySwipe
        } else {
            self = mark.tool == .pencil ? .grain : .plain
        }
    }

    static func color(for mark: Mark) -> RGBA {
        let highlight = mark.do == "highlight"
        let fallback = highlight ? RGBA(r: 1, g: 0.86, b: 0.25, a: 1) : .ink
        var color = RGBA(hex: mark.color, fallback: fallback)
        let opacity: Float = highlight ? 0.72 : mark.tool?.opacity ?? 1
        color.a = mark.alpha.map { Float($0) } ?? color.a * opacity
        return color
    }
}

struct PaperShape {
    enum Kind: UInt32 { case card, fill, dot }

    static let headerHeight: Float = 28
    static let padding: Float = 24

    let kind: Kind
    let rect: SIMD4<Float>
    let radius: Float
    let base: RGBA
    let accent: RGBA
    let board: PaperBoard
    let wash: Bool
    let title: String

    var center: Point { Point(rect.x + rect.z / 2, rect.y + rect.w / 2) }
    var naturalDuration: Double {
        switch kind {
        case .card: return 0.45
        case .fill: return accent.a > 0 ? 0.53 : 0.35
        case .dot: return 0.25
        }
    }

    init?(_ mark: Mark) {
        let kind: Kind
        switch mark.do {
        case "card": kind = .card
        case "fill": kind = .fill
        case "dot": kind = .dot
        default: return nil
        }

        let rect: SIMD4<Float>
        if kind == .dot {
            guard let at = mark.at.flatMap(Geometry.point) else { return nil }
            let radius = Float(mark.r ?? 3)
            rect = SIMD4(at.x - radius, at.y - radius, 2 * radius, 2 * radius)
        } else if let values = mark.rect, values.count == 4 {
            rect = SIMD4(Float(values[0]), Float(values[1]), Float(values[2]), Float(values[3]))
        } else {
            guard let at = mark.at.flatMap(Geometry.point), let w = mark.w, let h = mark.h else { return nil }
            rect = SIMD4(at.x, at.y, Float(w), Float(h))
        }
        guard rect.x.isFinite, rect.y.isFinite, rect.z.isFinite, rect.w.isFinite,
              rect.z > 0, rect.w > 0 else { return nil }

        self.kind = kind
        self.rect = kind == .card ? SIMD4(max(2, rect.x), max(2, rect.y), rect.z, rect.w) : rect
        board = mark.board ?? .plain
        title = String((mark.text ?? "").prefix(60))
        wash = kind == .fill && mark.wash != false && rect.z * rect.w <= 60_000

        switch kind {
        case .card:
            radius = min(10, rect.z / 2, rect.w / 2)
            base = RGBA(hex: "#FAF5EA")
            var cursor = RGBA(hex: mark.color)
            cursor.a = 0.09
            accent = mark.tint?.color ?? cursor
        case .fill:
            radius = min(max(0, Float(mark.r ?? 0)), rect.z / 2, rect.w / 2)
            base = PaperInk.color(for: mark)
            accent = RGBA(hex: mark.outline, fallback: RGBA(r: 0, g: 0, b: 0, a: 0))
        case .dot:
            radius = rect.z / 2
            base = PaperInk.color(for: mark)
            accent = RGBA(r: 0, g: 0, b: 0, a: 0)
        }
    }
}

enum PaperLayer: Int, CaseIterable {
    case card, underlay, drawing, highlight, words

    init(_ mark: Mark) {
        switch mark.do {
        case "card": self = .card
        case "text": self = .words
        case _ where mark.underlay == true: self = .underlay
        case "highlight": self = .highlight
        default: self = .drawing
        }
    }
}
