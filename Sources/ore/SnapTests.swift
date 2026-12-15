import AppKit
import CoreGraphics
import CoreText
import Foundation
import OREAgent
import OREApp
import ORERender
import OREScene

/// A synthetic "screen": black text drawn with CoreText at known places on white. Words are laid out one by one so their
/// exact drawn bounds are known (top-left origin, points).
private struct SyntheticPage {
    let size: CGSize
    var image: CGImage
    var drawn: [(text: String, rect: CGRect)]

    static func make(size: CGSize, items: [(String, CGPoint, CGFloat)]) -> SyntheticPage {
        let ctx = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(gray: 1, alpha: 1))
        ctx.fill(CGRect(origin: .zero, size: size))
        var drawn: [(String, CGRect)] = []
        for (text, origin, fontSize) in items {
            let font = CTFontCreateWithName("Helvetica" as CFString, fontSize, nil)
            let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: CGColor(gray: 0, alpha: 1)]
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
            // origin is the top-left of the text's ink; CoreText draws from the baseline in a bottom-left space.
            ctx.textPosition = .zero   // image bounds are measured from the current text position
            let ink = CTLineGetImageBounds(line, ctx)
            let baselineY = size.height - origin.y - ink.maxY
            ctx.textPosition = CGPoint(x: origin.x - ink.minX, y: baselineY)
            CTLineDraw(line, ctx)
            drawn.append((text, CGRect(x: origin.x, y: origin.y, width: ink.width, height: ink.height)))
        }
        return SyntheticPage(size: size, image: ctx.makeImage()!, drawn: drawn)
    }

    func writePNG(_ url: URL) {
        let rep = NSBitmapImageRep(cgImage: image)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}

private func near(_ a: CGRect, _ b: CGRect, _ tol: CGFloat) -> Bool {
    abs(a.minX - b.minX) <= tol && abs(a.minY - b.minY) <= tol && abs(a.maxX - b.maxX) <= tol && abs(a.maxY - b.maxY) <= tol
}

private func mk(_ kind: String, _ edit: (inout Mark) -> Void = { _ in }) -> Mark {
    var m = Mark(kind: kind, duration: 0.4, advance: 0.2)
    edit(&m)
    return m
}

