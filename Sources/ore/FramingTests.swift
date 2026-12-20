import AppKit
import ORERender
import OREAgent
import OREScene
import simd

/// Checks for part bounds that come from the real generated meshes (occlusion, label anchors, sheet sizing) and for the camera that
/// fits the visible extents, with the cutaway sway.
func framingTests() {
    let section = agentScene([stageLine(#"{"kind":"cushion","size":[2,2,2],"cutFacing":true,"thick":0.08},{"kind":"sphere","r":0.24},{"kind":"sphere","r":0.1,"pos":[1,1,4]}"#,
                                        camera: #""camera":{"orbit":0},"#), labelLine([("2","Core")])])
    let sectionRenderer = try? InkRenderer(scene: section)
    let visible = sectionRenderer?.labelDebug(at: 8).first { $0.text == "Core" }
    check("shared camera cut exposes an uncut inner part to the label ray",
          section.stage?.parts.first?.shape?.cutFacing == true && visible?.occluded == false)
    let assembly = agentScene([
        stageLine(#"{"kind":"box","name":"base","size":[4,1,3],"pos":[2,1,0]}"#),
        stageLine(#"{"kind":"cyl","name":"post","r":0.25,"h":3,"attach":"Base:top"},{"kind":"box","name":"arm","size":[2,1,1],"rot":[0,0,90],"attach":"post:right"},{"kind":"sphere","name":"free","r":1,"attach":"missing:top","pos":[3,4,5]}"#)
    ]).stage?.parts ?? []
    check("face joints across beats respect rotation and preserve unresolved positions",
          assembly.count == 4 && assembly[1].pos == SIMD3(2,3,0)
          && simd_distance(assembly[2].pos ?? .zero, SIMD3(2.75,3,0)) < 0.001
          && assembly[3].pos == SIMD3(3,4,5))
    let column = agentScene([stageLine(#"{"kind":"box","size":[1,0.34,1]},{"kind":"cyl","r":0.075,"h":1.55,"pos":[0,0.15,0]},{"kind":"sphere","r":0.13,"pos":[0,1.7,0]}"#)])
    check("a strut authored from its lower end reaches the next joint",
          abs((column.stage?.parts.dropFirst().first?.pos?.y ?? 0) - 0.925) < 0.001)
    if var stage = agentScene([stageLine(#"{"kind":"box","size":[2,1,2]},{"kind":"box","size":[1,1,1],"pos":[0,1.5,0]}"#)]).stage,
       let joint = try? JSONDecoder().decode(StageSolver.Joint.self, from: Data(#"{"move":2,"onto":1,"face":"top"}"#.utf8)) {
        check("visual check closes a detached part exactly once",
              StageSeating.closeGap(joint, in: &stage) && stage.parts[1].pos == SIMD3(0,1,0)
              && !StageSeating.closeGap(joint, in: &stage))
        stage.parts[1].pos = SIMD3(0,1.5,0)
        stage.parts.append(StagePart(kind: "box", pos: SIMD3(0,2.5,0)))
        check("visual check cannot pull a connected assembly apart", !StageSeating.closeGap(joint, in: &stage))
        stage.parts.removeAll()
        check("visual check rejects missing part indices", !StageSeating.closeGap(joint, in: &stage))
    } else { check("visual check fixture builds", false) }
    let live = StageSchedule.start(index: 0)
    let isolated = StageSchedule.$preview.withValue([77]) {
        StageSchedule.use(parts: [])
        return StageSchedule.start(index: 0)
    }
    check("review frames leave the live build clock unchanged", isolated == 77 && StageSchedule.start(index: 0) == live)
    occlusionWithGeneratorParts()
    boundsMatchMeshes()
    sheetSizingMatchesRenderer()
    cameraFillsTheSheet()
}

// MARK: Helpers

private func agentScene(_ lines: [String], width: Int = 1440, height: Int = 900) -> InkScene {
    var parser = BeatStreamParser(canvas: CGSize(width: CGFloat(width), height: CGFloat(height)))
    var beats: [Int: Beat] = [:]
    for event in parser.feed(lines.joined(separator: "\n") + "\n") { if case let .beatDone(id, beat) = event { beats[id] = beat } }
    let list = (0..<((beats.keys.max() ?? -1) + 1)).map { beats[$0] ?? Beat(say: "", marks: []) }
    return StageBuilder.inkScene(width: width, height: height, beats: list, lineDurations: list.map { _ in 3 })
}

private func stageLine(_ parts: String, camera: String = "") -> String {
    "{\"say\":\"x\",\"marks\":[{\"do\":\"card\",\"rect\":[300,90,840,620],\"text\":\"t\",\"board\":\"dot\"},"
        + "{\"do\":\"stage3d\",\"stageID\":\"s\",\"rect\":[320,130,800,540],\(camera)\"parts\":[\(parts.replacingOccurrences(of: "\n", with: ""))]}]}"
}

private func labelLine(_ names: [(String, String)]) -> String {
    "{\"say\":\"y\",\"marks\":[" + names.map { "{\"do\":\"label3d\",\"stageID\":\"s\",\"partID\":\"\($0.0)\",\"text\":\"\($0.1)\"}" }.joined(separator: ",") + "]}"
}

private let turbofanPath = "Samples/turbofan-labelled.jsonl"

private func turbofanScene() -> InkScene? {
    guard let text = try? String(contentsOfFile: turbofanPath, encoding: .utf8) else { return nil }
    return agentScene(text.split(separator: "\n").map(String.init))
}

// MARK: 1. Occlusion with generator parts

private func occlusionWithGeneratorParts() {
    let shell = "{\"kind\":\"lathe\",\"id\":\"shell\",\"axis\":\"x\",\"profile\":[[0.9,-1.2],[1.0,-0.4],[1.0,0.4],[0.9,1.2]],\"thick\":0.05,\"seg\":64,\"mat\":\"alu\"%@}"
    let pin = "{\"kind\":\"cyl\",\"id\":\"pin\",\"axis\":\"x\",\"r\":0.06,\"h\":0.5,\"mat\":\"brass\"}"
    let blade = "{\"kind\":\"box\",\"id\":\"blade\",\"pos\":[0,1.5,0],\"size\":[0.3,0.3,0.3],\"mat\":\"steel\"}"
    let labels = labelLine([("pin", "Pin"), ("blade", "Blade")])
    func verdict(_ shellExtra: String, camera: String, from: Double, frames: Int) -> [(pin: LabelDebug?, blade: LabelDebug?)] {
        let parts = [String(format: shell, shellExtra), pin, blade].joined(separator: ",")
        let scene = agentScene([stageLine(parts, camera: camera), labels])
        guard let renderer = try? InkRenderer(scene: scene) else { return [] }
        // Warm the layout from t = 0 the way live frames do, then read.
        var t = 0.0
        while t < from { _ = renderer.labelDebug(at: t); t += 1.0 / 30 }
        return (0..<frames).map { i in
            let found = renderer.labelDebug(at: from + Double(i) * 0.5)
            return (found.first { $0.text == "Pin" }, found.first { $0.text == "Blade" })
        }
    }
    // A closed lathe shell with a pin on its axis: the pin is behind the wall, the blade on top of it is in view.
    let closed = verdict("", camera: "\"camera\":{\"orbit\":0},", from: 7, frames: 6)
    check("generator parts: a pin inside a lathe nacelle is occluded and fades; a blade on the outside keeps its label",
          closed.count == 6 && closed.allSatisfy { $0.pin?.occluded == true && ($0.pin?.alpha ?? 1) < 0.8
              && $0.blade?.occluded == false && ($0.blade?.alpha ?? 0) > 0.95 })
    // The same shell cut open on one side and left to the default camera: the pin is seen through the cut for the whole sway.
    let cut = verdict(",\"cut\":180,\"cutAt\":90", camera: "", from: 7, frames: 50)
    check("generator parts: a cutaway left to the default camera keeps the pin visible through a whole sway (not hidden half the time)",
          cut.count == 50 && cut.allSatisfy { $0.pin?.occluded == false && ($0.pin?.alpha ?? 0) > 0.95 })
}

// MARK: 2. Bounds from meshes

private func approximateMatches(_ part: StagePart) -> (ok: Bool, detail: String) {
    guard let box = StageRepair.approximateBounds(of: part) else { return (false, "no bounds") }
    let stats = StageMeshProbe.stats(for: part)
    let cut = (part.shape?.cut ?? 0) > 0
    let low = stats.low * stats.uniform, high = stats.high * stats.uniform
    let size = simd_max(high - low, SIMD3(repeating: 0.05))
    let tolerance = size * 0.04 + SIMD3(repeating: 0.02)
    // Never smaller than the mesh; and for an uncut part, not much bigger either.
    let contains = box.low.x <= low.x + tolerance.x && box.low.y <= low.y + tolerance.y && box.low.z <= low.z + tolerance.z
        && box.high.x >= high.x - tolerance.x && box.high.y >= high.y - tolerance.y && box.high.z >= high.z - tolerance.z
    let tight = simd_abs(box.low - low).max() <= tolerance.max() && simd_abs(box.high - high).max() <= tolerance.max()
    let detail = "approx \(box.low) \(box.high) mesh \(low) \(high)"
    return (contains && (cut || tight), detail)
}

private func boundsMatchMeshes() {
    let parts = """
    {"kind":"box","id":"b","size":[1,0.4,0.6],"bevel":0.03},
    {"kind":"cyl","id":"c","r":0.4,"h":1.2,"bevel":0.02},
    {"kind":"cyl","id":"cx","axis":"x","r":0.3,"h":2},
    {"kind":"cone","id":"k","r":0.5,"h":1},
    {"kind":"tube","id":"t","r":0.5,"inner":0.4,"h":0.8},
    {"kind":"sphere","id":"s","r":0.4},
    {"kind":"capsule","id":"cap","r":0.2,"h":1},
    {"kind":"glowring","id":"ring","axis":"x","r":0.56,"tube":0.09},
    {"kind":"gear","id":"g","teeth":14,"r":0.5,"w":0.2},
    {"kind":"spring","id":"sp","r":0.3,"wire":0.04,"h":1.2,"coils":6},
    {"kind":"lathe","id":"cone","axis":"x","pos":[1.5,0,0],"profile":[[0,0],[0.34,0],[0.31,0.25],[0.2,0.55],[0.09,0.8],[0,0.98]],"seg":48},
    {"kind":"lathe","id":"nac","axis":"x","profile":[[0.88,-2.0],[1.0,-1.9],[1.04,-1.6],[1.02,-0.8],[0.98,0.4],[0.9,1.4],[0.7,2.0]],"thick":0.045,"seg":72},
    {"kind":"lathe","id":"cutshell","axis":"x","profile":[[0.88,-2.0],[1.04,-1.6],[0.98,0.4],[0.7,2.0]],"thick":0.045,"cut":180,"cutAt":90,"seg":72},
    {"kind":"box","id":"fan","size":[0.035,0.5,0.22],"bevel":0.012,"around":{"n":20,"axis":"x","offset":[0,0.69,0],"twist":28}},
    {"kind":"box","id":"vanes","size":[0.03,0.4,0.12],"bevel":0.008,"around":{"n":18,"axis":"y","offset":[0.72,0,0],"twist":-18}},
    {"kind":"cyl","id":"discs","axis":"x","r":0.4,"h":0.05,"bevel":0.01,"copies":{"n":7,"step":[0.17,0,0]}},
    {"kind":"box","id":"cb","size":[0.02,0.1,0.07],"around":{"n":26,"axis":"x","offset":[0,0.45,0],"twist":24},"copies":{"n":7,"step":[0.17,0,0]}},
    {"kind":"box","id":"st","size":[1,1,1],"stretch":[2,0.5,1]}
    """
    let scene = agentScene([stageLine(parts)])
    guard let all = scene.stage?.parts, all.count == 18 else { check("bounds fixture parsed (18 parts, got \(scene.stage?.parts.count ?? -1))", false); return }
    var misses: [String] = []
    for (i, part) in all.enumerated() {
        let result = approximateMatches(part)
        if !result.ok { misses.append("part \(i + 1) \(part.kind): \(result.detail)") }
    }
    check("approximateBounds follows the real meshes for 18 generator parts (offset lathe, around ring, copies, axis, stretch)\(misses.isEmpty ? "" : ": " + misses.joined(separator: "; "))",
          misses.isEmpty)
    // Rings and copies reach where the generator puts them: 20 fan blades offset 0.69 along y reach about 0.69 + half a blade in y and z.
    if let fan = all.first(where: { $0.pos == nil && ($0.shape?.around?.n ?? 0) == 20 }), let box = StageRepair.approximateBounds(of: fan) {
        let reach = simd_max(simd_abs(box.low), simd_abs(box.high))
        check("a radial row of 20 blades reaches about 0.8 around its axis (x thin: \(reach.x), y: \(reach.y), z: \(reach.z))",
              reach.x < 0.1 && reach.y > 0.7 && reach.y < 0.95 && abs(reach.y - reach.z) < 0.1)
    }
    if let copies = all.first(where: { $0.shape?.copies?.n == 7 && $0.shape?.around == nil }), let box = StageRepair.approximateBounds(of: copies) {
        check("7 copies at 0.17 steps span 6 x 0.17 plus one disc along x (\(box.high.x - box.low.x))",
              abs((box.high.x - box.low.x) - (6 * 0.17 + 0.8)) < 0.1 || abs((box.high.x - box.low.x) - (6 * 0.17 + 0.05)) < 0.1)
    }
}

// MARK: 3. Sheet sizing

private func sheetSizingMatchesRenderer() {
    guard let scene = turbofanScene(), let stage = scene.stage else { check("turbofan sample parses", false); return }
    // The union of the real meshes (position plus real bounds) against the extents the sheet is sized from.
    var low = SIMD3<Float>(repeating: .infinity), high = -low
    for part in stage.parts {
        let stats = StageMeshProbe.stats(for: part)
        let pos = part.pos ?? .zero
        low = simd_min(low, pos + stats.low * stats.uniform)
        high = simd_max(high, pos + stats.high * stats.uniform)
    }
    let real = high - low
    let extents = StageBuilder.extents(of: stage.parts)
    let ratio = extents / real
    check("sheet extents of the turbofan agree with its real meshes within 6 percent (\(ratio))",
          ratio.x > 0.94 && ratio.x < 1.06 && ratio.y > 0.94 && ratio.y < 1.06 && ratio.z > 0.94 && ratio.z < 1.06)
    // Against the render: the bounding box of the pixels at the side-on moment of the sway, in the sheet's own aspect.
    guard let sheet = scene.stageRect else { return }
    let canvas = CGSize(width: 1440, height: 900)
    let direct = StageBuilder.sheetRect(parts: stage.parts, requested: nil, canvas: canvas)
    check("the sheet is the one the beat builder made (\(Int(direct.width)) x \(Int(direct.height)))", abs(direct.height - sheet.height) < 80)
    var render = stage
    render.width = Int(sheet.width)
    render.height = Int(sheet.height)
    // The model's width over height changes through the sway (side-on is widest), so compare with the mean over a whole cycle.
    let aspects = (0..<8).compactMap { k in alphaBox(of: render, at: 4 + Double(k) * 3).map { $0.width / $0.height } }
    if aspects.count == 8 {
        let mean = aspects.reduce(0, +) / 8
        let sheetAspect = Double(sheet.width / sheet.height) / StageBuilder.labelRoom
        check("the sheet aspect (without label room) agrees with the rendered model's mean over the sway (\(String(format: "%.2f", sheetAspect)) vs \(String(format: "%.2f", mean)))",
              abs(sheetAspect / mean - 1) < 0.15)
    } else {
        check("turbofan renders for the sheet comparison", false)
    }
}

/// Bounding box of the pixels the stage draws at `time`, in fractions of the canvas (0 ... 1).
private func alphaBox(of stage: StageScene, at time: Double) -> (minX: Double, minY: Double, maxX: Double, maxY: Double, width: Double, height: Double)? {
    guard let renderer = try? StageRenderer(scene: stage), let png = try? renderer.png(at: time, background: "transparent"),
          let image = NSBitmapImageRep(data: png) else { return nil }
    var minX = image.pixelsWide, minY = image.pixelsHigh, maxX = -1, maxY = -1
    for y in 0..<image.pixelsHigh {
        for x in 0..<image.pixelsWide where (image.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.5 {
            minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
        }
    }
    guard maxX >= minX else { return nil }
    let w = Double(image.pixelsWide), h = Double(image.pixelsHigh)
    return (Double(minX) / w, Double(minY) / h, Double(maxX + 1) / w, Double(maxY + 1) / h, Double(maxX + 1 - minX), Double(maxY + 1 - minY))
}

// MARK: 4. Framing

private func cameraFillsTheSheet() {
    guard let scene = turbofanScene(), var stage = scene.stage, let sheet = scene.stageRect else { check("turbofan sample parses for framing", false); return }
    stage.width = Int(sheet.width / 2)
    stage.height = Int(sheet.height / 2)
    var fills: [Double] = [], clipped = 0, sizes: [Double] = [], steps: [Double] = []
    var previous: Double?
    for k in 0..<49 {
        let time = 12 + Double(k) * 0.5              // one full 24 s sway, parts all grown in (reveals now run through each beat)
        guard let box = alphaBox(of: stage, at: time) else { clipped += 1; continue }
        let width = box.maxX - box.minX, height = box.maxY - box.minY
        fills.append(max(width, height))
        sizes.append(width * height)
        if box.minX < 0.004 || box.minY < 0.004 || box.maxX > 0.996 || box.maxY > 0.996 { clipped += 1 }
        if let previous { steps.append(abs(width * height / previous - 1)) }
        previous = width * height
    }
    let least = fills.min() ?? 0
    check("the turbofan fills its sheet over a whole sway: the long side of the model is at least 65 percent (min \(String(format: "%.0f", least * 100)) percent), nothing touches the edge",
          fills.count == 49 && least >= 0.65 && clipped == 0)
    let jump = steps.max() ?? 1
    check("the fitted camera eases: the model's size changes by at most 6 percent (area) per half second over the sway (max \(String(format: "%.1f", jump * 100)) percent)",
          jump < 0.06)

    // The label pass runs every frame: with a real mesh ray test on the turbofan's thousands of triangles it must stay cheap.
    if let renderer = try? InkRenderer(scene: scene) {
        var t = 0.0
        while t < 8 { _ = renderer.labelDebug(at: t); t += 1.0 / 30 }
        let start = Date()
        for i in 0..<60 { _ = renderer.labelDebug(at: 8 + Double(i) / 30) }
        let perFrame = Date().timeIntervalSince(start) * 1000 / 60
        check("label anchoring on the turbofan costs \(String(format: "%.2f", perFrame)) ms per frame (limit 8)", perFrame < 8)
    }

    // A model with no orbit asked for sways gently round its three-quarter view (never a full turn), and orbit zero holds still.
    let plain = "{\"kind\":\"box\",\"id\":\"a\",\"size\":[2,0.5,0.5]},{\"kind\":\"cyl\",\"id\":\"c\",\"pos\":[0.5,0.5,0],\"r\":0.2,\"h\":0.6}"
    func centreX(_ camera: String, _ time: Double) -> Double? {
        guard var s = agentScene([stageLine(plain, camera: camera)]).stage, let r = try? StageRenderer(scene: { s.width = 400; s.height = 300; return s }()) else { return nil }
        return r.projectedParts(at: time, canvas: CGSize(width: 400, height: 300))[2].map { Double($0.x) }
    }
    if let a = centreX("", 6), let b = centreX("", 9), let c = centreX("\"camera\":{\"orbit\":0},", 6), let d = centreX("\"camera\":{\"orbit\":0},", 9) {
        check("no orbit asked for: the model sways (cylinder moves \(Int(abs(a - b))) pt); orbit 0 holds still (\(Int(abs(c - d))) pt)",
              abs(a - b) > 5 && abs(c - d) < 0.5)
    } else {
        check("turntable fixture renders", false)
    }
}
