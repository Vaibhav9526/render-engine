import AppKit
import ORERender
import OREAgent
import OREScene

/// Small helpers shared by the headless frame previews (`orbit-frames`, `live-frames`): the model's JSON Lines through the real
/// parser and stage builder, PNG crops and contact sheets.
enum FrameKit {
    static let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

    static func scene(beatsFile: String, width: Int = 1440, height: Int = 900) throws -> InkScene {
        let text = try String(contentsOfFile: beatsFile, encoding: .utf8)
        var parser = BeatStreamParser(canvas: CGSize(width: width, height: height))
        var beats: [Int: Beat] = [:]
        for event in parser.feed(text + "\n") { if case let .beatDone(id, beat) = event { beats[id] = beat } }
        let list = (0..<((beats.keys.max() ?? -1) + 1)).map { beats[$0] ?? Beat(say: "", marks: []) }
        return StageBuilder.inkScene(width: width, height: height, beats: list, lineDurations: list.map { _ in 3 })
    }

    static func image(_ png: Data) -> CGImage? { NSBitmapImageRep(data: png)?.cgImage }

    static func write(_ image: CGImage, _ path: String) throws {
        try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }

    static func crop(_ image: CGImage, _ rect: CGRect, zoom: CGFloat) -> CGImage? {
        guard let piece = image.cropping(to: rect.integral) else { return nil }
        let w = Int(rect.width * zoom), h = Int(rect.height * zoom)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(piece, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }

    static func strip(_ crops: [CGImage], columns: Int, to path: String) throws {
        guard let first = crops.first else { return }
        let w = first.width, h = first.height
        let rows = (crops.count + columns - 1) / columns
        guard let ctx = CGContext(data: nil, width: w * columns, height: h * rows, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: w * columns, height: h * rows))
        for (i, crop) in crops.enumerated() {
            ctx.draw(crop, in: CGRect(x: (i % columns) * w, y: (rows - 1 - i / columns) * h, width: w, height: h))
        }
        if let out = ctx.makeImage() { try write(out, path) }
    }
}

/// `ore orbit-frames <dir> [beats.jsonl]`: the model dragged to 6 yaws and a pitched view, as a person would (a drag, then a pause),
/// with labels. Prints how far any label moved in one 30 fps frame while dragging and whether labels ever overlapped.
func orbitFrames(into directory: String, beats: String) throws {
    try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    let scene = try FrameKit.scene(beatsFile: beats)
    let sheet = scene.stageRect ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
    let renderer = try InkRenderer(scene: scene)
    var control = OrbitControl()
    let targets: [(String, Float, Float)] = [("yaw000", 0, 0), ("yaw060", 60, 0), ("yaw120", 120, 0), ("yaw180", 180, 0),
                                             ("yaw240", 240, 0), ("yaw300", 300, 0), ("pitch55", 300, 55)]
    var scene0 = 9.0
    var wall = 1000.0
    var crops: [CGImage] = []
    var worstJump: Float = 0, overlaps = 0, samples = 0
    var previous: [Int: LabelDebug] = [:]
    // Warm up the labels at the authored view.
    for _ in 0..<45 { renderer.setStageView(control.update(now: wall, stageTime: renderer.stageClock(at: scene0))); _ = renderer.labelDebug(at: scene0); scene0 += 1.0 / 30; wall += 1.0 / 30 }
    var currentYaw: Float = 0, currentPitch: Float = 0
    for (name, yawDegrees, pitchDegrees) in targets {
        let goalYaw = yawDegrees * .pi / 180, goalPitch = pitchDegrees * .pi / 180
        // A drag over 0.7 s with an eased speed, then release with no spin.
        let steps = 21
        control.beginDrag(now: wall)
        var lastYaw = currentYaw, lastPitch = currentPitch
        for k in 1...steps {
            let u = Float(k) / Float(steps)
            let e = u * u * (3 - 2 * u)
            let yaw = currentYaw + (goalYaw - currentYaw) * e, pitch = currentPitch + (goalPitch - currentPitch) * e
            wall += 1.0 / 30; scene0 += 1.0 / 30
            control.drag(yaw: yaw - lastYaw, pitch: pitch - lastPitch, now: wall)
            lastYaw = yaw; lastPitch = pitch
            renderer.setStageView(control.update(now: wall, stageTime: renderer.stageClock(at: scene0)))
            let labels = renderer.labelDebug(at: scene0)
            for label in labels where label.alpha > 0.3 && !label.occluded {
                guard let before = previous[label.part], before.alpha > 0.3, label.alpha + 0.0001 >= before.alpha else { continue }
                let jump = max(hypot(label.rect.midX - before.rect.midX, label.rect.midY - before.rect.midY),
                               hypot(label.anchor.x - before.anchor.x, label.anchor.y - before.anchor.y))
                worstJump = max(worstJump, Float(jump))
            }
            previous = Dictionary(labels.map { ($0.part, $0) }, uniquingKeysWith: { _, latest in latest })
            let visible = labels.filter { $0.alpha > 0.3 }.map(\.rect)
            for i in visible.indices { for j in visible.indices where j > i && visible[i].intersects(visible[j]) { overlaps += 1 } }
            samples += 1
        }
        control.endDrag(now: wall)
        currentYaw = goalYaw; currentPitch = goalPitch
        for _ in 0..<12 {
            wall += 1.0 / 30; scene0 += 1.0 / 30
            renderer.setStageView(control.update(now: wall, stageTime: renderer.stageClock(at: scene0)))
            previous = Dictionary(renderer.labelDebug(at: scene0).map { ($0.part, $0) }, uniquingKeysWith: { _, latest in latest })
        }
        guard let frame = FrameKit.image(try renderer.png(at: scene0, background: "#e9edf3")),
              let piece = FrameKit.crop(frame, sheet, zoom: 1) else { continue }
        crops.append(piece)
        try FrameKit.write(piece, "\(directory)/orbit-\(name).png")
    }
    try FrameKit.strip(crops, columns: 4, to: "\(directory)/orbit-sheet.png")
    print(String(format: "orbit-frames: %d frames written to %@; worst label move in one 30 fps drag frame %.1f pt; overlapping label pairs %d of %d drag frames",
                 crops.count, directory, worstJump, overlaps, samples))
}

/// `ore live-frames <beats.jsonl> <out-dir> <first> <last>`: eight frames of the 3D sheet between two scene times, as a strip.
/// The renderer is reused in order, so labels ease as they do live.
func liveFrames(beats: String, into directory: String, first: Double, last: Double) throws {
    try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    let scene = try FrameKit.scene(beatsFile: beats)
    let renderer = try InkRenderer(scene: scene)
    let sheet = renderer.stageInteractionRect(at: .greatestFiniteMagnitude) ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
    var crops: [CGImage] = []
    var t = max(0, first - 0.5)
    for k in 0..<8 {
        let time = first + (last - first) * Double(k) / 7
        while t < time { _ = renderer.labelDebug(at: t); t += 1.0 / 30 }
        guard let frame = FrameKit.image(try renderer.png(at: time, background: "#e9edf3")),
              let piece = FrameKit.crop(frame, sheet, zoom: 1) else { continue }
        crops.append(piece)
        try FrameKit.write(piece, "\(directory)/frame-\(k).png")
    }
    try FrameKit.strip(crops, columns: 4, to: "\(directory)/strip.png")
    print("live-frames: \(crops.count) frames, strip at \(directory)/strip.png")
}
