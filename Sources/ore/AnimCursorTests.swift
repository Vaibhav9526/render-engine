import AppKit
import ORECursor
import OREAgent
import OREApp
import ORERender
import OREScene

private func finite(_ points: [CGPoint]) -> Bool { points.allSatisfy { $0.x.isFinite && $0.y.isFinite } }

private func inkCount(_ renderer: InkRenderer, at time: Double, warm: Bool = false) -> Int {
    guard let png = try? renderer.png(at: time, background: "#F0F2F7"), let rep = NSBitmapImageRep(data: png) else { return -1 }
    var count = 0
    for y in 0..<rep.pixelsHigh {
        for x in 0..<rep.pixelsWide {
            guard let c = rep.colorAt(x: x, y: y) else { continue }
            if warm { if c.redComponent > 0.7 && c.blueComponent < 0.5 && c.redComponent > c.blueComponent + 0.3 { count += 1 } }
            else if abs(c.redComponent - 0.941) + abs(c.greenComponent - 0.949) + abs(c.blueComponent - 0.969) > 0.12 { count += 1 }
        }
    }
    return count
}

private func parse(_ json: String, canvas: CGSize) -> [Beat] {
    var parser = BeatStreamParser(canvas: canvas)
    return parser.feed(json + "\n").compactMap { event in
        if case .beatDone(_, let beat) = event { return beat }
        return nil
    }
}

/// Gooey cursor body, mark draw-on, cursor lead and pill spring. Registered once in `selftest`.
func animCursorTests() {
    gooeyTests()
    drawOnTests()
    cursorLeadTests()
    pillDropTests()
}

