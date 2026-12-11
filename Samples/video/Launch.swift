import AppKit
import AVFoundation
import ImageIO
import OREAgent
import ORECursor
import ORERender
import OREScene

let work = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let media = URL(fileURLWithPath: "docs/media", isDirectory: true)
let accent: UInt32 = 0x3d7cff
let paper: UInt32 = 0xf3f5fa
let night: UInt32 = 0x101622
let grey: UInt32 = 0x9dabc3
let dark: UInt32 = 0x172438

func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: alpha)
}
func eased(_ value: Double) -> Double {
    let x = max(0, min(1, value))
    return x * x * (3 - 2 * x)
}
func bitmap(_ w: Int, _ h: Int) -> CGContext {
    CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
              space: CGColorSpace(name: CGColorSpace.sRGB)!,
              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}
func image(_ file: URL) throws -> CGImage {
    guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
        throw CocoaError(.fileReadCorruptFile)
    }
    return image
}
func png(_ image: CGImage, _ url: URL) throws {
    let target = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(target, image, nil)
    guard CGImageDestinationFinalize(target) else { throw CocoaError(.fileWriteUnknown) }
}

struct Surface {
    let c: CGContext
    var height: CGFloat { CGFloat(c.height) }

    func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
        CGRect(x: x, y: height - y - h, width: w, height: h)
    }
    func panel(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ hex: UInt32, radius: CGFloat = 0) {
        let r = rect(x, y, w, h)
        c.setFillColor(rgb(hex))
        c.addPath(CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil))
        c.fillPath()
    }
    func line(_ points: [(CGFloat, CGFloat)], _ hex: UInt32, width: CGFloat = 1) {
        guard let first = points.first else { return }
        c.setStrokeColor(rgb(hex))
        c.setLineWidth(width)
        c.setLineJoin(.round)
        c.setLineCap(.round)
        c.move(to: CGPoint(x: first.0, y: height - first.1))
        for (x, y) in points.dropFirst() { c.addLine(to: CGPoint(x: x, y: height - y)) }
        c.strokePath()
    }
    func type(_ string: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat,
              _ color: UInt32, _ weight: NSFont.Weight = .medium, alpha: CGFloat = 1) {
        let old = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        let text = NSAttributedString(string: string, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: weight),
            .foregroundColor: NSColor(cgColor: rgb(color, alpha))!,
            .kern: size > 56 ? -size * 0.042 : 0,
        ])
        text.draw(at: CGPoint(x: x, y: height - y - text.size().height))
        NSGraphicsContext.current = old
    }
    func photo(_ image: CGImage, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, radius: CGFloat = 0) {
        let frame = rect(x, y, w, h)
        c.saveGState()
        c.addPath(CGPath(roundedRect: frame, cornerWidth: radius, cornerHeight: radius, transform: nil))
        c.clip()
        c.draw(image, in: frame)
        c.restoreGState()
    }
    func edgeFade(from start: CGFloat, to end: CGFloat, color: UInt32) {
        let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                  colors: [rgb(color), rgb(color, 0)] as CFArray, locations: [0, 1])!
        c.drawLinearGradient(gradient, start: CGPoint(x: start, y: 0), end: CGPoint(x: end, y: 0), options: [])
    }
    func glow(_ color: UInt32, x: CGFloat, y: CGFloat, radius: CGFloat, opacity: CGFloat) {
        let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                  colors: [rgb(color, opacity), rgb(color, 0)] as CFArray, locations: [0, 1])!
        let point = CGPoint(x: x, y: height - y)
        c.drawRadialGradient(gradient, startCenter: point, startRadius: 0, endCenter: point, endRadius: radius, options: [])
    }
}

