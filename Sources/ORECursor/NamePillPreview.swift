import AppKit

@MainActor
public enum NamePillPreview {
    public static func write(to directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let poses: [(String, Double)] = [
            ("01-approach", 0.30), ("02-pop", 0.65), ("03-landed", 0.80),
            ("04-leaving", 1.02), ("05-cleared", 1.16),
        ]
        for (name, time) in poses {
            try write(name, choices: [.auto], time: time, to: directory)
        }
        try write("06-colors", choices: [.blue, .red, .yellow, .green], time: 0.80, to: directory)
    }

    private static func write(_ name: String, choices: [CursorColorChoice], time: Double, to directory: URL) throws {
        let width = 252, height = 102, scale = 2
        let canvas = CGRect(x: 0, y: 0, width: width, height: height)
        let target = CGRect(x: 129, y: 50, width: 83, height: 24)
        let busy = CGRect(x: 112, y: 15, width: 132, height: 22)
        guard let pill = NamePill("Producer"),
              let rect = pill.placement(around: target, busy: [busy], canvas: canvas.size),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width * 2 * scale, height: height * choices.count * scale,
                                      bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw CocoaError(.fileWriteUnknown)
        }
        context.translateBy(x: 0, y: CGFloat(height * choices.count * scale))
        context.scaleBy(x: CGFloat(scale), y: -CGFloat(scale))
        let cue = NamePillCue(beat: 0, index: 0, pill: pill, rect: rect, display: canvas)
        for (row, choice) in choices.enumerated() {
            for column in 0..<2 {
                let dark = column == 0
                let backdrop = dark ? CGFloat(0.13) : 0.95
                let accent = choice.color ?? .choose(luminance: backdrop)
                let ink = CGColor(gray: dark ? 0.86 : 0.21, alpha: 1)
                context.saveGState()
                context.translateBy(x: CGFloat(column * width), y: CGFloat(row * height))
                context.setFillColor(CGColor(srgbRed: backdrop, green: backdrop + 0.02, blue: backdrop + 0.04, alpha: 1))
                context.fill(canvas)
                context.setStrokeColor(ink.copy(alpha: 0.35) ?? ink)
                context.addPath(CGPath(roundedRect: target, cornerWidth: 6, cornerHeight: 6, transform: nil))
                context.strokePath()
                let graphics = NSGraphicsContext(cgContext: context, flipped: true)
                NSGraphicsContext.saveGraphicsState()
                NSGraphicsContext.current = graphics
                let style: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor(cgColor: ink) ?? .gray]
                ("Workspace preferences" as NSString).draw(at: CGPoint(x: busy.minX, y: busy.minY + 3), withAttributes: style)
                ("Producer" as NSString).draw(at: CGPoint(x: target.minX + 8, y: target.minY + 6), withAttributes: style)
                NSGraphicsContext.restoreGraphicsState()

                let tip = CGPoint(x: target.midX + 24, y: target.midY + 1)
                let mouse = CGPoint(x: 65, y: 67)
                let entry = CGPoint(x: tip.x, y: CGFloat(height) - tip.y)
                var cursor = CompanionMotion()
                var bubble = NamePillMotion()
                var frame: CompanionMotion.Frame?
                var bubbleFrame: NamePillMotion.Frame?
                for step in 0...Int((time * 60).rounded()) {
                    let now = Double(step) / 60
                    let target: CompanionMotion.Target? = now < 0.94 ? .init(beat: 0, entry: entry, tip: entry) : nil
                    frame = cursor.step(now: now, mouse: mouse, activity: .speaking, microphone: 0, target: target)
                    bubbleFrame = bubble.step(cursor.phase == .drawing ? cue : nil, color: accent, now: now)
                }
                if let frame {
                    func flip(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: CGFloat(height) - p.y) }
                    CompanionArtwork.draw(frame, color: accent, tip: flip(frame.position), ghost: flip(frame.ghost), in: context)
                }
                if let bubbleFrame { NamePillView.draw(bubbleFrame, in: context) }
                context.restoreGState()
            }
        }
        guard let bitmap = context.makeImage(),
              let image = NSBitmapImageRep(cgImage: bitmap).representation(using: .png, properties: [:]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try image.write(to: directory.appendingPathComponent(name + ".png"), options: .atomic)
    }
}