private func gooeyTests() {
    let center = CGPoint(x: 50, y: 40)
    func box(_ points: [CGPoint]) -> CGRect {
        let xs = points.map(\.x), ys = points.map(\.y)
        return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
    }
    let rest = GooeyBody.outline(center: center, angle: 0, speed: 0, merge: 0)
    check("gooey: rest is one finite circle with a fixed point count",
          rest.count == GooeyBody.pointCount && finite(rest)
          && rest.allSatisfy { abs(hypot($0.x - center.x, $0.y - center.y) - GooeyBody.restRadius) < 0.01 })
    let rb = box(rest)
    check("gooey: rest bounds are symmetric about the centre",
          abs(rb.midX - center.x) < 0.01 && abs(rb.midY - center.y) < 0.01 && abs(rb.width - rb.height) < 0.01)
    let mirrored = rest.allSatisfy { p in rest.contains { abs($0.x - p.x) < 1e-6 && abs(($0.y - center.y) + (p.y - center.y)) < 1e-6 } }
    check("gooey: every point has a mirror image across the travel axis", mirrored)

    let speeds: [CGFloat] = [0, 100, 250, 450, 700, 900, 1500, 5000]
    let lengths = speeds.map { box(GooeyBody.outline(center: center, angle: 0, speed: $0, merge: 0)).width }
    check("gooey: stretch grows with speed", lengths.prefix(6).adjacentPairs.allSatisfy { $0 < $1 } && lengths[5] > lengths[0] + 6)
    check("gooey: stretch is capped", abs(lengths[5] - lengths[7]) < 1e-9 && abs(lengths[6] - lengths[7]) < 1e-9
          && lengths[7] < 2 * GooeyBody.restRadius + GooeyBody.maxSeparation + 2)
    func waist(_ speed: CGFloat) -> CGFloat {
        let local = GooeyBody.outline(center: .zero, angle: 0, speed: speed, merge: 0)
        let mid = local.filter { abs($0.x) < 0.8 }.map { abs($0.y) }.max() ?? 0
        let widest = local.map { abs($0.y) }.max() ?? 0
        return mid / max(widest, 1e-6)
    }
    check("gooey: fast flight pinches the middle, rest does not", waist(900) < 0.85 && waist(0) > 0.99)

    let triangle = PenCursorStyle.triangle(center: center, size: PenCursorStyle.size)
    check("gooey: merge 1 is exactly the triangle", GooeyBody.outline(center: center, angle: 2.1, speed: 800, merge: 1) == triangle)
    let nearly = GooeyBody.outline(center: center, angle: 2.1, speed: 800, merge: 0.999)
    let sampled = GooeyBody.sampledTriangle(center: center)
    check("gooey: just before the end it is within a hair of the triangle outline",
          zip(nearly, sampled).allSatisfy { hypot($0.x - $1.x, $0.y - $1.y) < 0.05 }
          && sampled.contains(triangle[0]) && sampled.contains(triangle[1]) && sampled.contains(triangle[2]))
    check("gooey: merge schedule is 1 at take-off, 0 in flight, 1 on landing",
          GooeyBody.merge(elapsed: 0, duration: 0.8) == 1 && GooeyBody.merge(elapsed: 0.4, duration: 0.8) == 0
          && GooeyBody.merge(elapsed: 0.8, duration: 0.8) == 1
          && stride(from: 0.62, through: 0.8, by: 0.01).map({ GooeyBody.merge(elapsed: $0, duration: 0.8) })
              .adjacentPairs.allSatisfy { $0 <= $1 })
    var allFinite = true
    for speed in [CGFloat.nan, -5, 0, 1, 800, 1e9, .infinity] {
        for angle in [CGFloat.nan, -7, 0, 1, 3.14, .infinity] {
            for merge in [CGFloat.nan, -1, 0, 0.3, 1, 2, .infinity] {
                allFinite = allFinite && finite(GooeyBody.outline(center: center, angle: angle, speed: speed, merge: merge))
            }
        }
    }
    check("gooey: no NaN or infinity for any input", allFinite)

    // The live motion: a flight carries the gooey state and lands as a plain triangle.
    var motion = CompanionMotion()
    var frames: [CompanionMotion.Frame] = []
    for step in 0...200 {
        let time = Double(step) / 60
        let target = step >= 10 ? CompanionMotion.Target(beat: 0, entry: CGPoint(x: 700, y: 300), tip: CGPoint(x: 740, y: 310)) : nil
        if let frame = motion.step(now: time, mouse: CGPoint(x: 100, y: 100), activity: step < 10 ? .listening : .speaking,
                                   microphone: 0.3, target: target) { frames.append(frame) }
    }
    let flying = frames.compactMap(\.flight)
    check("gooey: the cursor frame carries a flight state only while flying",
          !flying.isEmpty && flying.count < frames.count && frames.first?.flight == nil && frames.last?.flight == nil)
    check("gooey: flight speed and merge are finite and in range",
          flying.allSatisfy { $0.speed.isFinite && $0.speed >= 0 && $0.angle.isFinite && (0...1).contains($0.merge) }
          && (flying.map(\.speed).max() ?? 0) > 300)
}

private extension Sequence {
    var adjacentPairs: [(Element, Element)] { Array(zip(self, self.dropFirst())) }
}