func backdrop(_ slug: String) throws -> String {
    let target = work.appendingPathComponent("\(slug)-backdrop.png")
    let s = Surface(c: bitmap(1440, 900))
    let light = slug == "point" || slug == "chart"
    s.panel(0, 0, 1440, 900, light ? 0xe7ecf5 : night)
    if light {
        s.panel(190, 205, 1060, 522, 0xcdd7e8, radius: 26)
        s.panel(191, 206, 1058, 520, 0xfcfdff, radius: 25)
        s.panel(207, 226, 9, 9, accent, radius: 4.5)
        s.type("WORKBENCH  /  SAMPLE", 230, 224, 14, 0x63728a, .semibold)
        s.line([(192, 294), (1248, 294)], 0xe2e8f2)
        if slug == "point" {
            s.panel(1047, 233, 138, 46, 0x1b3157, radius: 12)
            s.type("Export   ↗", 1072, 241, 22, 0xffffff, .semibold)
            s.type("Studio plan", 256, 333, 45, dark, .semibold)
            s.type("Client handoff", 259, 397, 23, 0x586b89)
            for (i, word) in ["Floor plan", "Materials", "Lighting"].enumerated() {
                let x = CGFloat(258 + i * 304)
                s.panel(x, 480, 260, 150, [0xe8effb, 0xeef3ec, 0xf5eee6][i], radius: 14)
                s.line([(x + 28, 550), (x + 93, 520), (x + 166, 557), (x + 229, 526)], 0xa5b6d0, width: 2)
                s.type(word, x + 18, 591, 17, dark, .semibold)
            }
        } else {
            s.type("Queue depth", 256, 318, 42, dark, .semibold)
            s.type("Jobs waiting", 260, 380, 20, 0x61728b)
            for y in [435.0, 492, 549, 606, 663] { s.line([(297, y), (1122, y)], 0xe1e8f3) }
            s.type("80", 260, 423, 16, 0x657892)
            s.type("0", 271, 649, 16, 0x657892)
            s.type("09:00", 302, 673, 16, 0x657892)
            s.type("12:00", 677, 673, 16, 0x657892)
            s.type("15:00", 1065, 673, 16, 0x657892)
            s.line([(320, 528), (404, 496), (482, 508), (574, 464), (662, 481),
                    (700, 433), (729, 590), (833, 609), (947, 594), (1100, 610)], 0x465c7c, width: 5)
        }
    } else {
        s.glow(0x244f9e, x: 745, y: 495, radius: 650, opacity: slug == "sketch" ? 0.61 : 0.42)
        if slug == "sketch" {
            for y in stride(from: 335, through: 765, by: 24) {
                for x in stride(from: 210, through: 1230, by: 24) {
                    s.panel(CGFloat(x), CGFloat(y), 1.6, 1.6, 0x354868, radius: 0.8)
                }
            }
        }
    }
    try png(s.c.makeImage()!, target)
    return target.path
}

final class Take {
    let renderer: InkRenderer
    let path: PenPath
    let scene: InkScene
    let background: String
    let labels: [(name: String, begin: Double)]
    var previousParts: Set<Int> = []
    var partFocus: (id: Int, begin: Double)?
    var follower: PenFollower?
    var lastTime = -1.0

    init(_ slug: String) throws {
        background = try backdrop(slug)
        let filename = work.appendingPathComponent("\(slug).jsonl")
        var parser = BeatStreamParser(canvas: CGSize(width: 1440, height: 900))
        let beats = parser.feed(try String(contentsOf: filename, encoding: .utf8) + "\n").compactMap { event -> Beat? in
            if case .beatDone(_, let beat) = event { return beat }
            return nil
        }
        guard !beats.isEmpty, beats.allSatisfy({ !$0.marks.isEmpty }) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        StageBuilder.frameless = true
        StageBuilder.backdropTiles = BackdropTiles(image: try image(URL(fileURLWithPath: background)))
        scene = StageBuilder.inkScene(width: 1440, height: 900, beats: beats, lineDurations: beats.map { _ in 3 })
        path = PenPath(scene: scene)
        renderer = try InkRenderer(scene: scene)
        let origin = scene.stageStart ?? 0
        labels = try InkTimeline.plan(scene).compactMap { mark, placement in
            guard mark.kind == "label3d", let name = mark.text else { return nil }
            return (name, StageEntry.labelStart(requested: placement.start, stageOrigin: origin, partID: mark.partID))
        }
    }

