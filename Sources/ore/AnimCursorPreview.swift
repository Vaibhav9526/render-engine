import AppKit
import ORECursor
import OREAgent
import OREApp
import ORERender
import OREScene

/// `ore anim-cursor-frames <dir>`: frame strips of the gooey flight, each mark drawing on, and the pills dropping, each on a
/// light and a dark backdrop. Writes PNGs only.
@MainActor
enum AnimCursorPreview {
    static let light = CGColor(srgbRed: 0.94, green: 0.95, blue: 0.97, alpha: 1)
    static let dark = CGColor(srgbRed: 0.09, green: 0.12, blue: 0.14, alpha: 1)

    static func write(to directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (name, isDark) in [("light", false), ("dark", true)] {
            try save(try gooeyStrip(dark: isDark), "gooey-flight-\(name).png", in: directory)
            try save(try gooeyPath(dark: isDark), "gooey-path-\(name).png", in: directory)
            try save(try marksStrip(dark: isDark), "marks-draw-on-\(name).png", in: directory)
            let times = [0.0, 0.05, 0.10, 0.16, 0.24, 0.34, 0.50]
            guard let pills = PillPreview.dropStrip(times: times, dark: isDark) else { throw CocoaError(.fileWriteUnknown) }
            try pills.write(to: directory.appendingPathComponent("pills-drop-\(name).png"), options: .atomic)
        }
    }

    static func save(_ image: CGImage, _ name: String, in directory: URL) throws {
        guard let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try png.write(to: directory.appendingPathComponent(name), options: .atomic)
    }

