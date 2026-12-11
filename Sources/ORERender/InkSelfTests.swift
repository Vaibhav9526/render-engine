import AppKit
import CoreText
import Metal
import OREScene

/// These checks use synthetic colours and headless Metal. No screen capture is needed.
public func inkSelfTests() -> [(String, Bool)] {
    var line = Mark(kind: "line", duration: 1, advance: 0.5)
    line.points = [CGPoint(x: 20, y: 34), CGPoint(x: 172, y: 34)]
    line.size = 7
    let stroke = Geometry.stroke(for: line, index: 0)
    let middle = (stroke?.points.count ?? 0) / 2
    var tests: [(String, Bool)] = [
        ("2D strokes bow and taper with normalized reveal distance",
         stroke.map { abs($0.points[middle].y - 34) > 1 && $0.halfWidths[middle] > 2 * $0.halfWidths[0]
             && $0.along.first == 0 && $0.along.last == 1 } ?? false),
        ("3D chips format a number and cycle the four specified colours",
         InkLabelChip.text("Fan", number: 1) == "1 · Fan"
             && InkLabelChip.palette == ["#2D6CDF", "#2A9D6F", "#E8A33A", "#E5483C"]
             && InkLabelChip.fill("unknown", index: 4) == InkLabelChip.fill(nil, index: 0))
    ]
    let twoLines = InkScene(width: 200, height: 140, beats: [
        Beat(say: "", marks: [line, line]), Beat(say: "", marks: [line])
    ], lineDurations: [3, 1])
    let placements = try? InkTiming.plan(twoLines)
    let expected = LinePlanner.plan([line, line], lineDuration: 3)
    tests.append(("2D placement follows LinePlanner and preserves the line rest",
                  placements?.count == 3 && placements?[1].1.start == expected.marks[1].start
                      && placements?[1].1.duration == expected.marks[1].duration && placements?[2].1.start == 3))
    var rushed = twoLines
    rushed.lineDurations = [0.1, 1]
    let rush = try? InkTiming.plan(rushed)
    tests.append(("a short line keeps the next beat on the voice clock",
                  rush?[2].1.start == 0.1 && rush?[0].1.duration == PacingRules().floor))
    InkFonts.ensureRegistered()
    let fonts = [InkFonts.handwriting, InkFonts.label].allSatisfy { name in
        CTFontCopyPostScriptName(CTFontCreateWithName(name as CFString, 16, nil)) as String == name
    }
    tests.append(("both bundled CoreText font families register", fonts))
    if let context = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 256,
                               space: CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        context.setFillColor(gray: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 32, width: 64, height: 32))
        let sampled = context.makeImage().flatMap(InkBackdrop.init(image:))
        let size = InkPoint(64, 64)
        let top = sampled?.luminance(in: SIMD4(25, 6, 10, 8), canvas: size)
        let bottom = sampled?.luminance(in: SIMD4(25, 48, 10, 8), canvas: size)
        tests.append(("2D backdrop samples the correct regions in top-left coordinates",
                      (top ?? 1) < 0.1 && (bottom ?? 0) > 0.9))
    }

    do {
        let scene = InkScene(width: 200, height: 96, beats: [Beat(say: "", marks: [line])])
        let renderer = try InkRenderer(scene: scene)
        func bitmap(_ time: Double, _ color: String) throws -> NSBitmapImageRep? {
            NSBitmapImageRep(data: try renderer.png(at: time, background: color))
        }
        let early = try bitmap(0.4, "#ffffff")
        let late = try bitmap(1.1, "#ffffff")
        let dark = try bitmap(1.1, "#101820")
        func minRed(_ image: NSBitmapImageRep?, _ x: Int) -> CGFloat {
            (23...45).compactMap { image?.colorAt(x: x, y: $0)?.redComponent }.min() ?? 1
        }
        let bright = (23...45).compactMap { dark?.colorAt(x: 90, y: $0)?.redComponent }.max() ?? 0
        tests.append(("2D time map reveals the left before the right, with ink adapting on dark",
                      minRed(early, 52) < 0.35 && minRed(early, 142) > 0.95
                          && minRed(late, 142) < 0.35 && bright > 0.75))
        let withHalo = try renderer.png(at: 1.1, background: "transparent")
        line.halo = false
        let plain = try InkRenderer(scene: InkScene(width: 200, height: 96, beats: [Beat(say: "", marks: [line])]))
        let withoutHalo = try plain.png(at: 1.1, background: "transparent")
        tests.append(("2D contrast halo extends the transparent stroke", withHalo != withoutHalo))
        let box = CGRect(x: 100, y: 100, width: 300, height: 120)
        let inside = InkRenderer.clearOfEdges(CGRect(x: 150, y: 92, width: 80, height: 24), boxes: [box])     // middle inside, on the top edge
        let outside = InkRenderer.clearOfEdges(CGRect(x: 60, y: 90, width: 60, height: 20), boxes: [box])     // middle outside, over the corner
        tests.append(("sketch words: a word in or on a box goes to its middle, one outside moves clear of its edge, a word in the open stays",
                      inside == InkPoint(60, 56) && outside.y < 0 && outside.x == 0
                      && InkRenderer.clearOfEdges(CGRect(x: 210, y: 148, width: 80, height: 24), boxes: [box]) == .zero
                      && InkRenderer.clearOfEdges(CGRect(x: 250, y: 140, width: 80, height: 24), boxes: [box]) == InkPoint(-40, 8)
                      && InkRenderer.clearOfEdges(CGRect(x: 500, y: 140, width: 80, height: 24), boxes: [box]) == .zero))

        let model = StageScene(parts: [StagePart(kind: "box", mat: "steel")])
        let stage = try StageRenderer(scene: model)
        let canvas = CGSize(width: 220, height: 144)
        let initial = stage.projectedParts(at: 0, canvas: canvas)
        let visible = stage.projectedParts(at: 1, canvas: canvas)
        var chip = Mark(kind: "label3d", text: "Fan", duration: 0.25, advance: 0.25)
        chip.partID = 1
        chip.style = "chip"
        chip.at = CGPoint(x: 16, y: 10)
        let marked = InkScene(width: 220, height: 144, beats: [Beat(say: "", marks: [chip])], stage: model)
        let labeled = try InkRenderer(scene: marked)
        let final = NSBitmapImageRep(data: try labeled.png(at: 1, background: "transparent"))
        let blue = final?.colorAt(x: 31, y: 14)
        tests.append(("3D label draws the blue chip from a live stage projection",
                      initial.isEmpty && visible[1] != nil && (blue?.blueComponent ?? 0) > 0.65
                          && (blue?.redComponent ?? 1) < 0.35))
    } catch {
        tests.append(("headless ink render: " + error.localizedDescription, false))
    }
    return tests
}
