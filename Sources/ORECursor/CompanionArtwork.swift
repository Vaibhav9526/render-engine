import AppKit

enum CompanionArtwork {
    static func draw(_ frame: CompanionMotion.Frame, color: CompanionColor, tip: CGPoint, ghost: CGPoint, in context: CGContext) {
        let rgb = color.rawValue
        let accent = CGColor(srgbRed: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                             blue: CGFloat(rgb & 255) / 255, alpha: 1)
        func triangle(_ center: CGPoint, size: CGFloat, fill: CGColor) {
            let path = CGMutablePath()
            path.addLines(between: PenCursorStyle.triangle(center: center, size: size))
            path.closeSubpath()
            context.setFillColor(fill)
            context.addPath(path)
            context.fillPath()
        }
        context.saveGState()
        context.setAlpha(frame.opacity * (1 - frame.listening) * (1 - frame.thinking))
        let grey = PenCursorStyle.ghostColor
        triangle(ghost, size: PenCursorStyle.size * PenCursorStyle.ghostScale,
                 fill: CGColor(red: grey.r, green: grey.g, blue: grey.b, alpha: frame.ghostOpacity))
        if let flight = frame.flight {
            // In flight the body is the gooey blob; it merges into the triangle on landing (GooeyBody).
            context.setFillColor(accent)
            context.addPath(GooeyBody.path(GooeyBody.outline(center: tip, angle: flight.angle, speed: flight.speed,
                                                             merge: flight.merge)))
            context.fillPath()
        } else if frame.anchored {
            // A small tapered pen with its nose on the authored point and its body below the ink.
            let nib = CGMutablePath()
            nib.move(to: tip)
            nib.addQuadCurve(to: CGPoint(x: tip.x - 8, y: tip.y + 4), control: CGPoint(x: tip.x - 5, y: tip.y + 1))
            nib.addQuadCurve(to: CGPoint(x: tip.x - 4, y: tip.y + 11), control: CGPoint(x: tip.x - 11, y: tip.y + 10))
            nib.addQuadCurve(to: tip, control: CGPoint(x: tip.x - 1, y: tip.y + 7))
            nib.closeSubpath()
            context.setFillColor(accent)
            context.addPath(nib)
            context.fillPath()
        } else {
            triangle(tip, size: PenCursorStyle.size * 0.8 * frame.scale, fill: accent)
        }

        context.setFillColor(accent)
        context.setAlpha(frame.opacity * frame.listening)
        for index in -2...2 {
            let envelope = 1 - 0.18 * CGFloat(abs(index))
            let pulse = 0.8 + 0.2 * sin(frame.time * 18 + Double(index) * 1.35)
            let height = 3.5 + envelope * frame.level * pulse * 12
            let rect = CGRect(x: tip.x + 3 + CGFloat(index) * 4 - 1.1, y: tip.y - height / 2, width: 2.2, height: height)
            context.addPath(CGPath(roundedRect: rect, cornerWidth: 1.1, cornerHeight: 1.1, transform: nil))
            context.fillPath()
        }
        for index in 0..<3 {
            let phase = frame.time * 7 - Double(index) * 2 * .pi / 3
            let radius = 4.5 + 1.9 * sin(frame.time * 5)
            let dot = 3.1 + 0.8 * (1 + cos(phase)) / 2
            context.setAlpha(frame.opacity * frame.thinking * (0.7 + 0.3 * cos(phase)))
            context.fillEllipse(in: CGRect(x: tip.x + radius * cos(phase) - dot / 2,
                                           y: tip.y + radius * sin(phase) - dot / 2, width: dot, height: dot))
        }
        context.restoreGState()
    }
}