func snapTests() {
    // 1. Synthetic boxes: a heading, a sidebar item, a paragraph line.
    let heading = ScreenTextBox(text: "Producer Studio Settings", rect: CGRect(x: 300, y: 100, width: 330, height: 30), isLine: true)
    let words = [ScreenTextBox(text: "Producer", rect: CGRect(x: 300, y: 100, width: 110, height: 30)),
                 ScreenTextBox(text: "Studio", rect: CGRect(x: 424, y: 100, width: 90, height: 30)),
                 ScreenTextBox(text: "Settings", rect: CGRect(x: 528, y: 100, width: 102, height: 30))]
    let item = ScreenTextBox(text: "Mixer", rect: CGRect(x: 40, y: 300, width: 60, height: 20), isLine: true)
    let boxes = [heading] + words + [item]

    let terms = ScreenSnap.searchTerms("Where is the Mixer button?") ?? []
    check("voice search locates a single label", ScreenSnap.uniqueMatch(terms, boxes: boxes) == item.rect.insetBy(dx: -4, dy: -4))
    check("voice search declines duplicate labels", ScreenSnap.uniqueMatch(terms, boxes: boxes + [ScreenTextBox(text: "Mixer", rect: heading.rect)]) == nil)
    check("voice search merges line and word hits", ScreenSnap.uniqueMatch(["producer", "studio", "settings"], boxes: boxes) == heading.rect.insetBy(dx: -4, dy: -4))
    check("voice search ignores modelling requests", ScreenSnap.searchTerms("Draw a mixer") == nil)

    let underlineOff = mk("underline") { $0.points = [CGPoint(x: 290, y: 160), CGPoint(x: 400, y: 168)]; $0.tool = "dashed" }
    let tag = mk("tag") { $0.at = CGPoint(x: 340, y: 190); $0.text = "Producer" }
    let snappedA = ScreenSnap.apply(to: [underlineOff, tag], boxes: boxes)
    let pts = snappedA[0].points ?? []
    check("an underline named by the tag lands under that word, exactly as wide, 2.5 pt below its bottom",
          pts.count >= 2 && abs(pts.first!.x - 300) < 0.01 && abs(pts.last!.x - 410) < 0.01
          && pts.allSatisfy { abs($0.y - 132.5) < 0.01 })
    check("the tag moves to the centre of the text it names", snappedA[1].at.map { abs($0.x - 355) < 0.01 && abs($0.y - 115) < 0.01 } ?? false)
    check("a snapped underline keeps three points, so the pen draws it straight", pts.count == 3 && snappedA[0].tool == "dashed")

    let wholeLine = mk("underline") { $0.points = [CGPoint(x: 296, y: 150), CGPoint(x: 640, y: 150)] }
    let snappedLine = ScreenSnap.apply(to: [wholeLine], boxes: boxes)[0].points ?? []
    check("an unlabelled underline as wide as the heading snaps under the whole line", snappedLine.first.map { abs($0.x - 300) < 0.01 } == true
          && snappedLine.last.map { abs($0.x - 630) < 0.01 } == true)
    let shortUnder = mk("underline") { $0.points = [CGPoint(x: 530, y: 150), CGPoint(x: 625, y: 150)] }
    let shortPts = ScreenSnap.apply(to: [shortUnder], boxes: boxes)[0].points ?? []
    check("an unlabelled word-wide underline snaps under the word at that spot, not the line",
          shortPts.first.map { abs($0.x - 528) < 0.01 } == true && shortPts.last.map { abs($0.x - 630) < 0.01 } == true)

    let capsule = mk("capsule") { $0.rect = CGRect(x: 20, y: 280, width: 100, height: 40) }
    let fitted = ScreenSnap.apply(to: [capsule], boxes: boxes)[0].rect
    check("a capsule fits the text bounds plus 4 pt of padding", fitted == CGRect(x: 36, y: 296, width: 68, height: 28))
    let ring = mk("ring") { $0.at = CGPoint(x: 80, y: 340); $0.radius = 45 }
    let ringSnapped = ScreenSnap.apply(to: [ring], boxes: boxes)[0]
    check("a ring recentres on the text and fits it", ringSnapped.at.map { abs($0.x - 70) < 0.01 && abs($0.y - 310) < 0.01 } == true
          && (ringSnapped.radius ?? 99) < 40)
    let highlight = mk("highlight") { $0.rect = CGRect(x: 292, y: 96, width: 120, height: 40) }
    check("a highlight fits the word it covers", ScreenSnap.apply(to: [highlight], boxes: boxes)[0].rect == CGRect(x: 296, y: 96, width: 118, height: 38))
    let region = mk("marquee") { $0.rect = CGRect(x: 20, y: 60, width: 700, height: 400) }
    check("a marquee round a whole region is left alone", ScreenSnap.apply(to: [region], boxes: boxes)[0] == region)

    let farUnderline = mk("underline") { $0.points = [CGPoint(x: 800, y: 600), CGPoint(x: 900, y: 600)] }
    let farRing = mk("ring") { $0.at = CGPoint(x: 700, y: 560) }
    let farCapsule = mk("capsule") { $0.rect = CGRect(x: 700, y: 520, width: 90, height: 30) }
    check("nothing is snapped when no text is within reach",
          ScreenSnap.apply(to: [farUnderline, farRing, farCapsule], boxes: boxes) == [farUnderline, farRing, farCapsule])
    let wrongLabel = mk("tag") { $0.at = CGPoint(x: 600, y: 300); $0.text = "Producer" }
    check("a tag far from the text it names stays where the model put it", ScreenSnap.apply(to: [wrongLabel], boxes: boxes)[0] == wrongLabel)
    check("a label that is a near-miss spelling still matches ('Setings')",
          ScreenSnap.apply(to: [mk("tag") { $0.at = CGPoint(x: 560, y: 150); $0.text = "Setings" }], boxes: boxes)[0].at.map { abs($0.x - 579) < 0.01 } == true)
    check("with no boxes the marks come back unchanged", ScreenSnap.apply(to: [capsule, tag], boxes: []) == [capsule, tag])

    // Screenshot-located points are mapped through the display and back.
    var located = mk("point") { $0.text = "Mixer" }
    located.screenLocation = CGPoint(x: 90, y: 1000 - 290)   // 10 pt right, 10 pt above the box centre at canvas (70, 310), display 1:1
    let display = CGRect(x: 0, y: 0, width: 1440, height: 1000)
    let viaDisplay = ScreenSnap.apply(to: [located], boxes: boxes, display: display, canvas: CGSize(width: 1440, height: 1000))[0]
    check("a screen point snaps and is written back as a screen location", viaDisplay.at == nil
          && viaDisplay.screenLocation.map { abs($0.x - 70) < 0.01 && abs($0.y - (1000 - 310)) < 0.01 } == true)

    // 2. The new mark: validation, pen path, drawing.
    var parser = BeatStreamParser(canvas: CGSize(width: 400, height: 300))
    let beats = parser.feed("""
    {"say":"This is the Mixer button.","marks":[{"do":"capsule","rect":[40,100,120,36]},{"do":"capsule"},{"do":"capsule","rect":[10,10,0,5]}]}

    """).compactMap { event -> Beat? in if case .beatDone(_, let b) = event { return b }; return nil }
    let capsuleMarks = beats.first?.marks ?? []
    check("a capsule mark needs a rect and keeps it", capsuleMarks.count == 1 && capsuleMarks[0].kind == "capsule"
          && capsuleMarks[0].rect == CGRect(x: 40, y: 100, width: 120, height: 36))
    let scene = InkScene(width: 400, height: 300, beats: [Beat(say: "x", marks: [mk("capsule") { $0.rect = CGRect(x: 40, y: 100, width: 120, height: 36); $0.pad = 4 }])],
                         lineDurations: [1])
    let pen = PenPath(scene: scene)
    check("the pen goes to the left end of a capsule", pen.entry.map { abs($0.x - 36) < 0.01 && abs($0.y - 118) < 0.01 } == true)
    if let renderer = try? InkRenderer(scene: scene), let withCapsule = try? renderer.png(at: 1, background: "#ffffff"),
       let blank = try? InkRenderer(scene: InkScene(width: 400, height: 300, beats: [Beat(say: "x", marks: [])], lineDurations: [1]))
        .png(at: 1, background: "#ffffff") {
        check("a capsule is drawn", withCapsule != blank)
    } else { check("a capsule is drawn", false) }

    // 3. Tag placement never covers busy text when a free spot exists.
    let canvas = CGSize(width: 1000, height: 700)
    let tagSize = CGSize(width: 140, height: 30)
    let target = CGRect(x: 450, y: 340, width: 100, height: 20)
    let blockedAbove = [CGRect(x: 300, y: 250, width: 400, height: 80)]
    var spot = TagPlacement.origin(size: tagSize, target: target, busy: blockedAbove, canvas: canvas)
    var rect = CGRect(origin: spot, size: tagSize)
    check("a tag with text above its target goes to a free spot instead", blockedAbove.allSatisfy { !rect.intersects($0) } && !rect.intersects(target))
    check("with nothing in the way a tag sits above its target", TagPlacement.origin(size: tagSize, target: target, busy: [], canvas: canvas).y < target.minY)
    let around = [CGRect(x: 300, y: 250, width: 400, height: 80), CGRect(x: 300, y: 370, width: 400, height: 40),
                  CGRect(x: 250, y: 330, width: 190, height: 40)]
    spot = TagPlacement.origin(size: tagSize, target: target, busy: around, canvas: canvas)
    rect = CGRect(origin: spot, size: tagSize)
    check("a tag boxed in on three sides takes the open side", around.allSatisfy { !rect.intersects($0) } && rect.minX > target.maxX)
    var state: UInt64 = 5
    func next() -> Double { state = state &* 6364136223846793005 &+ 1442695040888963407; return Double((state >> 33) & 0xFFFFFF) / Double(0xFFFFFF) }
    var clear = 0, trials = 0
    for _ in 0..<200 {
        let busy = (0..<10).map { _ in CGRect(x: next() * 900, y: next() * 640, width: 120, height: 18) }
        let t = CGRect(x: 400 + next() * 200, y: 300 + next() * 100, width: 80, height: 18)
        let o = TagPlacement.origin(size: tagSize, target: t, busy: busy, canvas: canvas)
        let r = CGRect(origin: o, size: tagSize)
        let free = TagPlacement.candidates(size: tagSize, target: t, canvas: canvas).contains { c in
            let cr = CGRect(origin: c, size: tagSize)
            return busy.allSatisfy { !cr.intersects($0) } && !cr.intersects(t)
        }
        guard free else { continue }
        trials += 1
        if busy.allSatisfy({ !r.intersects($0) }) && !r.intersects(t) && CGRect(origin: .zero, size: canvas).contains(r) { clear += 1 }
    }
    check("over 200 random busy pages, a free spot is always found and kept on the canvas (\(clear)/\(trials))", trials > 100 && clear == trials)
    let corner = TagPlacement.origin(size: tagSize, target: CGRect(x: 2, y: 2, width: 40, height: 16), busy: [], canvas: canvas)
    check("a tag near the corner stays on the canvas", corner.x >= 0 && corner.y >= 0)

    // 4. Vision conversion: draw known words on a synthetic page, run the real OCR, find them where they were drawn.
    let page = SyntheticPage.make(size: CGSize(width: 900, height: 500), items: [
        ("Producer", CGPoint(x: 60, y: 50), 44), ("Mixer", CGPoint(x: 640, y: 400), 40),
        ("Settings Panel", CGPoint(x: 300, y: 250), 36)])
    let found = ScreenText.recognize(image: page.image, canvas: page.size)
    if ProcessInfo.processInfo.environment["ORE_SNAP_DEBUG"] != nil { for b in found { print("OCR", b.text, b.rect, b.isLine) }; print("DRAWN", page.drawn) }
    for item in page.drawn.prefix(2) {
        let hit = found.first { !$0.isLine && $0.text.lowercased() == item.text.lowercased() }
            ?? found.first { $0.text.lowercased().contains(item.text.lowercased()) }
        check("OCR finds '\(item.text)' where it was drawn (within 8 pt), proving the bottom-left conversion",
              hit.map { near($0.rect, item.rect, 8) } ?? false)
    }
    let panel = page.drawn[2]
    let panelWord = found.first { !$0.isLine && $0.text.lowercased() == "panel" }
    let panelRight = CGRect(x: panel.rect.maxX - 100, y: panel.rect.minY, width: 100, height: panel.rect.height)
    check("OCR splits a line into word boxes at the right places", panelWord.map { $0.rect.midX > panelRight.minX - 20 && abs($0.rect.midY - panel.rect.midY) < 10 } ?? false)
    let flipped = CGRect(x: 0.1, y: 0.2, width: 0.3, height: 0.1)
    check("normalised bottom-left boxes become top-left canvas boxes",
          ScreenText.canvasRect(normalised: flipped, canvas: CGSize(width: 1000, height: 500)) == CGRect(x: 100, y: 350, width: 300, height: 50))
    let proportional = ScreenText.proportionalWords("ab cdef", in: CGRect(x: 0, y: 0, width: 70, height: 10))
    check("proportional word boxes split a line by characters", proportional.count == 2 && proportional[0].rect == CGRect(x: 0, y: 0, width: 20, height: 10)
          && proportional[1].rect.minX == 30)

    // 5. End to end on the synthetic page: the model's guess is off by tens of points; after snapping it hugs the real word.
    if let word = found.first(where: { $0.text.lowercased() == "producer" }) {
        let off = mk("underline") { $0.points = [CGPoint(x: word.rect.minX - 25, y: word.rect.maxY + 38), CGPoint(x: word.rect.maxX + 30, y: word.rect.maxY + 30)] }
        let after = ScreenSnap.apply(to: [off, mk("tag") { $0.at = CGPoint(x: word.rect.midX + 30, y: word.rect.midY + 45); $0.text = "Producer" }], boxes: found)
        let under = after[0].points ?? []
        check("on the OCR'd page an off-by-30 underline ends up under the real word, as wide as it",
              under.count >= 2 && abs((under.first?.x ?? 0) - word.rect.minX) < 1 && abs((under.last?.x ?? 0) - word.rect.maxX) < 1
              && abs((under.first?.y ?? 0) - word.rect.maxY - 2.5) < 1)
    } else { check("on the OCR'd page an off-by-30 underline ends up under the real word, as wide as it", false) }

    if let dir = ProcessInfo.processInfo.environment["ORE_SNAP_DEMO_DIR"] { writeSnapDemo(into: URL(fileURLWithPath: dir)) }
}

