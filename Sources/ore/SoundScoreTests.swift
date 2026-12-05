import CoreGraphics
import Foundation
import OREScene
import OREAgent
import OREApp
import QuartzCore

@MainActor
final class RecordingOutput: SfxOutput {
    var shots: [(SfxCue, Double)] = []
    var active: [String: SfxCue] = [:]
    var maxActive = 0
    func effect(_ cue: SfxCue, gain: Double) { shots.append((cue, gain)) }
    func startSegment(_ id: String, cue: SfxCue, gain: Double) -> Bool {
        active[id] = cue; maxActive = max(maxActive, active.count); return true
    }
    func setSegmentGain(_ id: String, _ gain: Double) {}
    func stopSegment(_ id: String) { active[id] = nil }
}

/// ore sfx-score <beats.jsonl|scene.json>: prints the sound timeline so it can be read without listening.
func sfxScoreCommand(_ path: String) throws {
    var scene = path.hasSuffix(".jsonl") ? try FrameKit.scene(beatsFile: path)
        : try JSONDecoder().decode(InkScene.self, from: Data(contentsOf: URL(fileURLWithPath: path)))
    scene = try scene.withAgentStage()
    let score = SoundScore(scene: scene)
    print("scene \((path as NSString).lastPathComponent): stageStart \(scene.stageStart ?? 0), horizon \(String(format: "%.2f", score.horizon)) s, narration \(score.narration.map { String(format: "%.1f-%.1f", $0.lowerBound, $0.upperBound) }.joined(separator: " "))")
    print("time    cue               gain(base) gain(ducked)  why")
    enum Row { case shot(SoundScore.OneShot), start(SoundScore.Segment), end(SoundScore.Segment) }
    var rows: [(Double, Row)] = score.oneShots.map { ($0.time, .shot($0)) }
    for s in score.segments { rows.append((s.start, .start(s))); rows.append((s.end, .end(s))) }
    rows.sort { $0.0 < $1.0 }
    func pad(_ s: String, _ n: Int) -> String { s + String(repeating: " ", count: max(0, n - s.count)) }
    for (time, row) in rows {
        switch row {
        case .shot(let e):
            print(String(format: "%6.2f  ", time) + pad("\(e.cue.rawValue)", 18) + String(format: "%.2f       %.2f          ", e.gain, score.level(e.gain, at: time)) + e.because)
        case .start(let s):
            print(String(format: "%6.2f  ", time) + pad("\(s.cue.rawValue) ON", 18) + String(format: "%.2f       %.2f          ", s.gain, score.level(s.gain, at: time)) + s.because)
        case .end(let s):
            print(String(format: "%6.2f  ", time) + pad("\(s.cue.rawValue) OFF", 18))
        }
    }
    if score.isEmpty { print("(no sounds)") }
    // Director cost: 60 ticks per second over the whole timeline against a recorder.
    MainActor.assumeIsolated {
        let director = SoundDirector(output: RecordingOutput())
        director.setScore(score)
        let frames = Int(score.horizon * 60)
        let t0 = CACurrentMediaTime()
        for i in 0..<frames { director.tick(Double(i) / 60) }
        let per = (CACurrentMediaTime() - t0) / Double(max(frames, 1)) * 1e6
        print(String(format: "director: %d frames, %.2f microseconds per tick", frames, per))
    }
}

private func part(_ kind: String, name: String? = nil, mat: String? = nil, scale: Float = 1, pose: [StagePose]? = nil,
                  loops: [StagePartLoop]? = nil, sfx: String? = nil) -> StagePart {
    var p = StagePart(kind: kind, scale: SIMD3(repeating: scale), mat: mat, pose: pose)
    p.name = name; p.loops = loops; p.sfx = sfx
    return p
}

private func scene(_ parts: [StagePart], narration: [Double] = [8], say: Bool = true) -> InkScene {
    var s = InkScene(width: 800, height: 600, beats: narration.map { _ in Beat(say: say ? "A sentence." : "", marks: []) }, lineDurations: narration)
    s.stage = StageScene(parts: parts)
    s.stageStart = 0
    return s
}

