import AppKit
import OREAgent
import ORERender
import OREScene

func writePeelFrames(to directory: URL) throws {
    let source = URL(fileURLWithPath: "Samples/ink-paper.json")
    let scene = try JSONDecoder().decode(InkScene.self, from: Data(contentsOf: source))
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let backdrops = [
        ("dark", 0.13 as Float, CGColor(srgbRed: 0.075, green: 0.12, blue: 0.16, alpha: 1)),
        ("light", 0.94 as Float, CGColor(srgbRed: 0.95, green: 0.94, blue: 0.90, alpha: 1))
    ]
    for (name, luminance, background) in backdrops {
        let peel = try InkDismissalPreview(scene: scene, at: 6, backdropLuminance: luminance)
        for frame in 0..<12 {
            let image = try peel.image(progress: Double(frame) / 11, background: background)
            let path = directory.appendingPathComponent(String(format: "%@-%02d.png", name, frame))
            guard let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
                throw CocoaError(.fileWriteUnknown)
            }
            try png.write(to: path, options: .atomic)
        }
    }
}

func peelTests() {
    var card = Mark(kind: "card", text: "Peel fixture", duration: 0.45, advance: 0.45)
    card.at = CGPoint(x: 24, y: 18)
    card.width = 184
    card.height = 148
    card.style = "window"
    do {
        let scene = InkScene(width: 240, height: 200, beats: [Beat(say: "", marks: [card])])
        let preview = try InkDismissalPreview(scene: scene, at: 1)
        let starting = NSBitmapImageRep(cgImage: try preview.image(progress: 0))
        let peeling = NSBitmapImageRep(cgImage: try preview.image(progress: 0.45))
        let ending = NSBitmapImageRep(cgImage: try preview.image(progress: 1))
        let wiping = NSBitmapImageRep(cgImage: try preview.image(progress: 0.5, style: .rub))
        check("page curl folds the overlay over transparency and removes it at the end",
              alpha(starting, 52, 90) > 0.95 && alpha(starting, 224, 193) == 0 &&
                  (peeling.tiffRepresentation != starting.tiffRepresentation) &&
                  (peeling.tiffRepresentation != ending.tiffRepresentation) &&
                  alpha(ending, 52, 90) == 0 && alpha(ending, 190, 90) == 0)
        check("rub erases the left side while the right side stays fixed",
              alpha(wiping, 52, 90) == 0 && alpha(wiping, 190, 90) > 0.95 &&
                  wiping.colorAt(x: 190, y: 90) == starting.colorAt(x: 190, y: 90))
    } catch {
        check("headless dismissal: " + error.localizedDescription, false)
    }
}

func guideMarkTests() {
    let records = """
    {"say":"Look at the control, its area and its name.","marks":[{"do":"ring","at":[80,108]},{"do":"marquee","rect":[146,65,125,75],"animate":false},{"do":"tag","at":[80,108],"text":"kick step one"},{"do":"arrow","pts":[[29,162],[153,162]],"tool":"dashed"},{"do":"ring"},{"do":"marquee","rect":[12,12,0,40]},{"do":"tag","at":[54,54],"text":" "}]}
    """
    var parser = BeatStreamParser(canvas: CGSize(width: 300, height: 190))
    let beats = parser.feed(records + "\n").compactMap { event -> Beat? in
        if case .beatDone(_, let beat) = event { return beat }
        return nil
    }
    let marks = beats.first?.marks ?? []
    check("guide mark vocabulary validates required geometry and tag text",
          marks.map(\.kind) == ["ring", "marquee", "tag", "arrow"] && marks.last?.tool == "dashed")
    let scene = InkScene(width: 300, height: 190, beats: beats, lineDurations: [2])
    if let planned = try? InkTimeline.plan(scene), planned.count >= 3 {
        let pen = PenPath(scene: scene)
        let positions = planned.prefix(3).map { pen.position(at: $0.placement.start + 0.001) }
        check("pen lands at the ring center, marquee corner and tag point",
              positions == [CGPoint(x: 80, y: 108), CGPoint(x: 146, y: 65), CGPoint(x: 80, y: 108)])
    } else { check("headless guide pen path", false) }

    do {
        let renderer = try InkRenderer(scene: scene)
        func bitmap(_ time: Double, _ bg: String) throws -> NSBitmapImageRep {
            guard let image = NSBitmapImageRep(data: try renderer.png(at: time, background: bg)) else {
                throw CocoaError(.fileReadCorruptFile)
            }
            return image
        }
        let dark = try bitmap(2.1, "#103C42")
        let light = try bitmap(2.1, "#F4F6FA")
        let moved = try bitmap(2.36, "#103C42")
        func warm(_ color: NSColor) -> Bool { color.redComponent > 0.55 && color.redComponent > color.blueComponent + 0.23 }
        func blue(_ color: NSColor) -> Bool { color.blueComponent > color.redComponent + 0.3 }
        let ring = 40..<120
        let amberCount = ring.reduce(0) { n, x in n + ((72...77).contains {
            dark.colorAt(x: x, y: $0).map(warm) ?? false
        } ? 1 : 0) }
        let blueCount = ring.reduce(0) { n, x in n + ((72...77).contains {
            light.colorAt(x: x, y: $0).map(blue) ?? false
        } ? 1 : 0) }
        check("ring paints the adaptive amber or blue accent with gaps", (7...39).contains(amberCount) && (7...39).contains(blueCount))
        check("animated dash phase moves while a static marquee stays fixed",
              ring.contains { dark.colorAt(x: $0, y: 74) != moved.colorAt(x: $0, y: 74) } &&
              (170..<245).allSatisfy { dark.colorAt(x: $0, y: 65) == moved.colorAt(x: $0, y: 65) })
        let early = try bitmap(0.1, "#103C42")
        check("the guide tag scales in above its point with amber fill and dark text",
              !(early.colorAt(x: 56, y: 56).map(warm) ?? true) &&
              (45..<113).contains { dark.colorAt(x: $0, y: 55).map(warm) ?? false } &&
              (44..<115).contains { x in (43..<59).contains { y in
                  guard let c = dark.colorAt(x: x, y: y) else { return false }
                  return c.redComponent > 0.095 && c.redComponent < 0.25 && c.blueComponent < 0.21
              } })
    } catch {
        check("headless dashed guides: " + error.localizedDescription, false)
    }
}

private func alpha(_ image: NSBitmapImageRep, _ x: Int, _ y: Int) -> CGFloat {
    image.colorAt(x: x, y: y)?.alphaComponent ?? -1
}
