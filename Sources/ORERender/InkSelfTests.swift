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
    let guided = PenPath(scene: twoLines, renderedRoutes: [3: [CGPoint(x: 11, y: 19), CGPoint(x: 33, y: 45)]], firstMark: 3)
    tests.append(("the guide follows the rendered stroke after earlier beats", guided.entry == CGPoint(x: 11, y: 19)))
    let placements = try? InkTiming.plan(twoLines)
    let expected = LinePlanner.plan([line, line], lineDuration: 3)
    tests.append(("2D placement follows LinePlanner and preserves the line rest",
                  placements?.count == 3 && placements?[1].1.start == expected.marks[1].start
                      && placements?[1].1.duration == expected.marks[1].duration && placements?[2].1.start == 3))
    var rushed = twoLines
    rushed.lineDurations = [0.1, 1]
    var dense = rushed
    dense.beats[0].say = "Two lines."
    let spoken = try? InkTiming.plan(dense)
    tests.append(("dense spoken ink ends before the next sentence", spoken.map {
        $0.count == 3 && $0[1].1.start + $0[1].1.duration <= $0[2].1.start + 1e-8
    } ?? false))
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

    let area = CGRect(x: 130, y: 150, width: 300, height: 220)
    let busy = BackdropTiles(uniform: 0.15, busy: true)
    func page(_ mark: Mark, _ tiles: BackdropTiles?) -> Mark? {
        let scene = InkScene(width: 800, height: 600, beats: [Beat(say: "Example", marks: [mark])])
        return InkRenderer.page(scene: scene, ink: area, tiles: tiles, tone: 0.15)
    }
    var dim = line
    dim.color = "#222222"
    tests.append(("adaptive paper covers busy or low contrast sketches, never screen guides",
                  page(line, busy)?.rect?.contains(area) == true && page(line, nil) == nil
                  && page(dim, nil)?.board == "dot" && page(Mark(kind: "ring", duration: 1, advance: 1), busy) == nil))
    var sheet = LiveSheet()
    let canvas = CGSize(width: 800, height: 600)
    let firstPage = sheet.sketchPage(page(line, busy), canvas: canvas)
    var extended = firstPage
    extended?.rect = CGRect(x: 110, y: 120, width: 550, height: 350)
    tests.append(("live sketch paper stays fixed through new strokes and changing contrast",
                  firstPage?.rect?.contains(extended?.rect ?? .null) == true &&
                  sheet.sketchPage(extended, canvas: canvas) == firstPage && sheet.sketchPage(nil, canvas: canvas) == firstPage))
    var stage = StageScene(rect: area, parts: [StagePart(kind: "box")])
    stage.frameless = true
    stage.backing = "light"
    var scene = InkScene(width: 800, height: 600, beats: [], stage: stage)
    sheet.placeStage(in: &scene)
    let viewport = scene.stageRect
    scene.stage?.rect = CGRect(x: 30, y: 30, width: 180, height: 400)
    scene.stage?.parts.append(StagePart(kind: "cyl", pos: SIMD3(0, 6, 0)))
    scene.stage?.backing = nil
    sheet.placeStage(in: &scene)
    tests.append(("live 3D viewport and backing stay fixed as a tall part joins a wide base",
                  viewport != nil && scene.stage?.rect == viewport && scene.stageRect == viewport && scene.stage?.backing == "light"))
    var bright = line
    bright.color = "#FFCC44"
    let mixed = InkScene(width: 800, height: 600, beats: [Beat(say: "Example", marks: [dim, bright, bright, bright])])
    tests.append(("one dark accent on a bright sketch keeps the calm screen visible",
                  InkRenderer.page(scene: mixed, ink: area, tiles: nil, tone: 0.1) == nil))
    tests.append(("busy screen separates coloured models too",
                  ModelTone.backing(parts: [StagePart(kind: "sphere", mat: "paint:red")], backdrop: nil,
                                    tiles: busy, under: area, canvas: CGSize(width: 800, height: 600)) == "light"))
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
        var region = Mark(kind: "curve", duration: 1, advance: 1)
        region.points = [CGPoint(x: 20, y: 12), CGPoint(x: 160, y: 12), CGPoint(x: 20, y: 84), CGPoint(x: 20, y: 12)]
        region.tint = "#FF0000"
        let filled = try InkRenderer(scene: InkScene(width: 200, height: 96, beats: [Beat(say: "", marks: [region])]))
        let image = NSBitmapImageRep(data: try filled.png(at: 1.1, background: "#FFFFFF"))
        tests.append(("sketch tint follows the asymmetric contour",
                      (image?.colorAt(x: 100, y: 22)?.greenComponent ?? 1) < 0.6 &&
                      (image?.colorAt(x: 100, y: 75)?.greenComponent ?? 0) > 0.95))
        let withHalo = try renderer.png(at: 1.1, background: "transparent")
        line.halo = false
        let plain = try InkRenderer(scene: InkScene(width: 200, height: 96, beats: [Beat(say: "", marks: [line])]))
        let withoutHalo = try plain.png(at: 1.1, background: "transparent")
        tests.append(("2D contrast halo extends the transparent stroke", withHalo != withoutHalo))
        let box = CGRect(x: 100, y: 100, width: 300, height: 120)
        let moved = InkRenderer.clearOfArrows(CGRect(x: 30, y: 50, width: 70, height: 20),
                                              arrows: [(CGPoint(x: 0, y: 60), CGPoint(x: 180, y: 60))],
                                              busy: [], canvas: CGRect(x: 0, y: 0, width: 200, height: 120))
        tests.append(("sketch labels move away from arrow shafts", moved.maxY < 54 || moved.minY > 66))
        tests.append(("a heading in the upper margin stays above its illustration",
                      InkRenderer.clearOfEdges(CGRect(x: 120, y: 112, width: 80, height: 20), boxes: [box]) == .zero))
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
