import AppKit

enum CompanionArtwork {
    static func draw(_ frame: CompanionMotion.Frame, color: CompanionColor, tip: CGPoint, ghost: CGPoint, in context: CGContext) {
        let rgb = color.rawValue
        let accent = CGColor(srgbRed: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                             blue: CGFloat(rgb & 255) / 255, alpha: 1)
        context.saveGState()
        context.setAlpha(frame.opacity * (1 - frame.listening))
        if let flight = frame.flight {
            let length = min(17, flight.speed * 0.009) * (1 - flight.merge)
            let tail = CGPoint(x: tip.x - cos(flight.angle) * length, y: tip.y - sin(flight.angle) * length)
            context.setStrokeColor(accent.copy(alpha: 0.32) ?? accent)
            context.setLineWidth(3)
            context.setLineCap(.round)
            context.move(to: tail)
            context.addLine(to: tip)
            context.strokePath()
        }
        context.saveGState()
        context.translateBy(x: tip.x, y: tip.y)
        let size = frame.anchored ? 0.84 : 1 + 0.35 * (frame.scale - 1)
        context.scaleBy(x: size, y: size)
        let nib = CGMutablePath()
        nib.move(to: .zero)
        nib.addLine(to: CGPoint(x: 14, y: 6))
        nib.addQuadCurve(to: CGPoint(x: 14, y: 8), control: CGPoint(x: 16, y: 7))
        nib.addLine(to: CGPoint(x: 8, y: 10))
        nib.addLine(to: CGPoint(x: 5, y: 15))
        nib.addQuadCurve(to: CGPoint(x: 3, y: 15), control: CGPoint(x: 4, y: 17))
        nib.closeSubpath()
        context.setLineJoin(.round)
        context.setLineWidth(1.4)
        context.setStrokeColor(CGColor(gray: 1, alpha: 0.95))
        context.setFillColor(accent)
        context.setShadow(offset: CGSize(width: 0, height: -1), blur: 3, color: CGColor(gray: 0, alpha: 0.4))
        context.addPath(nib)
        context.drawPath(using: .fillStroke)
        context.restoreGState()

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
        if frame.thinking > 0.01 {
            context.setAlpha(frame.opacity * frame.thinking)
            let bubble = CGRect(x: tip.x + 10, y: tip.y - 14, width: 26, height: 14)
            context.setFillColor(CGColor(gray: 0.08, alpha: 0.92))
            context.addPath(CGPath(roundedRect: bubble, cornerWidth: 7, cornerHeight: 7, transform: nil))
            context.fillPath()
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            for index in 0..<3 {
                let phase = (frame.time - Double(index) * 0.14) * 2 * .pi / 0.9
                let pulse = pow(max(0, sin(phase)), 2)
                context.setAlpha(frame.opacity * frame.thinking * (0.48 + 0.52 * pulse))
                context.fillEllipse(in: CGRect(x: bubble.minX + 5.5 + CGFloat(index) * 6,
                                               y: bubble.midY - 1 - 2 * pulse, width: 3, height: 3))
            }
        }
        context.restoreGState()
    }
}