private func drawOnTests() {
    let curves: [MarkDrawOn.Curve] = [.linear, .capsule, .underline, .guide]
    for curve in curves {
        let samples = (0...400).map { MarkDrawOn.progress(curve, u: Double($0) / 400) }
        check("draw-on \(curve): starts at 0, ends at exactly 1, never decreases, finite",
              samples.first == 0 && samples.last == 1 && samples.adjacentPairs.allSatisfy { $0 <= $1 } && samples.allSatisfy { $0.isFinite })
    }
    let raw = (0...400).map { MarkDrawOn.rawProgress(.capsule, u: Double($0) / 400) }
    check("draw-on capsule: overshoots a little and closes exactly (raw peak 1.00 to 1.05, exactly 1 at the end)",
          (raw.max() ?? 0) > 1.005 && (raw.max() ?? 0) < 1.05 && raw.last == 1)
    check("draw-on: capsule and underline are ease-out (past half way at half the time)",
          MarkDrawOn.progress(.capsule, u: 0.5) > 0.8 && MarkDrawOn.progress(.underline, u: 0.5) > 0.7)
    check("draw-on: non-finite or out-of-range time is safe",
          MarkDrawOn.progress(.guide, u: .nan) == 1 && MarkDrawOn.progress(.guide, u: -3) == 0 && MarkDrawOn.progress(.capsule, u: 9) == 1
          && MarkDrawOn.progress(.capsule, elapsed: 1, duration: 0) == 1)

    let spring = (0...250).map { MarkDrawOn.tagScale(elapsed: Double($0) / 1000) }
    check("tag spring: starts at 0.7, peaks about 1.04, ends at exactly 1 at 0.25 s",
          abs(spring[0] - 0.7) < 1e-9 && (1.03...1.06).contains(spring.max() ?? 0) && spring.last == 1
          && MarkDrawOn.tagScale(elapsed: 0.3) == 1 && MarkDrawOn.tagScale(elapsed: .nan) == 1)
    check("tag spring: no visible step at the end and the peak comes before 0.2 s",
          abs(spring[249] - 1) < 0.01 && (spring.firstIndex(of: spring.max()!) ?? 999) < 200)

    let canvas = CGSize(width: 300, height: 100)
    let kinds: [(String, String, Double)] = [
        ("capsule", #"{"do":"capsule","rect":[70,34,160,32],"pad":4}"#, 0.45),
        ("underline", #"{"do":"underline","pts":[[60,66],[240,66]]}"#, 0.3),
        ("ring", #"{"do":"ring","at":[150,50],"r":34}"#, 0.55),
        ("marquee", #"{"do":"marquee","rect":[50,16,200,68]}"#, 0.55),
        ("tag", #"{"do":"tag","at":[150,70],"text":"kick"}"#, 0.25),
    ]
    for (kind, json, duration) in kinds {
        let mark = parse(#"{"say":"x","marks":[\#(json)]}"#, canvas: canvas).first?.marks.first
        check("draw-on: \(kind) takes \(duration) s by default", abs((mark?.duration ?? 0) - duration) < 1e-9)
    }

    // The renderer follows the curve: ease-out shows more ink early than a linear reveal would.
    func scene(_ json: String, lineDuration: Double) -> InkScene? {
        let beats = parse(#"{"say":"x","marks":[\#(json)]}"#, canvas: canvas)
        return beats.isEmpty ? nil : InkScene(width: 300, height: 100, beats: beats, lineDurations: [lineDuration])
    }
    for (kind, json, duration) in kinds where kind != "tag" {
        guard let scene = scene(json, lineDuration: duration), let renderer = try? InkRenderer(scene: scene) else {
            check("draw-on: \(kind) renders", false); continue
        }
        let counts = [0.1, 0.25, 0.5, 0.75, 1.0].map { inkCount(renderer, at: $0 * duration) }
        let full = Double(max(counts[4], 1))
        let eased = Double(counts[1]) / full
        let linearShare = kind == "marquee" || kind == "ring" ? 0.25 : 0.25
        check("draw-on: \(kind) stroke grows monotonically and reveals early (25% of the time shows over \(Int(linearShare * 100 + 15))% of the ink)",
              counts.adjacentPairs.allSatisfy { $0 <= $1 } && counts[0] > 0 && eased > linearShare + 0.15)
    }
    if let scene = scene(kinds[4].1, lineDuration: 0.25), let renderer = try? InkRenderer(scene: scene) {
        let counts = [0.03, 0.12, 0.25].map { inkCount(renderer, at: $0, warm: true) }
        check("tag spring is applied by the renderer: small, then overshooting, then settled",
              counts[0] < counts[2] && Double(counts[1]) > Double(counts[2]) * 1.03)
    } else { check("tag renders", false) }
}

private func cursorLeadTests() {
    let json = """
    {"say":"Look here and here.","marks":[{"do":"ring","at":[40,40],"r":20},{"do":"capsule","rect":[200,100,120,30]},{"do":"underline","pts":[[60,200],[260,200]]},{"do":"tag","at":[400,60],"text":"this one"},{"do":"ring","at":[420,220],"r":24}]}
    """
    let canvas = CGSize(width: 520, height: 300)
    let beats = parse(json, canvas: canvas)
    check("cursor lead: the five marks parse", beats.first?.marks.count == 5)
    let natural = (beats.first?.marks.dropLast().reduce(0) { $0 + $1.advance } ?? 0) + (beats.first?.marks.last?.duration ?? 0)
    let scene = InkScene(width: 520, height: 300, beats: beats, lineDurations: [natural])
    let pen = PenPath(scene: scene)
    let arrivals = pen.arrivals
    check("cursor lead: one arrival per mark", arrivals.count == 5)
    let names = ["capsule", "underline", "tag", "ring"]
    for (offset, name) in names.enumerated() {
        let item = arrivals[offset + 1]
        let before = pen.position(at: item.arrival - 0.12) ?? .zero
        let atArrival = pen.position(at: item.arrival + 0.001) ?? .zero
        let justBeforeStart = pen.position(at: item.start - 0.001) ?? .zero
        func near(_ a: CGPoint, _ b: CGPoint) -> Bool { hypot(a.x - b.x, a.y - b.y) < 1.0 }
        check("cursor lead: the guide cursor is at the \(name) target before it starts drawing",
              item.arrival < item.start - 0.05 && near(atArrival, item.point) && near(justBeforeStart, item.point)
              && !near(before, item.point))
    }
}

private func pillDropTests() {
    let count = 4   // three suggestions and Clear, which is last
    let starts = (0..<count).map { PillDrop.delay(index: $0) }
    check("pills: staggered 0.08 s apart in order, Clear last",
          starts == [0, 0.08, 0.16, 0.24].map { $0 } || zip(starts, starts.dropFirst()).allSatisfy { abs($1 - $0 - 0.08) < 1e-9 })
    let early = (0..<count).map { PillDrop.pose(index: $0, elapsed: 0.1).opacity }
    check("pills: they appear one after another (earlier pills are visible before later ones)",
          early[0] > early[1] && early[1] > 0 && early[2] == 0 && early[3] == 0)
    let start = PillDrop.pose(index: 0, elapsed: 0)
    check("pills: a pill starts above its place, small and invisible", start.offset == PillDrop.dropDistance && start.opacity == 0 && start.scale < 1)
    let end = (0..<count).map { PillDrop.pose(index: $0, elapsed: PillDrop.delay(index: $0) + PillDrop.settleTime + 0.01) }
    check("pills: all settle exactly in place", end.allSatisfy { $0.offset == 0 && $0.scale == 1 && $0.opacity == 1 })
    let path = (0...200).map { PillDrop.pose(index: 0, elapsed: Double($0) / 250) }
    check("pills: the spring overshoots slightly (below its place and bigger than full size), by under 15 percent",
          (path.map(\.offset).min() ?? 0) < -0.3 && (path.map(\.offset).min() ?? 0) > -PillDrop.dropDistance * 0.15
          && (path.map(\.scale).max() ?? 1) > 1.003 && (path.map(\.scale).max() ?? 1) < 1.1)
    check("pills: the spring settles within half a second", PillDrop.settleTime < 0.5)
    let fade = (0...20).map { PillDrop.exitOpacity(elapsed: Double($0) * 0.01) }
    check("pills: fade out takes 0.18 s, from 1 to 0, never rising",
          PillDrop.fadeOut == 0.18 && fade[0] == 1 && fade[18] == 0 && fade[20] == 0 && fade.adjacentPairs.allSatisfy { $0 >= $1 })
    var finitePoses = true
    for index in [-1, 0, 3, 99] {
        for time in [Double.nan, -1, 0, 0.2, 5, .infinity] {
            let p = PillDrop.pose(index: index, elapsed: time)
            finitePoses = finitePoses && p.offset.isFinite && p.scale.isFinite && p.opacity.isFinite
        }
    }
    check("pills: no NaN for any index or time", finitePoses && PillDrop.exitOpacity(elapsed: .nan) == 0)
}