    func frame(_ time: Double, guide: Bool) throws -> CGImage {
        if scene.stage != nil {
            renderer.setStageView(StageUserView(yaw: -0.28 + 0.17 * sin(Float(time) * 0.57)))
        }
        let data = try renderer.png(at: time, background: background)
        let raw = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithData(data as CFData, nil)!, 0, nil)!
        guard guide else { return raw }
        let visible = scene.stage == nil ? [:] : renderer.partPoints(at: time)
        let keys = Set(visible.keys)
        if let next = keys.subtracting(previousParts).max() { partFocus = (next, time) }
        previousParts = keys
        let currentLabel = labels.last { name, begin in
            time >= begin && time < begin + LabelWriteOn.duration(characters: name.count)
        }
        var tip: CGPoint?
        if let (name, begin) = currentLabel,
           let label = renderer.labelDebug(at: time).first(where: { $0.text == name && $0.alpha > 0 }) {
            let state = LabelWriteOn.state(elapsed: time - begin, characters: name.count)
            tip = GuideInkTip.position(anchor: label.anchor, attach: label.attach, rect: label.rect,
                                      leaderProgress: Double(state.leaderProgress), visibleCharacters: state.visibleCharacters,
                                      characterCount: name.count,
                                      glyphEdges: LabelWriteOn.glyphEdges(text: name, fontName: LabelWriteOn.labelFontName, size: 24))
        } else if scene.stage == nil {
            tip = path.position(at: time) ?? path.entry
        } else if let focus = partFocus, time - focus.begin < 0.55 {
            tip = visible[focus.id]
        }
        guard let tip else { return raw }
        if follower == nil || time <= lastTime { follower = PenFollower(at: CGPoint(x: tip.x + 78, y: tip.y - 37)) }
        follower?.step(toward: tip, elapsed: min(time - lastTime, 0.085))
        lastTime = time
        let s = Surface(c: bitmap(1440, 900))
        s.photo(raw, 0, 0, 1440, 900)
        func draw(_ p: CGPoint, _ size: CGFloat, _ hex: UInt32, _ alpha: CGFloat) {
            let points = PenCursorStyle.triangle(center: p, size: size)
            s.c.setFillColor(rgb(hex, alpha))
            s.c.move(to: CGPoint(x: points[0].x, y: 900 - points[0].y))
            for point in points.dropFirst() { s.c.addLine(to: CGPoint(x: point.x, y: 900 - point.y)) }
            s.c.closePath()
            s.c.fillPath()
        }
        if let follower {
            draw(follower.ghost, 11, 0x8d9bba, follower.ghostOpacity)
            draw(follower.position, 21, 0x2f6bff, 1)
        }
        return s.c.makeImage()!
    }
}

func plate(_ image: CGImage, _ source: CGRect, on s: Surface, _ destination: CGRect) {
    guard let crop = image.cropping(to: source.integral) else { return }
    s.photo(crop, destination.minX, destination.minY, destination.width, destination.height)
}

struct Film {
    let point: Take
    let chart: Take
    let sketch: Take
    let fan: Take
    let opener: Take
    let card: Take
    let speaking: CGImage
    let caption: CGImage

    init() throws {
        point = try Take("point")
        chart = try Take("chart")
        sketch = try Take("sketch")
        fan = try Take("fan")
        opener = try Take("fan")
        card = try Take("card")
        speaking = try image(work.appendingPathComponent("notch/notch-speaking.png"))
        caption = try image(work.appendingPathComponent("notch/caption.png"))
    }