@MainActor
func soundScoreTests() {
    let lever = part("box", name: "beam", mat: "wood", scale: 5, pose: [StagePose(time: 1, rotation: .zero), StagePose(time: 2.2, rotation: SIMD3(0, 0, 14)), StagePose(time: 3, rotation: SIMD3(0, 0, 14))])
    let s1 = SoundScore(scene: scene([lever]))
    let slide = s1.segments.first { $0.cue == .slideHard }
    let clack = s1.oneShots.first { $0.cue == .clackWood }
    check("a wooden lever scores a hard slide for the move then a clack at its end",
          slide.map { abs($0.start - 1) < 0.01 && abs($0.end - 2.2) < 0.01 } == true && clack.map { abs($0.time - 2.2) < 0.01 } == true && slide!.end <= clack!.time + 0.001)
    let glass = SoundScore(scene: scene([part("box", name: "slider", mat: "glass", scale: 2, pose: lever.pose)]))
    check("a glass slider slides smooth and ends with a metal clink", glass.segments.first?.cue == .slideSmooth && glass.oneShots.first?.cue == .metalClink)
    check("a heavy large part lands with a thud at its grow-in time",
          SoundScore(scene: scene([part("box", name: "base", mat: "stone", scale: 3)])).oneShots.first.map { $0.cue == .thudHeavy && abs($0.time - StageEmitter.grownAt(index: 0)) < 0.001 } == true)
    check("a small or light part does not thud", SoundScore(scene: scene([part("box", mat: "stone", scale: 3), part("sphere", mat: "paper", scale: 3), part("box", mat: "steel", scale: 0.3)])).oneShots.filter { $0.cue == .thudHeavy }.count == 1)
    let spin = [StagePartLoop(type: "spin", period: 1)]
    let gears = SoundScore(scene: scene([part("gear", name: "cog", loops: spin)]))
    check("a spinning gear gets the tick loop", gears.segments.map(\.cue) == [.gearTickLoop])
    let kinds = SoundScore(scene: scene([part("cyl", name: "motor shaft", loops: spin), part("box", name: "fan blade", loops: spin)])).segments.map(\.cue)
    check("motor parts hum and fan parts whoosh", Set(kinds) == [.motorHumLoop, .airWhooshLoop])
    check("a spinning part with no telling name is silent", SoundScore(scene: scene([part("box", name: "thing", loops: spin)])).isEmpty)
    let ripple = part("torus", name: "ripple", loops: [StagePartLoop(type: "ripple", period: 2.4, from: 0.45, to: 1)])
    let drips = SoundScore(scene: scene([ripple])).oneShots.filter { $0.cue == .waterDrip }
    check("a ripple scene gets drips at the impact phase of every cycle", drips.count >= 3 && abs(drips[1].time - drips[0].time - 2.4) < 0.01
          && abs(drips[0].time - (StageEmitter.grownAt(index: 0) + 0.45 * 2.4)) < 0.01)
    let lava = part("torus", name: "lava ring", loops: [StagePartLoop(type: "ripple", period: 2.4)])
    check("a lava ripple is not water", SoundScore(scene: scene([lava])).isEmpty)

    // Ducking.
    let ducked = SoundScore(scene: scene([lever], narration: [3, 1, 4]))
    check("effects drop 6 dB while the narrator speaks", abs(ducked.duck(at: 1.5) - 0.5012) < 0.001 && abs(20 * log10(ducked.duck(at: 1.5)) + 6) < 0.05)
    var quiet = scene([lever], narration: [3])
    quiet.beats[0].say = ""
    check("with no narration there is no duck", SoundScore(scene: quiet).duck(at: 1.5) == 1)
    let gap = SoundScore(scene: scene([lever], narration: [2]))
    check("the duck ramps back after the sentence", gap.duck(at: 2.0) < 0.51 && gap.duck(at: 2.3) > 0.6 && gap.duck(at: 2.3) < 0.9 && gap.duck(at: 3) == 1)
    check("levels are base times duck and stay under 0.45", (ducked.oneShots.map(\.gain) + ducked.segments.map(\.gain)).allSatisfy { $0 < 0.45 }
          && abs(ducked.level(0.3, at: 1.5) - 0.3 * 0.5012) < 0.001)

    // Limits.
    let many = (0..<8).map { part("gear", name: "gear\($0)", loops: spin) } + [part("cyl", name: "motor", loops: spin), part("box", name: "fan", loops: spin)]
    let busy = SoundScore(scene: scene(many))
    check("at most 2 loops are audible at once", busy.segments.count <= 2 && stride(from: 0.0, to: 12, by: 0.05).allSatisfy { busy.segments(at: $0).count <= 2 })
    let flurry = (0..<12).map { part("box", name: "lever\($0)", mat: "wood", pose: [StagePose(time: Float($0) * 0.1, rotation: .zero), StagePose(time: Float($0) * 0.1 + 0.2, rotation: SIMD3(0, 0, 20))]) }
    let fl = SoundScore(scene: scene(flurry))
    check("at most 6 one-shots in any second", !fl.oneShots.isEmpty && fl.oneShots.allSatisfy { a in fl.oneShots.filter { $0.time >= a.time && $0.time < a.time + 1 }.count <= 6 })
    check("the score is deterministic", SoundScore(scene: scene([lever, ripple])) == SoundScore(scene: scene([lever, ripple])))

    // Hints.
    check("sfx:none silences that part", SoundScore(scene: scene([part("box", name: "beam", mat: "wood", scale: 5, pose: lever.pose, sfx: "none")])).isEmpty)
    let forced = SoundScore(scene: scene([part("box", name: "thing", sfx: "gear_tick_loop"), part("box", name: "bit", sfx: "metal_clink")]))
    check("a hint overrides the heuristic", forced.segments.first?.cue == .gearTickLoop && forced.oneShots.first?.cue == .metalClink)
    var silent = scene([part("box", name: "base", mat: "stone", scale: 3)])
    silent.beats[0].marks = [{ var m = Mark(kind: "stage3d", duration: 0.35, advance: 0.12); m.sfx = "none"; return m }()]
    check("a stage3d mark with sfx:none silences the whole stage", SoundScore(scene: silent).isEmpty)

    // Validator.
    var parser = BeatStreamParser(canvas: CGSize(width: 800, height: 600))
    let parts = (0..<10).map { "{\"kind\":\"box\",\"name\":\"p\($0)\",\"sfx\":\"\($0 == 1 ? "boing" : $0 == 2 ? "SlideHard" : "none")\"}" }.joined(separator: ",")
    var found: Mark?
    let line = "{\"say\":\"x\",\"marks\":[{\"do\":\"stage3d\",\"sfx\":\"zap\",\"parts\":[\(parts)]}]}\n"
    for event in parser.feed(line) { if case let .beatDone(_, beat) = event { found = beat.marks.first } }
    let mark = found
    let hints = mark?.parts?.compactMap(\.sfx) ?? []
    check("the validator drops unknown names and normalises the rest", mark?.parts?[1].sfx == nil && mark?.parts?[2].sfx == "slide_hard" && mark?.sfx == nil)
    check("the validator keeps at most 8 hints per stage", hints.count == 8)
    check("the builder carries hints and names onto the stage parts", {
        guard let mark else { return false }
        let built = StageBuilder.parts(from: mark)
        return built.first?.sfx == "none" && built.first?.name == "p0"
    }())

    // Director with a fake recorder.
    let out = RecordingOutput()
    let director = SoundDirector(output: out)
    let sc = SoundScore(scene: scene([lever, part("gear", name: "cog", loops: spin)], narration: [8]))
    director.setScore(sc)
    var t = 0.0
    while t < 2.5 { director.tick(t); t += 1 / 60 }
    check("the director plays the clack and starts the slide and the tick loop", out.shots.contains { $0.0 == .clackWood } && out.maxActive == 2)
    check("a played one-shot is ducked during narration", out.shots.allSatisfy { $0.1 < 0.25 })
    director.stopAll()
    check("Escape stops every loop", out.active.isEmpty)
    let off = RecordingOutput()
    let muted = SoundDirector(output: off, enabled: { false })
    muted.setScore(sc)
    var m = 0.0
    while m < 4 { muted.tick(m); m += 1 / 60 }
    check("with sound effects off nothing plays", off.shots.isEmpty && off.maxActive == 0)
    let late = RecordingOutput()
    let stale = SoundDirector(output: late)
    stale.setScore(sc)
    stale.tick(0); stale.tick(5)
    check("a one-shot long past is skipped, not played late", late.shots.isEmpty)
}
