import OREScene
import simd

enum InkColor {
    static let dark = SIMD4<Float>(0.10, 0.11, 0.14, 1)
    static let light = SIMD4<Float>(0.97, 0.95, 0.91, 1)
    static let guideAmber = parse("#E8A33A")!
    static let guideBlue = parse("#2F6BFF")!

    static func parse(_ source: String?) -> SIMD4<Float>? {
        guard let source, source.first == "#", [7, 9].contains(source.count),
              let hex = UInt32(source.dropFirst(), radix: 16) else { return nil }
        let rgba = source.count == 7 ? (hex << 8) | 255 : hex
        return SIMD4(Float((rgba >> 24) & 255), Float((rgba >> 16) & 255),
                     Float((rgba >> 8) & 255), Float(rgba & 255)) / 255
    }

    static func luminance(_ color: SIMD4<Float>) -> Float {
        simd_dot(SIMD3(color.x, color.y, color.z), SIMD3(0.2126, 0.7152, 0.0722))
    }

    static func adapt(_ luma: Float) -> SIMD4<Float> { luma < 0.48 ? light : dark }
}

enum PaperInk {
    case plain, grain, swipe, multiplySwipe

    init(_ mark: Mark) {
        if mark.kind == "highlight" {
            self = .multiplySwipe
        } else {
            self = mark.tool == "pencil" ? .grain : .plain
        }
    }
}

struct PaperShape {
    enum Kind: UInt32 { case card, fill, dot, chip, window }
    static let headerHeight: Float = 28
    static let windowHeaderHeight: Float = 30
    static let windowTitle = InkColor.parse("#8A93A3")!
    var isCard: Bool { kind == .card || kind == .window }
    var headerHeight: Float {
        if kind == .window { return min(Self.windowHeaderHeight, rect.w) }
        return title.isEmpty ? 0 : Self.headerHeight
    }
    let kind: Kind
    let rect: SIMD4<Float>
    let radius: Float
    let base: SIMD4<Float>
    let accent: SIMD4<Float>
    let board: UInt32
    let wash: Bool
    let title: String

    init?(_ mark: Mark, whiteBody: Bool = false) {
        let kind: Kind
        switch mark.kind {
        case "card": kind = mark.style == "window" ? .window : .card
        case "fill", "wash": kind = .fill
        case "dot": kind = .dot
        default: return nil
        }
        let rect: SIMD4<Float>
        if kind == .dot {
            guard let center = mark.at.flatMap(Geometry.point) else { return nil }
            let radius = Float(mark.radius ?? 3)
            guard (0.1...256).contains(radius) else { return nil }
            rect = SIMD4(center.x - radius, center.y - radius, 2 * radius, 2 * radius)
        } else {
            guard let (origin, width, height) = Geometry.rectangle(mark) else { return nil }
            rect = SIMD4(origin.x, origin.y, width, height)
        }
        self.kind = kind
        self.rect = rect
        let isCard = kind == .card || kind == .window
        let defaultRadius: Float = isCard ? 10 : (kind == .dot ? rect.z / 2 : 0)
        self.radius = min(max(0, Float(mark.radius ?? Double(defaultRadius))), rect.z / 2, rect.w / 2)
        title = isCard ? String((mark.text ?? "").prefix(60)) : ""
        board = mark.board == "grid" ? 1 : (mark.board == "dot" ? 2 : 0)
        wash = kind == .fill
        if kind == .window {
            base = whiteBody ? SIMD4(repeating: 1) : InkColor.parse("#EEF1F6")!
            accent = InkColor.parse("#C9D0DC")!
        } else if kind == .card {
            base = SIMD4(0.98, 0.96, 0.92, 1)
            accent = Self.headerTint(mark.tint ?? mark.color)
        } else {
            var fill = InkColor.parse(mark.color) ?? (kind == .fill ? SIMD4(0.45, 0.65, 0.85, 0.28) : InkColor.dark)
            fill.w = mark.alpha.map { Float($0) } ?? fill.w
            base = fill
            accent = .zero
        }
    }

    init(chip rect: SIMD4<Float>, color: SIMD4<Float>) {
        self.kind = .chip
        self.rect = rect
        self.radius = 10
        self.base = color
        self.accent = .zero
        self.board = 0
        self.wash = false
        self.title = ""
    }

    private static func headerTint(_ source: String?) -> SIMD4<Float> {
        let name = source ?? "blue"
        let values: [String: SIMD4<Float>] = [
            "gold": SIMD4(1, 0.82, 0.30, 0.32), "blue": SIMD4(0.32, 0.60, 0.93, 0.26),
            "red": SIMD4(0.98, 0.42, 0.38, 0.22), "green": SIMD4(0.31, 0.73, 0.53, 0.23)
        ]
        if let tint = values[name] { return tint }
        if var tint = InkColor.parse(name) {
            tint.w *= 0.3
            return tint
        }
        return values["blue"]!
    }
}

enum InkLabelChip {
    static let palette = ["#2D6CDF", "#2A9D6F", "#E8A33A", "#E5483C"]
    static let padding = InkPoint(10, 6)

    static func text(_ title: String, number: Int) -> String { "\(number) · \(title)" }
    static func fill(_ explicit: String?, index: Int) -> SIMD4<Float> {
        var color = InkColor.parse(explicit) ?? InkColor.parse(palette[index % palette.count]) ?? InkColor.dark
        color.w = 1
        return color
    }
}