    func draw(_ t: Double, _ context: CGContext) throws {
        let s = Surface(c: context)
        precondition(context.width == 1920 && context.height == 1080)
        s.panel(0, 0, 1920, 1080, night)
        let light = t >= 3 && t < 9
        let ink: UInt32 = light ? dark : 0xf3f6ff
        let hint: UInt32 = light ? 0x3e5580 : grey
        let middle = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        var section = ""
        var question = ""
        var takeAway = ""
        var start = 0.0
        if t < 3 {
            let frame = try opener.frame(8.12 + t * 0.66, guide: false)
            plate(frame, CGRect(x: 250 - t * 6, y: 77 - t * 3, width: 946, height: 786),
                  on: s, CGRect(x: 710, y: 0, width: 1299, height: 1080))
            s.edgeFade(from: 710, to: 895, color: night)
            s.glow(0x244f9e, x: 350, y: 690, radius: 600, opacity: 0.19)
            s.type("ORE", 111, 112, 30, 0x91b8ff, .bold)
            let a = eased((t + 0.12) / 0.35)
            s.type("Ask your screen.", 104, 325 - 18 * a, 83, ink, .bold, alpha: a)
            s.type("See the answer.", 104, 422 - 18 * a, 83, ink, .bold, alpha: a)
            s.type("An overlay that draws while you work.", 111, 551, 29, hint)
        } else if t < 5.95 {
            start = 3
            section = "01   /   SCREEN GUIDANCE"
            question = "Where do I export this?"
            let a = 1 + 0.11 * eased((t - 3.35) / 1.45)
            let frame = try point.frame((t - 3) * 1.03, guide: true)
            let width = 1312 / a
            plate(frame, CGRect(x: 64 + (1312 - width) * 0.72, y: 32, width: width, height: width * 0.5625),
                  on: s, middle)
            takeAway = "Use Export in the top right."
        } else if t < 9 {
            start = 5.95
            section = "02   /   ON-SCREEN EXPLANATION"
            question = "When did the queue clear?"
            let frame = try chart.frame((t - 5.95) * 0.97, guide: true)
            plate(frame, CGRect(x: 64, y: 30, width: 1312, height: 738), on: s, middle)
            takeAway = "The queue drops at noon."
        } else if t < 14 {
            start = 9
            section = "03   /   LIVE SKETCH"
            question = "Sketch a thermostat feedback loop."
            let frame = try sketch.frame((t - 9) * 1.78, guide: true)
            plate(frame, CGRect(x: 128, y: 215, width: 1184, height: 666), on: s, middle)
            takeAway = "Measure. Compare. Adjust. Repeat."
        } else if t < 21.75 {
            start = 14
            section = "04   /   MOVING 3D"
            question = "How does a desk fan work?"
            let local = (t - 14) * 1.22
            let frame = try fan.frame(local, guide: true)
            // Shift the image down slightly to reserve room for the film title above the upper label.
            plate(frame, CGRect(x: 50, y: 37, width: 1340, height: 754),
                  on: s, CGRect(x: 0, y: 68, width: 1920, height: 1080))
            takeAway = local < 3 ? "The motor drives the shaft." :
                       local < 6 ? "The blades turn with the shaft." : "The shroud stays still."
        } else if t < 23.10 {
            start = 21.75
            section = "05   /   INFO CARD"
            question = "Which fan speed should I use?"
            let frame = try card.frame((t - 21.75) * 3.5, guide: false)
            plate(frame, CGRect(x: 224, y: 210, width: 992, height: 558), on: s, middle)
        } else if t < 24.85 {
            start = 23.10
            section = "06   /   SPOKEN ANSWERS"
            question = "Sometimes a sentence is enough."
            s.glow(0x244f9e, x: 960, y: 550, radius: 640, opacity: 0.39)
            plate(speaking, CGRect(x: 0, y: 0, width: 604, height: 65), on: s,
                  CGRect(x: 701, y: 335, width: 518, height: 56))
            s.photo(caption, 520, 532, 880, 123)
        } else {
            s.glow(0x224caa, x: 960, y: 505, radius: 610, opacity: 0.5)
            let a = eased((t - 24.85) / 0.35)
            s.panel(920, 300, 80, 5, accent, radius: 2.5)
            s.type("ORE", 786, 333 - 12 * a, 162, ink, .bold, alpha: a)
            s.type("Explore the repo  ↗", 801, 550, 38, ink, .semibold, alpha: a)
            s.type("Vaibhav9526/render-engine", 797, 625, 25, hint, .medium, alpha: a)
        }
        if !section.isEmpty {
            let p = eased((t - start + 0.1) / 0.29)
            s.type(section, 109, 68, 19, light ? 0x2c5ed0 : 0x91b8ff, .bold, alpha: p)
            s.type(question, 104, 104 + (1 - p) * 10, 60, ink, .bold, alpha: p)
            if !takeAway.isEmpty {
                s.panel(105, 970, 4, 42, accent, radius: 2)
                s.type(takeAway, 126, 970, 29, ink, .semibold)
            }
        }
        // A brief dip gives the sketch-to-stage cut room to land.
        if (13.86..<14.12).contains(t) {
            let amount = CGFloat(1 - abs(t - 13.99) / 0.13) * 0.28
            s.c.setFillColor(rgb(night, amount))
            s.c.fill(s.rect(0, 0, 1920, 1080))
        }
        if t < 24.85 {
            s.line([(110, 1047), (1810, 1047)], light ? 0xc1cde0 : 0x2c3d5d, width: 2)
            s.line([(110, 1047), (111 + 1699 * t / 24.85, 1047)], accent, width: 2)
        }
    }
}

