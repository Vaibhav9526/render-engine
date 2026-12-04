import AppKit
import ORERender
import OREScene

/// Headless 360-degree spin check for the default 3D labels. The model turns once over 12 s (0.52 rad/s, much faster than the
/// product's turntable) and the layout runs every 1/30 s, so per-frame movement is a worst case. Every 10th frame is one of 36 angles.
func labelTests() {
    do {
        // Detector: a pin buried in a housing is occluded, a part standing clear is not.
        let hidden = StageScene(orbit: 0, parts: [
            StagePart(kind: "box", pos: SIMD3(0, 0, 0), scale: SIMD3(3, 3, 3), mat: "steel"),
            StagePart(kind: "cylinder", pos: SIMD3(0, 0, 0), scale: SIMD3(0.4, 0.4, 0.4), mat: "brass"),
            StagePart(kind: "cylinder", pos: SIMD3(5, 0, 0), scale: SIMD3(0.8, 0.8, 0.8), mat: "brass")])
        var inner = Mark(kind: "label3d", text: "Pin", duration: 0.2, advance: 0.1)
        inner.partID = 2
        var outer = Mark(kind: "label3d", text: "Lamp", duration: 0.2, advance: 0.1)
        outer.partID = 3
        let scene = InkScene(width: 800, height: 500, beats: [Beat(say: "", marks: [inner, outer])], stage: hidden)
        let renderer = try InkRenderer(scene: scene)
        let frames = (0..<60).map { renderer.labelDebug(at: 4 + Double($0) / 30) }
        let last = frames.last ?? []
        let pin = last.first { $0.text == "Pin" }, lamp = last.first { $0.text == "Lamp" }
        check("a part buried inside another is occluded and its label fades; a clear part keeps its label",
              pin?.occluded == true && (pin?.alpha ?? 1) < 0.3 && lamp?.occluded == false && (lamp?.alpha ?? 0) > 0.95)
    } catch {
        check("label occlusion fixture: \(error.localizedDescription)", false)
    }

    do {
        let engine = try JSONDecoder().decode(StageScene.self, from: Data(contentsOf: URL(fileURLWithPath: "Samples/stage3d-engine.json")))
        var model = engine
        model.orbit = Float(2 * Double.pi / 12)
        let names = ["Camshaft", "Big gear", "Small gear", "Left rod", "Centre rod", "Right rod", "Left piston", "Centre piston",
                     "Right piston", "Left valve", "Right valve", "Return spring"]
        let picks = [4, 5, 6, 7, 8, 9, 10, 11, 12, 28, 30, 20].filter { $0 <= model.parts.count }
        let marks = picks.enumerated().map { i, part -> Mark in
            var m = Mark(kind: "label3d", text: names[i], duration: 0.2, advance: 0.15)
            m.partID = part
            return m
        }
        var title = Mark(kind: "text", text: "Three cylinder engine", duration: 0.4, advance: 0.2)
        title.at = CGPoint(x: 32, y: 26)
        title.size = 39
        let scene = InkScene(width: engine.width ?? 1080, height: engine.height ?? 720,
                             beats: [Beat(say: "", marks: [title] + marks)], stage: model)
        spinCheck("engine", try InkRenderer(scene: scene), from: 7, canvas: CGSize(width: scene.width, height: scene.height))
    } catch {
        check("engine spin fixture: \(error.localizedDescription)", false)
    }

    do {
        var text = try String(contentsOfFile: "Samples/window-lever.json", encoding: .utf8)
        text = text.replacingOccurrences(of: "\"orbit\":-0.08", with: "\"orbit\":0.5236")
            .replacingOccurrences(of: "\"answerEnd\": 8", with: "\"answerEnd\": 60")
        let scene = try JSONDecoder().decode(InkScene.self, from: Data(text.utf8))
        spinCheck("lever", try InkRenderer(scene: scene), from: 8, canvas: CGSize(width: scene.width, height: scene.height))
    } catch {
        check("lever spin fixture: \(error.localizedDescription)", false)
    }
}

private func spinCheck(_ name: String, _ renderer: InkRenderer, from start: Double, canvas: CGSize) {
    // Run the layout from t = 0 so every label is created the way it is live, then watch one full turn.
    var t = 0.0
    while t < start { _ = renderer.labelDebug(at: t); t += 1.0 / 30 }
    var sides: [String: Bool] = [:]
    var previous: [String: LabelDebug] = [:]
    var flips = 0, overlaps = 0, gapBreaks = 0, jumps = 0, pointsAtHidden = 0, outside = 0, headingHits = 0
    var maxStep: CGFloat = 0, maxAnchorStep: CGFloat = 0, hiddenRun: [String: Int] = [:], labelCount = 0
    for frame in 0..<360 {
        let time = start + Double(frame) / 30
        let labels = renderer.labelDebug(at: time)
        let obstacles = renderer.labelObstacles(at: time)
        labelCount = max(labelCount, labels.count)
        for a in labels {
            if let known = sides[a.text], known != a.isLeft { flips += 1 }
            sides[a.text] = a.isLeft
            if let p = previous[a.text] {
                let step = hypot(a.rect.minX - p.rect.minX, a.rect.minY - p.rect.minY)
                let anchorStep = hypot(a.anchor.x - p.anchor.x, a.anchor.y - p.anchor.y)
                maxStep = max(maxStep, step)
                maxAnchorStep = max(maxAnchorStep, anchorStep)
                if step > 8 || anchorStep > 12 { jumps += 1 }
            }
            hiddenRun[a.text] = a.occluded ? (hiddenRun[a.text] ?? 0) + 1 : 0
            if (hiddenRun[a.text] ?? 0) > 12 && a.alpha > 0.5 { pointsAtHidden += 1 }
            if a.rect.minX < -1 || a.rect.maxX > canvas.width + 1 || a.rect.minY < -1 || a.rect.maxY > canvas.height + 1 { outside += 1 }
            for o in obstacles where labelOverlapsText(a.rect, o) { headingHits += 1 }
            for b in labels where b.text < a.text {
                if a.rect.intersects(b.rect) { overlaps += 1 }
                let gap = max(a.rect.minY, b.rect.minY) - min(a.rect.maxY, b.rect.maxY)
                if a.isLeft == b.isLeft, gap < 13.9, a.rect.minX < b.rect.maxX, b.rect.minX < a.rect.maxX { gapBreaks += 1 }
            }
            previous[a.text] = a
        }
    }
    check("\(name): \(labelCount) labels stay on one side for a full 360 degree turn", flips == 0 && labelCount >= 3)
    check("\(name): no two labels overlap and columns keep 14 pt spacing", overlaps == 0 && gapBreaks == 0)
    check("\(name): labels move at most 8 pt per frame (max \(String(format: "%.1f", maxStep)), leader end \(String(format: "%.1f", maxAnchorStep)))",
          jumps == 0)
    check("\(name): a label whose part is hidden is faded, and no label leaves the canvas", pointsAtHidden == 0 && outside == 0)
    check("\(name): labels keep clear of headings (middle-band test)", headingHits == 0)
}

private func labelOverlapsText(_ a: CGRect, _ b: CGRect) -> Bool {
    let a0 = a.minY + 0.2 * a.height, a1 = a.minY + 0.8 * a.height
    let b0 = b.minY + 0.2 * b.height, b1 = b.minY + 0.8 * b.height
    return min(a.maxX, b.maxX) - max(a.minX, b.minX) > 3 && min(a1, b1) - max(a0, b0) > 1
}
