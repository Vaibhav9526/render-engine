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
        context.setAlpha(frame.opacity * (1 - frame.listening))
        let grey = PenCursorStyle.ghostColor
        triangle(ghost, size: PenCursorStyle.size * PenCursorStyle.ghostScale,
                 fill: CGColor(red: grey.r, green: grey.g, blue: grey.b, alpha: frame.ghostOpacity))
        if let flight = frame.flight {
            // In flight the body is the gooey blob; it merges into the triangle on landing (GooeyBody).
            context.setFillColor(accent)
            context.addPath(GooeyBody.path(GooeyBody.outline(center: tip, angle: flight.angle, speed: flight.speed,
                                                             merge: flight.merge)))
            context.fillPath()
        } else {
            triangle(tip, size: PenCursorStyle.size * frame.scale, fill: accent)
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
            let shift = frame.time * 1.35 - Double(index) * 0.20
            let phase = shift - floor(shift)
            let pulse = 0.32 + 0.68 * max(0, 1 - abs(phase - 0.25) / 0.25)
            context.setAlpha(frame.opacity * frame.thinking * pulse)
            context.fillEllipse(in: CGRect(x: tip.x + 14 + CGFloat(index) * 5, y: tip.y - 1.5, width: 3, height: 3))
        }
        context.restoreGState()
    }
}
