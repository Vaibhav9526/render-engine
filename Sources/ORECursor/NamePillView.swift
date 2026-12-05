import AppKit
import CoreText

/// A landed point cue and its pill in the companion panel's flipped coordinates.
public struct NamePillCue: Equatable {
    let beat: Int
    let index: Int
    let pill: NamePill
    let rect: CGRect
    let display: CGRect

    public init(beat: Int, index: Int, pill: NamePill, rect: CGRect, display: CGRect) {
        self.beat = beat
        self.index = index
        self.pill = pill
        self.rect = rect
        self.display = display
    }
}

struct NamePillMotion {
    struct Frame {
        let cue: NamePillCue
        let color: CompanionColor
        let scale: CGFloat
        let opacity: CGFloat

        var dirtyRect: CGRect { cue.rect.insetBy(dx: -2, dy: -3) }
    }

    private var frame: Frame?
    private var appearedAt: TimeInterval = 0
    private var departedAt: TimeInterval?
    private var departureOpacity: CGFloat = 0

    mutating func step(_ cue: NamePillCue?, color: CompanionColor, now: TimeInterval) -> Frame? {
        if let cue {
            if frame?.cue.beat != cue.beat || frame?.cue.index != cue.index || departedAt != nil {
                appearedAt = now
            }
            departedAt = nil
            let t = min(1, max(0, (now - appearedAt) / 0.16))
            let pop = 1 - pow(1 - t, 3)
            frame = Frame(cue: cue, color: color, scale: 0.68 + 0.32 * pop, opacity: min(1, 0.45 + t * 3))
        } else if let previous = frame {
            if departedAt == nil {
                departedAt = now
                departureOpacity = previous.opacity
            }
            let progress = min(1, max(0, (now - (departedAt ?? now)) / 0.18))
            frame = progress < 1 && departureOpacity > 0
                ? Frame(cue: previous.cue, color: previous.color, scale: previous.scale, opacity: departureOpacity * (1 - progress))
                : nil
        }
        return frame
    }
}

enum NamePillView {
    static func draw(_ frame: NamePillMotion.Frame, in context: CGContext) {
        let body = frame.cue.rect
        context.saveGState()
        context.translateBy(x: body.midX, y: body.midY)
        context.scaleBy(x: frame.scale, y: frame.scale)
        context.translateBy(x: -body.midX, y: -body.midY)
        context.setAlpha(frame.opacity)
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        let outline = capsule(body)
        for (index, layer) in frame.cue.pill.layers(in: body, color: frame.color).enumerated() {
            context.saveGState()
            if index >= 2 {
                context.addPath(outline)
                context.clip()
            }
            context.addPath(capsule(layer.rect, radius: layer.cornerRadius))
            context.setAlpha(layer.opacity)
            if layer.colors.count == 1 {
                context.setFillColor(rgb(layer.colors[0]))
                context.fillPath()
            } else {
                let colors = layer.colors.enumerated().map { index, value in
                    rgb(value, alpha: index == layer.colors.count - 1 ? layer.endOpacity : 1)
                }
                if let gradient = CGGradient(colorsSpace: nil, colors: colors as CFArray, locations: nil) {
                    context.clip()
                    context.drawLinearGradient(gradient, start: CGPoint(x: body.midX, y: layer.rect.minY),
                                               end: CGPoint(x: body.midX, y: layer.rect.maxY), options: [])
                }
            }
            context.restoreGState()
        }

        let font = NSFont.systemFont(ofSize: NamePill.fontSize, weight: .semibold)
        let text = NSAttributedString(string: frame.cue.pill.text, attributes: [
            .font: font, NSAttributedString.Key(kCTForegroundColorAttributeName as String): rgb(0x15171C),
        ])
        let line = CTLineCreateWithAttributedString(text)
        var ascent: CGFloat = 0, descent: CGFloat = 0
        let width = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
        let fit = min(1, (body.width - 8) / max(1, width))
        context.translateBy(x: body.midX - width * fit / 2, y: body.midY + (ascent - descent) / 2)
        context.scaleBy(x: fit, y: -1)
        context.textMatrix = .identity
        context.textPosition = .zero
        CTLineDraw(line, context)
        context.endTransparencyLayer()
        context.restoreGState()
    }

    private static func capsule(_ rect: CGRect, radius: CGFloat? = nil) -> CGPath {
        let corner = min(radius ?? rect.height / 2, rect.width / 2, rect.height / 2)
        return CGPath(roundedRect: rect, cornerWidth: corner, cornerHeight: corner, transform: nil)
    }

    private static func rgb(_ rgb: UInt32, alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                blue: CGFloat(rgb & 255) / 255, alpha: alpha)
    }
}