func encode(_ target: URL, width: Int, height: Int, frames: Int, bitrate: Int,
            render: (Int) throws -> CGImage) throws {
    try? FileManager.default.removeItem(at: target)
    let writer = try AVAssetWriter(outputURL: target, fileType: .mp4)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264,
        AVVideoWidthKey: width, AVVideoHeightKey: height,
        AVVideoCompressionPropertiesKey: [
            AVVideoAverageBitRateKey: bitrate, AVVideoExpectedSourceFrameRateKey: 30,
            AVVideoMaxKeyFrameIntervalKey: 30, AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
        ],
        AVVideoColorPropertiesKey: [
            AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
            AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
            AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
        ],
    ])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
    ])
    writer.add(input)
    guard writer.startWriting(), let pool = adaptor.pixelBufferPool else {
        throw writer.error ?? CocoaError(.fileWriteUnknown)
    }
    writer.startSession(atSourceTime: .zero)
    for i in 0..<frames {
        while !input.isReadyForMoreMediaData {
            if writer.status != .writing { throw writer.error ?? CocoaError(.fileWriteUnknown) }
            Thread.sleep(forTimeInterval: 0.002)
        }
        let image = try render(i)
        var pixel: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pixel) == kCVReturnSuccess, let pixel else {
            throw CocoaError(.fileWriteUnknown)
        }
        CVPixelBufferLockBaseAddress(pixel, [])
        let context = CGContext(data: CVPixelBufferGetBaseAddress(pixel), width: width, height: height, bitsPerComponent: 8,
                                bytesPerRow: CVPixelBufferGetBytesPerRow(pixel), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        CVPixelBufferUnlockBaseAddress(pixel, [])
        guard adaptor.append(pixel, withPresentationTime: CMTime(value: Int64(i), timescale: 30)) else {
            throw writer.error ?? CocoaError(.fileWriteUnknown)
        }
        if i % 90 == 0 { print("\(target.lastPathComponent): \(i)/\(frames)") }
    }
    writer.endSession(atSourceTime: CMTime(value: Int64(frames), timescale: 30))
    input.markAsFinished()
    let signal = DispatchSemaphore(value: 0)
    writer.finishWriting { signal.signal() }
    signal.wait()
    guard writer.status == .completed else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
}

func mux(_ video: URL, _ audio: URL, _ target: URL) async throws {
    let composition = AVMutableComposition()
    for (url, type) in [(video, AVMediaType.video), (audio, AVMediaType.audio)] {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: type).first,
              let stream = composition.addMutableTrack(withMediaType: type, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        try stream.insertTimeRange(CMTimeRange(start: .zero, duration: CMTime(value: 27, timescale: 1)),
                                   of: track, at: .zero)
    }
    try? FileManager.default.removeItem(at: target)
    guard let job = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough) else {
        throw CocoaError(.fileWriteUnknown)
    }
    job.shouldOptimizeForNetworkUse = true
    try await job.export(to: target, as: .mp4)
}

let film = try Film()
func frame(_ time: Double) throws -> CGImage {
    let context = bitmap(1920, 1080)
    try film.draw(time, context)
    return context.makeImage()!
}

if CommandLine.arguments.last == "--samples" {
    for take in [film.point, film.chart, film.sketch, film.fan, film.card] {
        print(try InkTimeline.plan(take.scene).map { "\($0.mark.kind): \($0.placement.start) + \($0.placement.duration)" })
        print(take.labels)
    }
    for time in [0.65, 3.2, 4.9, 6.2, 8.3, 10.0, 13.5, 15.5, 17.6, 20.2, 22.95, 24.1, 25.75] {
        try png(frame(time), work.appendingPathComponent(String(format: "sample-%05.2f.png", time)))
    }
} else {
    try png(frame(1.1), media.appendingPathComponent("ore-launch-poster.png"))
    let tempVideo = work.appendingPathComponent("silent.mp4")
    try encode(tempVideo, width: 1920, height: 1080, frames: 810, bitrate: 3_550_000) {
        try frame(Double($0) / 30)
    }
    try await mux(tempVideo, work.appendingPathComponent("mix.m4a"), media.appendingPathComponent("ore-launch.mp4"))
    let preview = try Take("fan")
    try encode(media.appendingPathComponent("ore-launch-loop.mp4"), width: 960, height: 540, frames: 180, bitrate: 620_000) { i in
        // The preview plays a forward/back orbit, meeting frame zero at the seam.
        let phase = Double(i) / 180 * 2 * .pi
        let t = 9.10 + (1 - cos(phase)) * 1.35
        let context = bitmap(1920, 1080)
        let s = Surface(c: context)
        let frame = try preview.frame(t, guide: false)
        s.panel(0, 0, 1920, 1080, night)
        plate(frame, CGRect(x: 38, y: 61, width: 1364, height: 767), on: s,
              CGRect(x: 0, y: 0, width: 1920, height: 1080))
        s.type("ORE", 109, 78, 30, 0x91b8ff, .bold)
        s.type("Ask your screen. See the answer.", 104, 882, 60, paper, .bold)
        return context.makeImage()!
    }
}
