import AppKit
import ORERender
import OREAgent
import OREScene

/// `ore anim-frames <dir>`: 12 frames each of (a) one label being written (zoomed crop), (b) the turntable over 8 s, (c) the card and
/// stage entry, on a light and a dark backdrop, plus a contact strip per set.
func animFrames(into directory: String) throws {
    try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
    let text = try String(contentsOfFile: "Samples/turbofan-labelled.jsonl", encoding: .utf8)
    func scene(removeCut: Bool) -> InkScene {
        var parser = BeatStreamParser(canvas: CGSize(width: 1440, height: 900))
        var beats: [Int: Beat] = [:]
        for event in parser.feed(text + "\n") { if case let .beatDone(id, beat) = event { beats[id] = beat } }
        let list = (0..<((beats.keys.max() ?? -1) + 1)).map { beats[$0] ?? Beat(say: "", marks: []) }
        var built = StageBuilder.inkScene(width: 1440, height: 900, beats: list, lineDurations: list.map { _ in 3 })
        if removeCut, var stage = built.stage {
            for i in stage.parts.indices { stage.parts[i].shape?.cut = nil }
            built.stage = stage
        }
        return built
    }
    let backdrops = [("light", "#e9edf3"), ("dark", "#14171c")]
    let srgb = CGColorSpace(name: CGColorSpace.sRGB)!

    func image(_ png: Data) -> CGImage? { NSBitmapImageRep(data: png)?.cgImage }
    func write(_ image: CGImage, _ path: String) throws {
        try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
    func strip(_ crops: [CGImage], columns: Int, to path: String) throws {
        guard let first = crops.first else { return }
        let w = first.width, h = first.height
        let rows = (crops.count + columns - 1) / columns
        guard let ctx = CGContext(data: nil, width: w * columns, height: h * rows, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        for (i, crop) in crops.enumerated() {
            ctx.draw(crop, in: CGRect(x: (i % columns) * w, y: (rows - 1 - i / columns) * h, width: w, height: h))
        }
        if let out = ctx.makeImage() { try write(out, path) }
    }
    func crop(_ image: CGImage, _ rect: CGRect, zoom: CGFloat) -> CGImage? {
        guard let piece = image.cropping(to: rect.integral) else { return nil }
        let w = Int(rect.width * zoom), h = Int(rect.height * zoom)
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(piece, in: CGRect(x: 0, y: 0, width: w, height: h))
        return ctx.makeImage()
    }

    // (a) one label being written, zoomed. The label is the one named "Compressor".
    let base = scene(removeCut: false)
    let probe = try InkRenderer(scene: base)
    var t = 0.0, labelStart: Double?
    while t < 8 {
        if probe.labelDebug(at: t).contains(where: { $0.text == "Compressor" }) { labelStart = t; break }
        t += 1.0 / 60
    }
    guard let labelStart else { throw NSError(domain: "anim-frames", code: 1, userInfo: [NSLocalizedDescriptionKey: "no label"]) }
    // Crop box: everything the label and its leader cover over the 12 frames, from a layout run the way live frames run it.
    var box = CGRect.null
    var run = 0.0
    while run <= labelStart + 12 * 0.065 {
        if run >= labelStart, let f = probe.labelDebug(at: run).first(where: { $0.text == "Compressor" }) {
            box = box.union(f.rect).union(CGRect(x: f.anchor.x - 4, y: f.anchor.y - 4, width: 8, height: 8))
        } else { _ = probe.labelDebug(at: run) }
        run += 1.0 / 60
    }
    box = box.insetBy(dx: -12, dy: -10).intersection(CGRect(x: 0, y: 0, width: 1440, height: 900))
    for (name, color) in backdrops {
        let renderer = try InkRenderer(scene: base)
        var crops: [CGImage] = []
        for k in 0..<12 {
            let time = labelStart + Double(k) * 0.065
            var warm = max(0, time - 0.3)
            while warm < time { _ = renderer.labelDebug(at: warm); warm += 1.0 / 30 }
            guard let frame = image(try renderer.png(at: time, background: color)), let piece = crop(frame, box, zoom: 3) else { continue }
            crops.append(piece)
            try write(piece, "\(directory)/label-\(name)-\(String(format: "%02d", k)).png")
        }
        try strip(crops, columns: 3, to: "\(directory)/label-\(name)-strip.png")
    }

    // (b) the turntable over 8 s (the turbofan with its cutaway opened out so it turns instead of swaying).
    let turning = scene(removeCut: true)
    let sheet = turning.stageRect ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
    for (name, color) in backdrops {
        let renderer = try InkRenderer(scene: turning)
        var crops: [CGImage] = []
        for k in 0..<12 {
            let time = Double(k) * 8 / 12
            guard let frame = image(try renderer.png(at: time + 3, background: color)), let piece = crop(frame, sheet, zoom: 0.5) else { continue }
            crops.append(piece)
            try write(piece, "\(directory)/turntable-\(name)-\(String(format: "%02d", k)).png")
        }
        try strip(crops, columns: 4, to: "\(directory)/turntable-\(name)-strip.png")
    }

    // (c) card and stage entry: 12 frames, 0.2 s apart from the start.
    for (name, color) in backdrops {
        let renderer = try InkRenderer(scene: base)
        var crops: [CGImage] = []
        for k in 0..<12 {
            guard let frame = image(try renderer.png(at: Double(k) * 0.2, background: color)),
                  let piece = crop(frame, CGRect(x: 240, y: 40, width: 960, height: 760), zoom: 0.5) else { continue }
            crops.append(piece)
            try write(piece, "\(directory)/entry-\(name)-\(String(format: "%02d", k)).png")
        }
        try strip(crops, columns: 4, to: "\(directory)/entry-\(name)-strip.png")
    }
}
