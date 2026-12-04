import AppKit

@MainActor
public enum CompanionPreview {
    /// Samples the live motion and artwork using a scripted pointer on two synthetic backdrops.
    public static func write(to directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let samples: [Int: String] = [
            12: "listening-low", 29: "listening-high", 39: "thinking-crossfade",
            50: "thinking-first", 60: "thinking-later", 89: "speaking-at-rest",
            90: "flight-start", 98: "flight-rise", 108: "flight-apex", 119: "flight-fall", 127: "land",
            139: "drawing", 154: "drawing-end", 164: "return-rise", 177: "return-fall",
            203: "idle-linger", 299: "idle-fade", 305: "hidden",
        ]
        var motion = CompanionMotion()
        let entry = CGPoint(x: 205, y: 58)
        var index = 0
        for step in 0...305 {
            let time = Double(step) / 60
            let mouse = CGPoint(x: 37 + min(19, Double(max(0, step - 58)) * 1.2), y: 78)
            let activity: CompanionActivity
            switch step {
            case ..<34: activity = .listening
            case ..<66: activity = .thinking
            case ..<183: activity = .speaking
            default: activity = .idle
            }
            var target: CompanionMotion.Target?
            let stroke = min(max(CGFloat(step - 128) / 28, 0), 1)
            let tip = CGPoint(x: entry.x + stroke * 40, y: entry.y + stroke * 10)
            if (90..<156).contains(step) { target = .init(beat: 0, entry: entry, tip: tip) }
            let frame = motion.step(now: time, mouse: mouse, activity: activity, microphone: step < 16 ? 0.18 : 0.93,
                                    target: target)
            if let name = samples[step] {
                index += 1
                let data = try render(frame, mouse: mouse, entry: entry, drawnTo: stroke > 0 ? tip : nil)
                try data.write(to: directory.appendingPathComponent(String(format: "%02d-%@.png", index, name)), options: .atomic)
            }
        }
    }

    private static func render(_ frame: CompanionMotion.Frame?, mouse: CGPoint, entry: CGPoint, drawnTo: CGPoint?) throws -> Data {
        let panelWidth = 292
        let height = 126
        let scale = 2
        let width = panelWidth * 2
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width * scale, height: height * scale, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw CocoaError(.fileWriteUnknown)
        }
        context.translateBy(x: 0, y: CGFloat(height * scale))
        context.scaleBy(x: CGFloat(scale), y: -CGFloat(scale))
        func flip(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x, y: CGFloat(height) - point.y) }
        let panels: [(CGColor, CGColor, CompanionColor)] = [
            (CGColor(srgbRed: 0.09, green: 0.23, blue: 0.23, alpha: 1),
             CGColor(srgbRed: 0.28, green: 0.44, blue: 0.43, alpha: 1), .choose(luminance: 0.20, isTeal: true)),
            (CGColor(srgbRed: 0.94, green: 0.95, blue: 0.97, alpha: 1),
             CGColor(srgbRed: 0.71, green: 0.77, blue: 0.83, alpha: 1), .choose(luminance: 0.95)),
        ]
        for (index, panel) in panels.enumerated() {
            context.saveGState()
            context.translateBy(x: CGFloat(index * panelWidth), y: 0)
            context.setFillColor(panel.0)
            context.fill(CGRect(x: 0, y: 0, width: panelWidth, height: height))
            let workArea = CGRect(x: 179, y: 36, width: 92, height: 58)
            context.setStrokeColor(panel.1)
            context.addPath(CGPath(roundedRect: workArea, cornerWidth: 6, cornerHeight: 6, transform: nil))
            context.strokePath()
            if let drawnTo {
                context.setLineWidth(1.75)
                context.setLineCap(.round)
                context.move(to: flip(entry))
                context.addLine(to: flip(drawnTo))
                context.strokePath()
            }
            drawPointer(at: flip(mouse), in: context)
            if let frame {
                CompanionArtwork.draw(frame, color: panel.2, tip: flip(frame.position), ghost: flip(frame.ghost), in: context)
            }
            context.restoreGState()
        }
        guard let image = context.makeImage(),
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        return png
    }

    private static func drawPointer(at point: CGPoint, in context: CGContext) {
        let offsets: [CGPoint] = [.zero, CGPoint(x: 0, y: 17), CGPoint(x: 4.8, y: 13.2), CGPoint(x: 7.9, y: 19),
                                  CGPoint(x: 10.4, y: 17.6), CGPoint(x: 7.1, y: 12), CGPoint(x: 13, y: 12)]
        let path = CGMutablePath()
        path.addLines(between: offsets.map { CGPoint(x: point.x + $0.x, y: point.y + $0.y) })
        path.closeSubpath()
        context.setLineWidth(1.15)
        context.setLineJoin(.round)
        context.setStrokeColor(CGColor(gray: 1, alpha: 1))
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.addPath(path)
        context.drawPath(using: .fillStroke)
    }
}