/// Writes a synthetic page and the before/after scenes for `ore snapshot2d` (only when ORE_SNAP_DEMO_DIR is set).
private func writeSnapDemo(into dir: URL) {
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let size = CGSize(width: 1000, height: 560)
    let items: [(String, CGPoint, CGFloat)] = [
        ("Producer Studio", CGPoint(x: 330, y: 60), 46),
        ("Project", CGPoint(x: 40, y: 180), 22), ("Mixer", CGPoint(x: 40, y: 228), 22), ("Samples", CGPoint(x: 40, y: 276), 22),
        ("Export", CGPoint(x: 40, y: 324), 22),
        ("Tracks sit on the left and the beat grid runs across the page", CGPoint(x: 330, y: 190), 20),
        ("Tap the Export button to bounce your song", CGPoint(x: 330, y: 232), 20),
        ("Recent files and shared drafts appear below", CGPoint(x: 330, y: 274), 20)]
    let page = SyntheticPage.make(size: size, items: items)
    page.writePNG(dir.appendingPathComponent("page.png"))
    let boxes = ScreenText.recognize(image: page.image, canvas: size)
    let marks: [Mark] = [
        mk("underline") { $0.points = [CGPoint(x: 322, y: 130), CGPoint(x: 470, y: 118)]; $0.tool = "dashed" },
        mk("tag") { $0.at = CGPoint(x: 400, y: 112); $0.text = "Producer" },
        mk("capsule") { $0.rect = CGRect(x: 24, y: 198, width: 120, height: 36) },
        mk("tag") { $0.at = CGPoint(x: 150, y: 270); $0.text = "Mixer" },
        mk("ring") { $0.at = CGPoint(x: 700, y: 262); $0.radius = 34 },
        mk("tag") { $0.at = CGPoint(x: 705, y: 256); $0.text = "Export" }]
    let snapped = ScreenSnap.apply(to: marks, boxes: boxes)
    func scene(_ m: [Mark], busy: Bool) -> InkScene {
        var s = InkScene(width: Int(size.width), height: Int(size.height), beats: [Beat(say: "x", marks: m)], lineDurations: [3])
        if busy { s.busyRects = boxes.filter(\.isLine).map(\.rect) }
        return s
    }
    let enc = JSONEncoder()
    try? enc.encode(scene(marks, busy: false)).write(to: dir.appendingPathComponent("before.json"))
    try? enc.encode(scene(snapped, busy: true)).write(to: dir.appendingPathComponent("after.json"))
}
