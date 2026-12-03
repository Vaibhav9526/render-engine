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
    InkFonts.ensureRegistered()
    let fonts = [InkFonts.handwriting, InkFonts.label].allSatisfy { name in
        CTFontCopyPostScriptName(CTFontCreateWithName(name as CFString, 16, nil)) as String == name
    }
    tests.append(("both bundled CoreText font families register", fonts))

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

        let model = StageScene(parts: [StagePart(kind: "box", mat: "steel")])
        let stage = try StageRenderer(scene: model)
        let canvas = CGSize(width: 220, height: 144)
        let initial = stage.projectedParts(at: 0, canvas: canvas)
        let visible = stage.projectedParts(at: 1, canvas: canvas)
        var chip = Mark(kind: "label3d", text: "Fan", duration: 0.25, advance: 0.25)
        chip.partID = 1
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
