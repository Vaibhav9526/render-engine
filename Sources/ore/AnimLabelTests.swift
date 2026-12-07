import AppKit
import ORERender
import OREAgent
import OREScene

/// Checks for the 3D label write-on, the turntable and the card/stage entry timing (docs/animation/3d-labels.md).
func animLabelTests() {
    // MARK: Label write-on
    var lastVisible = -1.0, lastLeader: Float = -1, monotonic = true
    var firstLeader: Double?, firstText: Double?
    var t = 0.0
    while t <= 2.0 {
        let s = LabelWriteOn.state(elapsed: t, characters: 12)
        if s.visibleCharacters < lastVisible || s.leaderProgress < lastLeader || s.visibleCharacters > 12 { monotonic = false }
        lastVisible = s.visibleCharacters; lastLeader = s.leaderProgress
        if firstLeader == nil, s.leaderProgress > 0 { firstLeader = t }
        if firstText == nil, s.visibleCharacters > 0 { firstText = t }
        t += 1.0 / 240
    }
    check("label write-on: visible characters and leader progress never go backwards, and stop at the character count", monotonic)
    check("label write-on: the leader starts before the first letter (leader \(firstLeader ?? -1) s, text \(firstText ?? -1) s)",
          (firstLeader ?? 9) < (firstText ?? 0))
    let end = LabelWriteOn.state(elapsed: 3, characters: 12)
    check("label write-on: a 12 letter label is written in about 0.5 s and the leader lands in 0.35 s",
          abs(LabelWriteOn.duration(characters: 12) - LabelWriteOn.textLead - 0.5) < 0.001
              && LabelWriteOn.state(elapsed: 0.35, characters: 12).leaderProgress == 1
              && end.visibleCharacters == 12 && end.penStrength == 0 && end.leaderOvershoot == 0)
    let settle = (0..<40).map { LabelWriteOn.state(elapsed: 0.35 + Double($0) * 0.005, characters: 12).leaderOvershoot }
    check("label write-on: the leader settles with 1 to 2 pt of overshoot (max \(settle.max() ?? 0))",
          (settle.max() ?? 0) >= 1 && (settle.max() ?? 9) <= 2)
    let mid = LabelWriteOn.state(elapsed: LabelWriteOn.textLead + 4.5 / 24, characters: 12)
    check("label write-on: a letter in progress is part written (fractional glyph progress) and eased out (\(mid.visibleCharacters))",
          mid.visibleCharacters > 4.5 && mid.visibleCharacters < 5 && mid.penStrength == 1)
    check("label write-on: no characters, bad times and negative times stay at rest",
          LabelWriteOn.state(elapsed: 1, characters: 0).visibleCharacters == 0
              && LabelWriteOn.state(elapsed: -1, characters: 5).leaderProgress == 0
              && LabelWriteOn.state(elapsed: .nan, characters: 5).visibleCharacters == 0)

    // Glyph boundaries: one cell per character (grapheme cluster), ASCII and non-Latin; right to left falls back to a sweep.
    func edges(_ text: String) -> [Float]? { LabelWriteOn.glyphEdges(text: text, fontName: LabelWriteOn.labelFontName, size: 20) }
    for sample in ["Compressor", "Front fan", "压气机", "Größe", "Café ☕"] {
        let e = edges(sample)
        check("glyph edges: \"\(sample)\" has \(sample.count) letters (\(e.map { $0.count - 1 } ?? -1)) with increasing edges",
              e.map { $0.count == sample.count + 1 && zip($0, $0.dropFirst()).allSatisfy { $0 <= $1 } } ?? false)
    }
    let arabic = edges("مرحبا")
    check("glyph edges: right to left text falls back to a plain sweep (or has increasing edges)",
          arabic == nil || zip(arabic!, arabic!.dropFirst()).allSatisfy { $0 <= $1 })

    // MARK: Turntable
    let motion = TurntableMotion()
    var maxStep: Float = 0, previous = motion.angle(at: 0), monotone = true
    var tt: Float = 1.0 / 60
    while tt < 30 {
        let a = motion.angle(at: tt)
        maxStep = max(maxStep, a - previous)
        if a < previous { monotone = false }
        previous = a
        tt += 1.0 / 60
    }
    let turn = motion.angle(at: 20) - motion.angle(at: 6)
    check("turntable: starts at rest, never reverses, and never steps more than one frame of full speed (\(maxStep))",
          motion.angle(at: 0) == 0 && monotone && maxStep <= motion.omega / 60 + 1e-5)
    check("turntable: a full turn takes 14 s at speed (\(turn) rad over 14 s)", abs(turn - 2 * .pi) < 1e-3)
    check("turntable: it eases in (speed after 0.1 s is under 10 percent of full)",
          (motion.angle(at: 0.1) - motion.angle(at: 0.0)) / 0.1 < 0.1 * motion.omega)
    let wobble = stride(from: Float(0), to: 30, by: 0.05).map { motion.pitchWobble(at: $0) }
    let limit = 2 * Float.pi / 180
    check("turntable: pitch wobble stays within 2 degrees (max \(wobble.map { abs($0) }.max()! * 180 / .pi)) and starts at 0",
          wobble.allSatisfy { abs($0) <= limit + 1e-6 } && wobble[0] == 0 && wobble.map { abs($0) }.max()! > 0.9 * limit)
    let fast = TurntableMotion(secondsPerTurn: 1, easeIn: 0, pitchAmplitude: 0)
    check("turntable: it is parameterised, so a test can run it fast (1 s per turn)",
          abs(fast.angle(at: 1) - 2 * .pi) < 1e-5 && fast.pitchWobble(at: 1) == 0)

    // MARK: Card and stage entry
    check("card entry: scales 0.94 to 1 and fades in over 0.45 s, ease-out",
          StageEntry.cardProgress(elapsed: 0) == 0 && StageEntry.cardProgress(elapsed: 0.45) == 1
              && StageEntry.cardScale(progress: 0) == 0.94 && StageEntry.cardScale(progress: 1) == 1
              && StageEntry.cardProgress(elapsed: 0.1125) > 0.5)
    check("stage entry: part i has grown at (i + 1) * 0.12 + 0.65 s, and a label never starts before that",
          abs(StageEntry.partGrown(index: 0) - 0.77) < 1e-6 && abs(StageEntry.partGrown(index: 7) - 1.61) < 1e-6
              && StageEntry.labelStart(requested: 0.2, stageOrigin: 1, partID: 8) > 2.6
              && StageEntry.labelStart(requested: 9, stageOrigin: 1, partID: 8) == 9
              && StageEntry.labelStart(requested: 0.2, stageOrigin: 1, partID: nil) == 0.2)

    // In a real scene: eight parts and their labels in the same beat; each label appears only after its part has grown.
    do {
        let parts = (1...8).map { "{\"kind\":\"box\",\"id\":\"p\($0)\",\"pos\":[\(Double($0) - 4.5),0,0],\"size\":[0.5,0.5,0.5]}" }.joined(separator: ",")
        let labels = (1...8).map { "{\"do\":\"label3d\",\"stageID\":\"s\",\"partID\":\"p\($0)\",\"text\":\"Part \($0)\"}" }.joined(separator: ",")
        let line = "{\"say\":\"x\",\"marks\":[{\"do\":\"card\",\"rect\":[300,90,840,620],\"text\":\"t\",\"board\":\"dot\"},"
            + "{\"do\":\"stage3d\",\"stageID\":\"s\",\"rect\":[320,130,800,540],\"parts\":[\(parts)]},\(labels)]}"
        var parser = BeatStreamParser(canvas: CGSize(width: 1440, height: 900))
        var beats: [Int: Beat] = [:]
        for event in parser.feed(line + "\n") { if case let .beatDone(id, beat) = event { beats[id] = beat } }
        let list = (0..<((beats.keys.max() ?? -1) + 1)).map { beats[$0] ?? Beat(say: "", marks: []) }
        let scene = StageBuilder.inkScene(width: 1440, height: 900, beats: list, lineDurations: list.map { _ in 6 })
        let renderer = try InkRenderer(scene: scene)
        var first: [String: Double] = [:]
        var time = 0.0
        while time < 4 {
            for label in renderer.labelDebug(at: time) where first[label.text] == nil { first[label.text] = time }
            time += 1.0 / 60
        }
        let origin = scene.stageStart ?? 0
        var early = 0
        for i in 1...8 {
            guard let at = first["Part \(i)"] else { early += 100; continue }
            if at < origin + StageEntry.partGrown(index: i - 1) - 1e-6 { early += 1 }
        }
        check("labels: all 8 appear and none before its part has grown (stage origin \(origin) s, first label times "
              + (1...8).map { String(format: "%.2f", first["Part \($0)"] ?? -1) }.joined(separator: " ") + ")", early == 0)
        let spread = (first["Part 8"] ?? 0) - (first["Part 1"] ?? 0)
        check("labels: they come one at a time as the parts grow (part 1 to part 8 spread \(String(format: "%.2f", spread)) s)", spread > 0.6)

        // Frame cost: layout over 1000 frames (the layout was about 0.1 ms per frame before this change).
        var clock = 3.0
        for _ in 0..<60 { _ = renderer.labelDebug(at: clock); clock += 1.0 / 60 }
        let start = Date()
        for _ in 0..<1000 { _ = renderer.labelDebug(at: clock); clock += 1.0 / 60 }
        let perFrame = Date().timeIntervalSince(start) * 1000 / 1000
        let writeStart = Date()
        var sink = 0.0
        for i in 0..<100_000 { sink += LabelWriteOn.state(elapsed: Double(i % 100) / 100, characters: 12).visibleCharacters }
        let writeCost = Date().timeIntervalSince(writeStart) * 1000 / 100_000
        check("frame cost: label layout with 8 labels takes \(String(format: "%.3f", perFrame)) ms per frame over 1000 frames (limit 2); the write-on state \(String(format: "%.5f", writeCost)) ms",
              perFrame < 2 && writeCost < 0.01 && sink >= 0)
    } catch {
        check("label gating fixture: \(error.localizedDescription)", false)
    }
}