    static func context(_ width: Int, _ height: Int) throws -> CGContext {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw CocoaError(.fileWriteUnknown) }
        return context
    }

    static func text(_ string: String, at point: CGPoint, size: CGFloat, color: NSColor, in context: CGContext) {
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        NSAttributedString(string: string, attributes: [.font: NSFont.monospacedSystemFont(ofSize: size, weight: .regular),
                                                         .foregroundColor: color]).draw(at: point)
        NSGraphicsContext.current = previous
    }

    // MARK: gooey flight

    static let fractions: [(Double, String)] = [(0, "rest"), (0.06, "takeoff"), (0.15, "accel"), (0.28, "accel 2"),
                                                (0.42, "stretch"), (0.5, "apex"), (0.6, "stretch 2"), (0.7, "decel"),
                                                (0.8, "land-merge"), (0.9, "merge 2"), (0.96, "merge 3"), (1.0, "settle")]

    static func accent(dark: Bool) -> CGColor {
        let rgb = CompanionColor.choose(luminance: dark ? 0.2 : 0.95).rawValue
        return CGColor(srgbRed: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
                       blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }

    /// Twelve cells, each the body magnified four times at one moment of a long flight, with its numbers.
    static func gooeyStrip(dark isDark: Bool) throws -> CGImage {
        let flight = GuideFlight(from: CGPoint(x: 40, y: 80), to: CGPoint(x: 700, y: 300))
        let cell = 120, zoom: CGFloat = 4.5, scale: CGFloat = 2
        let context = try context(Int(CGFloat(cell * 6) * scale), Int(CGFloat(cell * 2) * scale))
        context.scaleBy(x: scale, y: scale)
        for (index, item) in fractions.enumerated() {
            let column = index % 6, row = 1 - index / 6
            let origin = CGPoint(x: column * cell, y: row * cell)
            context.saveGState()
            context.clip(to: CGRect(origin: origin, size: CGSize(width: cell, height: cell)))
            context.setFillColor(isDark ? dark : light)
            context.fill(CGRect(origin: origin, size: CGSize(width: cell, height: cell)))
            let elapsed = item.0 * flight.duration
            let pose = flight.pose(at: elapsed)
            let speed = flight.speed(at: elapsed)
            let merge = GooeyBody.merge(elapsed: elapsed, duration: flight.duration)
            context.translateBy(x: origin.x + CGFloat(cell) / 2, y: origin.y + CGFloat(cell) / 2 + 6)
            context.scaleBy(x: zoom, y: -zoom)    // flipped drawing space, y down
            let outline = GooeyBody.outline(center: .zero, angle: -pose.travelAngle, speed: speed, merge: merge)
            context.setFillColor(accent(dark: isDark))
            context.addPath(GooeyBody.path(outline))
            context.fillPath()
            context.restoreGState()
            let label = "\(item.1)  v \(Int(speed))  m \(String(format: "%.2f", merge))"
            text(label, at: CGPoint(x: origin.x + 4, y: origin.y + 3), size: 8, color: isDark ? .white : .black, in: context)
        }
        guard let image = context.makeImage() else { throw CocoaError(.fileWriteUnknown) }
        return image
    }

    /// The whole flight at real size: twelve bodies along the arc, so the stretch can be judged in context.
    static func gooeyPath(dark isDark: Bool) throws -> CGImage {
        let flight = GuideFlight(from: CGPoint(x: 40, y: 40), to: CGPoint(x: 560, y: 120))
        let width = 620, height = 190
        let context = try context(width * 2, height * 2)
        context.scaleBy(x: 2, y: 2)
        context.setFillColor(isDark ? dark : light)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setStrokeColor(CGColor(gray: isDark ? 1 : 0, alpha: 0.12))
        context.setLineDash(phase: 0, lengths: [3, 4])
        context.move(to: flight.from)
        context.addCurve(to: flight.to, control1: flight.control1, control2: flight.control2)
        context.strokePath()
        context.setLineDash(phase: 0, lengths: [])
        for (index, item) in fractions.enumerated() {
            let elapsed = item.0 * flight.duration
            let pose = flight.pose(at: elapsed)
            context.saveGState()
            context.translateBy(x: pose.position.x, y: pose.position.y)
            context.scaleBy(x: 1, y: -1)
            let outline = GooeyBody.outline(center: .zero, angle: -pose.travelAngle, speed: flight.speed(at: elapsed),
                                            merge: GooeyBody.merge(elapsed: elapsed, duration: flight.duration))
            context.setFillColor(accent(dark: isDark).copy(alpha: index == 0 || index == 11 ? 1 : 0.85)!)
            context.addPath(GooeyBody.path(outline))
            context.fillPath()
            context.restoreGState()
        }
        guard let image = context.makeImage() else { throw CocoaError(.fileWriteUnknown) }
        return image
    }

    // MARK: marks drawing on

    static func scene(for json: String, width: Int, height: Int, lineDuration: Double) -> InkScene? {
        var parser = BeatStreamParser(canvas: CGSize(width: width, height: height))
        let beats = parser.feed(json + "\n").compactMap { event -> Beat? in
            if case .beatDone(_, let beat) = event { return beat }
            return nil
        }
        guard !beats.isEmpty else { return nil }
        return InkScene(width: width, height: height, beats: beats, lineDurations: [lineDuration])
    }

    /// One row per mark kind, seven moments of its own draw-on.
    static func marksStrip(dark isDark: Bool) throws -> CGImage {
        let (w, h) = (300, 100)
        let rows: [(String, String)] = [
            ("capsule", #"{"say":"x","marks":[{"do":"capsule","rect":[70,34,160,32],"pad":4}]}"#),
            ("underline", #"{"say":"x","marks":[{"do":"underline","pts":[[60,66],[240,66]]}]}"#),
            ("ring", #"{"say":"x","marks":[{"do":"ring","at":[150,50],"r":34}]}"#),
            ("marquee", #"{"say":"x","marks":[{"do":"marquee","rect":[50,16,200,68]}]}"#),
            ("tag", #"{"say":"x","marks":[{"do":"tag","at":[150,70],"text":"kick step one"}]}"#),
        ]
        let fractions: [Double] = [0.05, 0.2, 0.35, 0.5, 0.7, 0.9, 1.15]
        let context = try context(w * fractions.count * 2, h * rows.count * 2)
        context.scaleBy(x: 2, y: 2)
        for (rowIndex, row) in rows.enumerated() {
            let duration = MarkDrawOn.nominalDuration(forKind: row.0) ?? 0.4
            guard let scene = scene(for: row.1, width: w, height: h, lineDuration: duration),
                  let renderer = try? InkRenderer(scene: scene) else { continue }
            let plan = (try? InkTimeline.plan(scene)) ?? []
            let start = plan.first?.placement.start ?? 0
            let span = plan.first?.placement.duration ?? duration
            for (column, fraction) in fractions.enumerated() {
                let png = try renderer.png(at: start + span * fraction, background: isDark ? "#162027" : "#F0F2F7")
                guard let rep = NSBitmapImageRep(data: png), let image = rep.cgImage else { continue }
                let rect = CGRect(x: column * w, y: (rows.count - 1 - rowIndex) * h, width: w, height: h)
                context.draw(image, in: rect)
                text("\(row.0) \(Int(fraction * 100))%", at: CGPoint(x: rect.minX + 4, y: rect.minY + 3), size: 8,
                     color: isDark ? .white : .black, in: context)
            }
        }
        guard let image = context.makeImage() else { throw CocoaError(.fileWriteUnknown) }
        return image
    }
}
