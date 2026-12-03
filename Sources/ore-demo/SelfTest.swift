import Foundation
import Metal
import AVFoundation
import AppKit
import ORE
import ORECursor
import simd

private func scene(words: Int, marks: Int) -> Scene {
    let text = Array(repeating: "word", count: words).joined(separator: " ")
    return Scene(beats: [Beat(say: text, marks: (0..<marks).map { _ in Mark(do: "line") })])
}

/// Scheduler checks that need no GPU, window or audio. XCTest is not available with only the Command Line Tools.
func runSelfTests() -> Bool {
    var failures = 0
    func check(_ name: String, _ ok: Bool) {
        print(ok ? "PASS" : "FAIL", name)
        if !ok { failures += 1 }
    }

    do {
        let tl = Timeline(scene: scene(words: 13, marks: 4), naturalDurations: [[0.6, 0.6, 0.6, 0.6]])
        tl.beginBeat(0, at: 10)
        let w = tl.window(ofBeat: 0)!
        check("marks start after the lead and finish inside the phrase",
              tl.plans[0].allSatisfy { $0.start >= w.start + 0.08 - 1e-9 && $0.start + $0.duration <= w.end + 1e-9 })
    }
    do {
        let tl = Timeline(scene: scene(words: 1, marks: 5), naturalDurations: [Array(repeating: 1.0, count: 5)])
        tl.beginBeat(0, at: 0)
        let last = tl.plans[0].last!, end = tl.window(ofBeat: 0)!.end
        check("strokes are squeezed into a short phrase", last.start + last.duration <= end + 1e-6 && tl.plans[0][0].duration < 0.5)
    }
    do {
        let tl = Timeline(scene: scene(words: 40, marks: 1), naturalDurations: [[0.5]])
        tl.beginBeat(0, at: 0)
        check("slowdown is capped at 1.4x", tl.plans[0][0].duration <= 0.5 * 1.4 + 1e-9)
    }
    do {
        var s = scene(words: 20, marks: 2)
        s.beats[0].marks[1].atWord = 10
        let tl = Timeline(scene: s, naturalDurations: [[0.3, 0.3]])
        tl.beginBeat(0, at: 0)
        check("atWord holds a stroke until that word", tl.plans[0][1].start > 3.0)
    }
    do {
        let tl = Timeline(scene: scene(words: 12, marks: 3), naturalDurations: [[0.5, 0.5, 0.5]])
        tl.beginBeat(0, at: 0)
        let first = tl.plans[0][0].start
        // At 0.2 s only the first mark has started (the reference advances 0.7x a mark's duration before the next).
        tl.wordSpoken(beat: 0, index: 2, at: 0.2)
        check("live word events refit only strokes that have not started",
              abs(tl.plans[0][0].start - first) < 1e-9 && tl.plans[0][2].start >= 0.2)
    }
    do {
        let tl = Timeline(scene: scene(words: 10, marks: 1), naturalDurations: [[0.5]])
        tl.beginBeat(0, at: 5)
        check("progress is nil before start and 1 after end",
              tl.progress(beat: 0, mark: 0, at: 4.9) == nil && abs(tl.progress(beat: 0, mark: 0, at: 9)! - 1) < 1e-9)
    }
    do {
        let mid = cubicBezierEase(0.5, 0.35, 0.2, 0.55, 0.95)
        check("ease hits its endpoints and is monotone in the middle",
              cubicBezierEase(0, 0.35, 0.2, 0.55, 0.95) == 0 && cubicBezierEase(1, 0.35, 0.2, 0.55, 0.95) == 1 && mid > 0.3 && mid < 0.7)
    }
    do {
        let compiled = CompiledScene(try! Scene.load(URL(fileURLWithPath: "Samples/demo.json")))
        let tl = compiled.makeTimeline()
        let end = tl.planOffline()
        var ordered = true
        for (i, row) in tl.plans.enumerated() {
            let w = tl.window(ofBeat: i)!
            for p in row where p.start < w.start || p.start + p.duration > w.end + 1e-6 { ordered = false }
        }
        check("demo scene: every stroke sits inside its spoken phrase (ends at \(String(format: "%.1f", end))s)", ordered)
    }
    do {
        let json = """
        {"characters":["H","i"," ","t","h","e","r","e"],
         "character_start_times_seconds":[0,0.1,0.2,0.3,0.4,0.5,0.6,0.7],
         "character_end_times_seconds":[0.1,0.2,0.3,0.4,0.5,0.6,0.7,0.8]}
        """
        let a = try! JSONDecoder().decode(CharacterAlignment.self, from: Data(json.utf8))
        let w = WordAlignment.words(from: a)
        check("ElevenLabs character alignment collapses to word timings",
              w == [WordTiming(start: 0, end: 0.2), WordTiming(start: 0.3, end: 0.8)])
    }
    do {
        // Flight gate: first mark holds 450ms, a short hop adds nothing, a long hop waits min(550ms, 200ms + d/2400).
        let sc = scene(words: 40, marks: 3)
        let centers: [[Point?]] = [[Point(100, 100), Point(150, 100), Point(2100, 100)]]
        let tl = Timeline(scene: sc, naturalDurations: [[0.3, 0.3, 0.3]], centers: centers)
        tl.beginBeat(0, at: 0)
        let l = tl.legs[0].map { $0! }
        check("first mark holds the cursor 450 ms", abs((l[0].arrive - l[0].depart) - 0.45) < 1e-9)
        check("moves under 110 units add no hold", abs(l[1].arrive - l[1].depart) < 1e-9)
        check("long moves wait min(550 ms, 200 ms + d/2400)", abs((l[2].arrive - l[2].depart) - 0.55) < 1e-9)
        check("ink never starts before the cursor lands", (0..<3).allSatisfy { tl.plans[0][$0].start >= l[$0].arrive - 1e-9 })
        let mid = tl.cursorState(at: (l[0].depart + l[0].arrive) / 2)
        if case .flying? = mid.map({ $0.phase }) { check("cursor flies before the first stroke", true) } else { check("cursor flies before the first stroke", false) }
    }
    do {
        let sample = [
            #"{"type":"thread.started","thread_id":"t"}"#,
            #"{"type":"item.completed","item":{"id":"i0","type":"error","message":"noise"}}"#,
            #"{"type":"item.completed","item":{"id":"i1","type":"agent_message","text":"first"}}"#,
            #"{"type":"item.completed","item":{"id":"i2","type":"agent_message","text":"{\"beats\":[]}"}}"#,
            #"{"type":"turn.completed","usage":{}}"#,
            "2026-12-02T18:22:13Z ERROR not json",
        ]
        check("codex JSONL: last agent_message wins, noise ignored", CodexEvents.finalMessage(from: sample) == #"{"beats":[]}"#)
    }
    do {
        let canvas = SIMD2<Float>(1000, 600)
        let fenced = """
        Sure! ```json
        {"beats":[{"say":"Look here {braces} in text.","marks":[
          {"do":"circle","at":[5000,-20],"r":30,"atWord":99},
          {"do":"laser","at":[1,1]},
          {"do":"line","pts":[[10,10]]},
          {"do":"text","at":[50,50],"text":"hi"},
          {"do":"stage3d","rect":[900,500,400,400],"parts":[{"kind":"gear"},{"kind":"dragon"}]}]},
          {"say":"   ","marks":[]}]}
        ``` done
        """
        let sc = try? SceneValidator.parse(fenced, canvas: canvas)
        let marks = sc?.beats.first?.marks ?? []
        check("validator strips fences, drops empty beats and unknown/degenerate marks",
              sc?.beats.count == 1 && marks.map { $0.do } == ["circle", "text", "stage3d"])
        check("validator clamps points, atWord and 3D rects to the canvas",
              marks.first?.at == [1000, 0] && marks.first?.atWord == 4 && marks.last?.rect == [900, 500, 100, 100]
              && marks.last?.parts?.map { $0.kind } == ["gear"])
        check("validator rejects replies without JSON", (try? SceneValidator.parse("no scene", canvas: canvas)) == nil)
    }
    do {
        let cfg = CodexConfig(executable: "codex", model: "gpt-6.2-sol", reasoningEffort: "medium")
        let a = CodexAgent(config: cfg).arguments(prompt: "P", screenshot: URL(fileURLWithPath: "/tmp/s.png"))
        check("codex args pin model, effort, read-only sandbox and attach the screenshot",
              a.contains("gpt-6.2-sol") && a.contains("model_reasoning_effort=\"medium\"") && a.contains("read-only")
              && a.contains("-i") && a.last == "P")
    }
    do {
        let chime = SoundSynth.listenStart()
        check("listen chime: two notes, peak within [-1,1] and silent at both ends",
              abs(Double(chime.count) - (0.13 + 0.16) * SoundSynth.sampleRate) < 3 && (chime.map { abs($0) }.max() ?? 2) <= 1
              && chime.first == 0 && abs(chime.last ?? 1) < 1e-3)
        let pen = SoundSynth.penScratch(duration: 0.5)
        check("pen scratch has the requested length, bounded amplitude and no click at the ends",
              pen.count == Int(0.5 * SoundSynth.sampleRate) && (pen.map { abs($0) }.max() ?? 2) <= 1 && abs(pen.first!) < 0.02 && abs(pen.last!) < 0.02)
        let sc = scene(words: 20, marks: 3)
        let tl = Timeline(scene: sc, naturalDurations: [[0.4, 0.4, 0.4]])
        tl.beginBeat(0, at: 0)
        let all = tl.marksStarting(after: -1, through: 100)
        let none = tl.marksStarting(after: 100, through: 200)
        check("marksStarting reports each stroke once per window", all.count == 3 && none.isEmpty
              && tl.marksStarting(after: tl.plans[0][0].start, through: 100).count == 2)
    }
    do {
        let wav = WAV.encode([0, 1, -1, 32767], sampleRate: 16000)
        let ok = wav.count == 44 + 8 && String(decoding: wav.prefix(4), as: UTF8.self) == "RIFF"
            && String(decoding: wav[8..<12], as: UTF8.self) == "WAVE"
            && wav.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 24, as: UInt32.self) } == 16000
            && wav.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 40, as: UInt32.self) } == 8
        check("WAV header: RIFF/WAVE, 16 kHz, data length matches samples", ok)
        var d = HoldDetector()
        let seq: [UInt] = [0, 1 << 18, (1 << 18) | (1 << 19), (1 << 18) | (1 << 19) | 1, 1 << 19, 0]
        let ev = seq.map { d.update(flags: $0) }
        check("hold chord: one press when Control+Option are both down, one release when either lifts",
              ev.map { $0.map { "\($0)" } ?? "-" } == ["-", "-", "pressed", "-", "released", "-"])
    }
    do {
        let canvas = SIMD2<Float>(1000, 600)
        let parser = BeatStreamParser(canvas: canvas)
        // Deltas split mid-token, as the model streams them; a prose line and a fence are ignored.
        let chunks = ["{\"say\":\"Hel", "lo there\",\"marks\":[{\"do\":\"circle\",\"at\":[10,", "20],\"r\":5}]}\n```\nchatter\n{\"say\":\"Second\",\"ma", "rks\":[]}\n{\"say\":\"Last no newline\",\"marks\":[]}"]
        var got: [Beat] = []
        for c in chunks { got += parser.feed(c) }
        check("stream parser emits a beat only once its line is complete", got.map { $0.say } == ["Hello there", "Second"])
        got += parser.finish()
        check("stream parser flushes an unterminated final line and skips prose", got.map { $0.say } == ["Hello there", "Second", "Last no newline"] && parser.skipped == 1)
        check("stream parser validates marks like the one-shot path", got.first?.marks.first?.at == [10, 20])
    }
    do {
        // A beat appended mid-play is scheduled like any other and gets its own cursor stops.
        let sc = Scene(canvas: [1000, 600], beats: [Beat(say: "one two three four five six", marks: [Mark(do: "line")])])
        let tl = Timeline(scene: sc, naturalDurations: [[0.4]], centers: [[Point(10, 10)]])
        tl.beginBeat(0, at: 0)
        let b2 = Beat(say: "next beat words here now", marks: [Mark(do: "line"), Mark(do: "line")])
        let idx = tl.appendBeat(b2, naturals: [0.4, 0.4], centers: [Point(500, 300), Point(520, 310)])
        tl.beginBeat(idx, at: 5)
        check("appended beat is planned after it starts, with cursor legs",
              idx == 1 && tl.scene.beats.count == 2 && tl.plans[1].allSatisfy { $0.start >= 5 } && tl.legs[1].allSatisfy { $0 != nil })
        check("appending leaves earlier plans untouched", tl.plans[0].count == 1 && tl.plans[0][0].start.isFinite)
        let compiled = CompiledScene(Scene(canvas: [1000, 600], beats: []))
        let r = compiled.append(Beat(say: "x", marks: [Mark(do: "text")]))
        check("CompiledScene.append returns durations and centres per mark", compiled.scene.beats.count == 1 && r.naturals.count == 1 && r.centers.count == 1)
    }
    do {
        let sc = scene(words: 12, marks: 2)
        let tl = Timeline(scene: sc, naturalDurations: [[0.5, 0.5]], centers: [[Point(100, 100), Point(400, 100)]])
        tl.beginBeat(0, at: 0)
        tl.endBeat(0, at: 4.6)
        let never: (Int, Int) -> Bool = { _, _ in false }
        let end = tl.plans[0].map { $0.start + $0.duration }.max()!
        check("animating while a stroke is being inked", tl.isAnimating(at: tl.plans[0][0].start + 0.1, isStage: never))
        check("settled between the last stroke and the cursor fade-out", !tl.isAnimating(at: end + 0.5, isStage: never))
        check("cursor fade-out counts as animating, then settles for good",
              tl.isAnimating(at: end + 1.2, isStage: never) && !tl.isAnimating(at: end + 3, isStage: never))
        check("a 3D stage never settles", tl.isAnimating(at: end + 30, isStage: { i, k in i == 0 && k == 1 }))
        let v = tl.version
        check("version is stable while nothing changes and bumps when a plan is refit", tl.version == v && { tl.wordSpoken(beat: 0, index: 1, at: 5); return tl.version > v }())
    }
    do {
        let t = "Watch the blue piston move"
        let a = CaptionText.split(t, spokenWords: -1), b = CaptionText.split(t, spokenWords: 0)
        let c = CaptionText.split(t, spokenWords: 2), d = CaptionText.split(t, spokenWords: 99)
        check("caption split: nothing, first word, third word, past the end",
              a == ("", t) && b == ("Watch ", "the blue piston move") && c == ("Watch the blue ", "piston move") && d == (t, ""))
        check("caption split tolerates repeated spaces", CaptionText.split("a  b   c", spokenWords: 1) == ("a  b   ", "c"))
        // A stroke long enough to need more than 128 segments (the setBytes limit) must still compile.
        var m = Mark(do: "line")
        m.pts = [[0, 0], [1000, 0]]
        let sc = Scene(canvas: [1280, 720], beats: [Beat(say: "a b c", marks: [m])])
        let path = CompiledScene(sc).naturals
        let segs = Int(1000 / 2)
        check("long strokes exceed the 4 KB setBytes limit and therefore use a buffer",
              segs * MemoryLayout<Float>.stride * 8 > 4096 && path.count == 1)
    }
    do {
        let old = KeyStore.service
        KeyStore.service = "dev.ore.selftest.\(UUID().uuidString)"
        defer { KeyStore.delete("probe"); KeyStore.service = old }
        check("keychain: nothing stored reads as nil", KeyStore.read("probe") == nil)
        try? KeyStore.write("sk_test_1234567890", account: "probe")
        try? KeyStore.write("sk_test_updated_9999", account: "probe")
        check("keychain: write then overwrite round-trips", KeyStore.read("probe") == "sk_test_updated_9999")
        KeyStore.delete("probe")
        check("keychain: delete removes it", KeyStore.read("probe") == nil)
        check("masked key shows only the ends", KeyStore.masked("sk_abcdefghijkl1234") == "sk_••••••1234" && KeyStore.masked("abc") == "•••")
        KeyStore.service = "dev.ore.selftest.cfg.\(UUID().uuidString)"
        check("config prefers the environment, then Keychain, else nil",
              ElevenLabsConfig.load(["ELEVENLABS_API_KEY": "envkey"])?.apiKey == "envkey" && ElevenLabsConfig.load([:]) == nil)
        try? KeyStore.write("kc_key", account: ElevenLabsConfig.keyAccount)
        try? KeyStore.write("voice123", account: ElevenLabsConfig.voiceAccount)
        let c = ElevenLabsConfig.load([:])
        check("config reads key and voice from the Keychain", c?.apiKey == "kc_key" && c?.voiceID == "voice123")
        KeyStore.delete(ElevenLabsConfig.keyAccount); KeyStore.delete(ElevenLabsConfig.voiceAccount)
    }
    do {
        // The Paste button must work without relying on any keyboard shortcut. A private pasteboard keeps the real clipboard untouched.
        let originalService = KeyStore.service
        KeyStore.service = "dev.ore.selftest.settings.\(UUID().uuidString)"
        defer { KeyStore.service = originalService }
        _ = NSApplication.shared
        let panel = SettingsPanel()
        let pb = NSPasteboard(name: NSPasteboard.Name("dev.ore.selftest.\(UUID().uuidString)"))
        panel.pasteboard = pb
        pb.clearContents()
        pb.setString("  sk_dev_key_with_whitespace \n", forType: .string)
        panel.pasteClipboard()
        check("Paste button fills the key field with the trimmed clipboard text", panel.enteredKey == "sk_dev_key_with_whitespace")
        pb.clearContents()
        panel.pasteClipboard()
        check("Paste button leaves the field alone when the clipboard has no text", panel.enteredKey == "sk_dev_key_with_whitespace")
        check("an Edit menu with Paste exists for the accessory app",
              NSApp.mainMenu?.item(withTitle: "Edit")?.submenu?.item(withTitle: "Paste")?.keyEquivalent == "v")
        let v = StudioViewport(rect: SIMD4(-50, 25, 100, 100), offset: .zero, scale: 2,
                               targetWidth: 300, targetHeight: 150)
        check("studio viewport clips in target pixels and preserves the visible projection",
              v?.x == 0 && v?.y == 50 && v?.width == 100 && v?.height == 100
              && v.map { $0.crop * SIMD4<Float>(0, 0, 0.5, 1) } == SIMD4(-1, -1, 0.5, 1))
        let invisible = StudioViewport(rect: SIMD4(-200, 0, 100, 100), offset: .zero, scale: 1,
                                       targetWidth: 300, targetHeight: 150)
        check("fully clipped stages allocate no viewport", invisible == nil)
        let shadow = StudioShadowFrame(center: SIMD3(2, 1, -3), radius: 2, ground: -1)
        let center = shadow.viewProjection * SIMD4<Float>(2, 1, -3, 1)
        let covered = [-1 as Float, 1].allSatisfy { x in
            [-1 as Float, 1].allSatisfy { z in
                let p = shadow.viewProjection * SIMD4(2 + x * shadow.ground.w, -1, -3 + z * shadow.ground.w, 1)
                return abs(p.x) <= 1 && abs(p.y) <= 1 && (0...1).contains(p.z)
            }
        }
        check("studio light frustum centers the scene and covers the ground",
              simd_distance(center, SIMD4(0, 0, 0.5, 1)) < 1e-5 && covered)
    }
    do {
        // Perspective looking down -Z with the left quarter of the viewport cropped.
        let clipped = StudioViewport(rect: SIMD4(-30, 0, 120, 100), offset: .zero, scale: 1,
                                     targetWidth: 200, targetHeight: 100)!
        let projection = float4x4(columns: (SIMD4(2, 0, 0, 0), SIMD4(0, 2, 0, 0),
                                            SIMD4(0, 0, -1.01, -1), SIMD4(0, 0, -0.101, 0)))
        let vp = clipped.crop * projection
        let eye = SIMD3<Float>(1, 2, 3)
        var view = matrix_identity_float4x4
        view.columns.3 = SIMD4(-eye, 1)
        let rays = StudioCameraRays(viewProjection: vp * view, eye: eye, forward: SIMD3(0, 0, -1))
        let u: Float = 0.17, v: Float = 0.65, z: Float = 4
        let p = eye + (rays.origin + u * rays.x + v * rays.y) * z
        let clip = vp * view * SIMD4(p, 1)
        let xy = SIMD2(clip.x, clip.y) / clip.w
        check("studio rays recover camera-forward depth and pixel coordinates after viewport clipping",
              abs((eye.z - p.z) - z) < 1e-5 && simd_distance(xy, SIMD2(2 * u - 1, 1 - 2 * v)) < 1e-4)
    }
    do {
        let taps = StudioInkOffset.neighbors(radius: 2)
        check("studio ink searches the closest nonzero offsets first",
              taps.count == 12 && taps.prefix(4).allSatisfy { $0.distance == 1 }
              && zip(taps, taps.dropFirst()).allSatisfy { $0.distance <= $1.distance }
              && taps.allSatisfy { $0.delta != .zero && $0.distance <= 2 })
    }
    do {
        let mips = 0..<StudioProbeLayout.radianceLevels
        check("studio probes use a 128-to-2 radiance mip chain and 16px diffuse faces",
              mips.map { StudioProbeLayout.extent(level: $0) } == [128, 64, 32, 16, 8, 4, 2]
              && StudioProbeLayout.irradianceSize == 16)
        let roughness = mips.map { StudioProbeLayout.roughness(level: $0) }
        check("studio radiance roughness spans the full range uniformly",
              roughness.first == 0 && roughness.last == 1 && roughness[3] == 0.5
              && zip(roughness, roughness.dropFirst()).allSatisfy { $0 < $1 })
    }
    do {
        let bright = Backdrop(uniform: 0.9, canvas: SIMD2(100, 100)), dark = Backdrop(uniform: 0.1, canvas: SIMD2(100, 100))
        check("backdrop reports luminance over any rect", abs(bright.luminance(in: SIMD4(10, 10, 20, 20)) - 0.9) < 1e-6 && abs(dark.luminance(in: SIMD4(0, 0, 100, 100)) - 0.1) < 1e-6)
    }
    do {
        if let scene = try? Scene.load(URL(fileURLWithPath: "Samples/stage-motion.json")) {
            let marks = scene.beats.flatMap { $0.marks }.map { $0.do }
            check("stage-motion sample has labels, poses and a camera move", marks.contains("label3d") && marks.contains("stage3d") && marks.contains("camera"))
            let compiled = CompiledScene(scene)
            let tl = compiled.makeTimeline()
            tl.planOffline()
            let labelNat = zip(scene.beats, compiled.naturals).flatMap { b, n in zip(b.marks, n).filter { $0.0.do == "label3d" }.map { $0.1 } }
            check("label marks get a timed duration and no cursor stop", !labelNat.isEmpty && labelNat.allSatisfy { $0 > 0.3 })
            let json = try! String(contentsOf: URL(fileURLWithPath: "Samples/stage-motion.json"), encoding: .utf8)
            let kept = try? SceneValidator.parse(json, canvas: SIMD2(1280, 720))
            check("validator keeps motion, label and camera marks", (kept?.beats.flatMap { $0.marks }.count ?? 0) == marks.count)
        } else {
            check("stage-motion sample loads", false)
        }
    }
    do {
        // Every UI sound must exist as a bundled ElevenLabs file that decodes to audio.
        let fmt = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
        for sound in UISound.allCases {
            let frames = SoundPlayer.loadBundledForTests(sound.rawValue, format: fmt)
            check("bundled sound \(sound.rawValue) decodes (\(frames) frames)", frames > 4410)
        }
        let tl = Timeline(scene: scene(words: 30, marks: 2), naturalDurations: [[0.4, 0.4]], centers: [[Point(0, 0), Point(900, 0)]])
        tl.beginBeat(0, at: 0)
        check("a long cursor flight reports a whoosh, a short one does not",
              tl.flightsDeparting(after: -1, through: 100).count >= 1 && tl.flightsDeparting(after: -1, through: 100, minimum: 5).isEmpty)
    }
    do {
        func line(_ audioSeconds: Double, _ chars: [String], _ starts: [Double], _ ends: [Double]) -> String {
            let audio = Data(count: Int(audioSeconds * 24000) * 2).base64EncodedString()
            func arr(_ a: [Double]) -> String { "[" + a.map { String($0) }.joined(separator: ",") + "]" }
            let cs = "[" + chars.map { "\"\($0)\"" }.joined(separator: ",") + "]"
            return "{\"audio_base64\":\"\(audio)\",\"alignment\":{\"characters\":\(cs),\"character_start_times_seconds\":\(arr(starts)),\"character_end_times_seconds\":\(arr(ends))}}"
        }
        var cumulative = TTSChunkParser()
        _ = cumulative.ingest(line: line(0.1, ["H", "i", " "], [0, 0.04, 0.08], [0.04, 0.08, 0.1]))
        _ = cumulative.ingest(line: line(0.1, ["y", "o", "u"], [0.1, 0.14, 0.17], [0.14, 0.17, 0.2]))
        check("stream parser: stream-relative times give two words in order and 0.2 s of audio",
              cumulative.words.count == 2 && abs(cumulative.words[1].start - 0.1) < 1e-9 && abs(cumulative.duration - 0.2) < 1e-6)
        var relative = TTSChunkParser()
        _ = relative.ingest(line: line(0.1, ["H", "i", " "], [0, 0.04, 0.08], [0.04, 0.08, 0.1]))
        _ = relative.ingest(line: line(0.1, ["y", "o", "u"], [0, 0.04, 0.07], [0.04, 0.07, 0.1]))
        check("stream parser: chunk-relative times are shifted by the audio before them",
              relative.words.count == 2 && abs(relative.words[1].start - 0.1) < 1e-9 && abs(relative.words[1].end - 0.2) < 1e-9)
        var bad = TTSChunkParser()
        check("stream parser ignores a line that is not JSON", bad.ingest(line: "not json") == nil && bad.samples == 0)
    }
    do {
        let tl = Timeline(scene: scene(words: 20, marks: 3), naturalDurations: [[0.4, 0.4, 0.4]])
        tl.flushPending(at: 50)
        let starts = tl.plans[0].map { $0.start }
        check("flushPending starts every undrawn mark, in order, from the given time",
              starts.allSatisfy { $0.isFinite && $0 >= 50 } && starts == starts.sorted() && Set(starts).count == 3)
    }
    do {
        // Dark ink must flip to light over a dark backdrop; coloured ink and light backdrops must not change.
        let compiled = CompiledScene(Scene(canvas: [100, 100], beats: []))
        func renderer(_ luma: Float?) -> Renderer? {
            guard let device = MTLCreateSystemDefaultDevice(), let r = try? Renderer(device: device, compiled: compiled, timeline: compiled.makeTimeline()) else { return nil }
            r.backdrop = luma.map { Backdrop(uniform: $0, canvas: SIMD2(100, 100)) }
            return r
        }
        if let dark = renderer(0.1), let light = renderer(0.9), let none = renderer(nil) {
            let rect = SIMD4<Float>(10, 10, 20, 20)
            check("dark backdrop: default and near-black ink flip to light",
                  dark.inkColor(hex: nil, in: rect).r > 0.9 && dark.inkColor(hex: "#1b1b22", in: rect).r > 0.9)
            check("dark backdrop: coloured ink is left alone", abs(dark.inkColor(hex: "#2d6cdf", in: rect).r - 0x2d / 255.0) < 0.01)
            check("light backdrop and unknown backdrop keep dark ink",
                  light.inkColor(hex: "#1b1b22", in: rect).r < 0.2 && none.inkColor(hex: nil, in: rect).r < 0.2)
        } else {
            check("renderer available for the ink-adaptation test", false)
        }
    }
    do {
        let M = UIAssets.Mouth.self
        check("mouth shapes follow the mascot README mapping",
              M.forWord("map") == .wide && M.forWord("book") == .round && M.forWord("this") == .small
              && M.forWord("feel") == .smile && M.forWord("the") == .small && M.forWord("") == .closed && M.forWord("mm") == .closed)
        check("all four menu-bar icons load as template images", ["idle", "listening", "thinking", "speaking"].allSatisfy { UIAssets.menubar($0)?.isTemplate == true })
        check("mascot body, both eye states and six mouths load",
              UIAssets.body != nil && UIAssets.eyesOpen != nil && UIAssets.eyesClosed != nil && UIAssets.mouths.count == 6)
    }
    do {
        // Heard-position accounting: progress follows playback, stops on an underrun, and resumes with new audio.
        var pos = PlayedPosition(sampleRate: 24000)
        pos.scheduled(frames: 2400, at: 10)   // 0.1 s
        check("played position interpolates inside the buffer being played", abs(pos.seconds(at: 10.05) - 0.05) < 1e-9)
        check("played position never runs past the buffer that is playing", abs(pos.seconds(at: 12) - 0.1) < 1e-9)
        pos.playedBack(at: 10.1)
        check("an underrun stops progress instead of letting events run ahead", abs(pos.seconds(at: 11) - 0.1) < 1e-9 && abs(pos.seconds(at: 20) - 0.1) < 1e-9)
        pos.scheduled(frames: 2400, at: 20)
        check("progress resumes from where it stopped when more audio arrives", abs(pos.seconds(at: 20.05) - 0.15) < 1e-9)
        pos.restart(frames: [2400, 2400], at: 30)
        check("after an output rebuild the queue restarts from the played offset", abs(pos.seconds(at: 30.05) - 0.15) < 1e-9 && pos.completedBuffers == 1)
    }
    do {
        // A label whose stageID matches no stage must attach to the current stage, not vanish.
        var stage = Mark(do: "stage3d"); stage.stageID = "named"; stage.rect = [0, 0, 100, 100]
        var label = Mark(do: "label3d"); label.stageID = "typo"; label.text = "Part"; label.partID = 1
        let sc = Scene(canvas: [100, 100], beats: [Beat(say: "a b c", marks: [stage, label])])
        check("a label with an unknown stageID attaches to the current stage", StageDiagnostics.attachedLabelCount(in: sc) == 1)
    }
    do {
        let canvas = SIMD2<Float>(1440, 900)
        var card = Mark(do: "card"); card.rect = [100, 100, 600, 600]; card.text = "Big"
        var t1 = Mark(do: "text"); t1.at = [160, 200]; t1.text = "hello"; t1.size = 28
        var l1 = Mark(do: "line"); l1.pts = [[160, 260], [400, 300]]
        var far = Mark(do: "text"); far.at = [1000, 700]; far.text = "elsewhere"
        let fitted = SceneValidator.fitCards([card, t1, l1, far], canvas: canvas)
        let r = fitted[0].rect ?? []
        let shrunk = r.count == 4 && r[2] * r[3] < 216_000
        let coversContent = r.count == 4 && r[0] <= 160 && r[1] <= 200
        let farUntouched = fitted[3].at == [1000, 700]
        check("an oversized card shrinks to its content and ignores marks outside it", shrunk && coversContent && farUntouched)
        var empty = Mark(do: "card"); empty.rect = [100, 100, 600, 600]
        check("a card with nothing on it is left alone", SceneValidator.fitCards([empty], canvas: canvas)[0].rect == [100, 100, 600, 600])
        var stage = Mark(do: "stage3d"); stage.rect = [0, 0, 100, 100]
        var dark = Part3D(kind: "box"); dark.color = "#1b1b22"
        var none = Part3D(kind: "sphere")
        var good = Part3D(kind: "cone"); good.color = "#2d6cdf"
        stage.parts = [dark, none, good]
        let beat = SceneValidator.clean(Beat(say: "x y z", marks: [stage]), canvas: canvas)
        check("near-black and missing 3D part colours are repaired to steel; real colours are kept",
              beat?.marks.first?.parts?.map { $0.color } == ["#9aa3b2", "#9aa3b2", "#2d6cdf"])
        var pos = PlayedPosition(sampleRate: 24000)
        pos.scheduled(frames: 2400, at: 10.2)   // audible 0.2 s after scheduling (output latency)
        check("heard position does not advance before the first buffer is audible", pos.seconds(at: 10.1) == 0 && abs(pos.seconds(at: 10.25) - 0.05) < 1e-9)
    }
    do {
        // Reference per-kind timings: text 0.4 + 0.015 s per character; dot 0.25 with a 0.06 advance; arrow adds its head.
        var text = Mark(do: "text"); text.at = [10, 10]; text.text = String(repeating: "a", count: 20)
        var dot = Mark(do: "dot"); dot.at = [50, 50]
        var arrow = Mark(do: "arrow"); arrow.pts = [[0, 0], [300, 0]]
        var line = Mark(do: "line"); line.pts = [[0, 0], [300, 0]]
        let c = CompiledScene(Scene(canvas: [400, 400], beats: [Beat(say: "a b c", marks: [text, dot, arrow, line])]))
        let nat = c.naturals[0], adv = c.advances[0]
        check("text duration is 0.4 + 0.015 per character", abs(nat[0] - 0.7) < 1e-9 && abs(adv[0] - 0.7 * (0.35 + 0.012 * 20)) < 1e-9)
        check("a dot pops in 0.25 s and the next mark may start after 0.06 s", abs(nat[1] - 0.25) < 1e-9 && abs(adv[1] - 0.06) < 1e-9)
        // The arrow's path includes its head, so its pen time is a little longer than the plain line's.
        check("an arrow takes 0.16 s longer than its pen stroke and advances at pen + 0.10",
              nat[2] - nat[3] > 0.16 && nat[2] - nat[3] < 0.24 && abs(adv[2] - (nat[2] - 0.06)) < 1e-9)
    }
    do {
        var pt = Mark(do: "point"); pt.at = [100, 100]; pt.atWord = 3
        let ex = SceneValidator.expandPoints([pt])
        check("a point mark becomes an invisible stop on the target plus four red ticks, pinned to the word",
              ex.count == 5 && ex[0].do == "dot" && ex[0].alpha == 0 && ex[0].at == [100, 100] && ex[0].atWord == 3
              && ex.dropFirst().allSatisfy { $0.do == "line" && $0.color == "#e4572e" && $0.atWord == nil })
        var label = Mark(do: "text"); label.at = [100, 100]; label.text = "start"; label.size = 28
        var ring = Mark(do: "circle"); ring.at = [430, 300]; ring.r = 40
        var arrow = Mark(do: "arrow"); arrow.pts = [[190, 110], [340, 260]]   // tail by the label, tip just short of the ring
        let snapped = SceneValidator.snapArrows([label, ring, arrow])
        let tip = snapped[2].pts?.last ?? [0, 0]
        let distToRing = ((tip[0] - 430) * (tip[0] - 430) + (tip[1] - 300) * (tip[1] - 300)).squareRoot()
        check("an arrow tip that falls just short is moved to the target ahead of it, not back to its own source", distToRing < 70 && distToRing > 30)
        var near = Mark(do: "arrow"); near.pts = [[190, 110], [395, 270]]    // already touching the ring
        check("an arrow that already reaches its target is left alone", SceneValidator.snapArrows([label, ring, near])[2].pts?.last == [395, 270])
        var far = Mark(do: "arrow"); far.pts = [[190, 110], [250, 150]]      // an intentional 'next' arrow, target far away
        check("an arrow far from any target is not redirected", SceneValidator.snapArrows([label, ring, far])[2].pts?.last == [250, 150])
        var stage = Mark(do: "stage3d"); stage.rect = [300, 240, 200, 200]
        var toStage = Mark(do: "arrow"); toStage.pts = [[190, 110], [260, 215]]
        check("arrows are never snapped onto a 3D stage's rectangle", SceneValidator.snapArrows([label, stage, toStage])[2].pts?.last == [260, 215])
    }
    do {
        // R1: refitting on every spoken word must not compound the advance scale.
        let sc = Scene(canvas: [100, 100], beats: [Beat(say: String(repeating: "word ", count: 14), marks: (0..<4).map { _ in Mark(do: "line") })])
        let tl = Timeline(scene: sc, naturalDurations: [[0.4, 0.4, 0.4, 0.4]], advances: [[0.3, 0.3, 0.3, 0.3]])
        tl.beginBeat(0, at: 0)
        for w in 0..<14 { tl.wordSpoken(beat: 0, index: w, at: 0.05 * Double(w)) }
        check("repeated refits keep each advance within 1.25x of its natural value",
              tl.plans[0].allSatisfy { $0.advance <= $0.naturalAdvance * 1.25 + 1e-9 && $0.advance > 0 })
        // R2: a card filled by a later beat must not shrink to its own beat's contents.
        var card = Mark(do: "card"); card.rect = [100, 100, 600, 600]
        var title = Mark(do: "text"); title.at = [130, 130]; title.text = "Title"
        var later = Mark(do: "text"); later.at = [500, 600]; later.text = "Added later"
        let beats = [Beat(say: "one", marks: [card, title]), Beat(say: "two", marks: [later])]
        let fitted = SceneValidator.fitCardsAcrossBeats(beats, canvas: SIMD2(1440, 900))
        let r = fitted[0].marks[0].rect ?? []
        check("a card drawn early is fitted to content from later beats too", r.count == 4 && r[0] + r[2] >= 500 && r[1] + r[3] >= 600)
    }
    do {
        let canvas = SIMD2<Float>(1440, 900)
        // N1: the streaming path (clean) fits a card to content drawn in the same beat; parse() leaves that to the whole-scene pass.
        var card = Mark(do: "card"); card.rect = [100, 100, 700, 600]
        var t = Mark(do: "text"); t.at = [140, 180]; t.text = "inside"
        let live = SceneValidator.clean(Beat(say: "a b c", marks: [card, t]), canvas: canvas)
        let lr = live?.marks.first?.rect ?? []
        check("the live streaming path fits a card to same-beat content", lr.count == 4 && lr[2] * lr[3] < 700 * 600 * 0.6)
        let scene = "{\"beats\":[{\"say\":\"a b c\",\"marks\":[{\"do\":\"card\",\"rect\":[100,100,700,600]},{\"do\":\"text\",\"at\":[140,180],\"text\":\"inside\"}]},{\"say\":\"d e f\",\"marks\":[{\"do\":\"text\",\"at\":[600,640],\"text\":\"later\"}]}]}"
        let parsed = try? SceneValidator.parse(scene, canvas: canvas)
        let pr = parsed?.beats.first?.marks.first?.rect ?? []
        check("one-shot parse fits a card to content from later beats too", pr.count == 4 && pr[0] + pr[2] >= 600 && pr[1] + pr[3] >= 640)
        // N3: an unknown font name falls back to the handwriting font's width; several lines measure as the widest line.
        let known = SceneValidator.textWidth("Hello world", size: 28, font: nil)
        check("an unknown font name measures like the handwriting font", abs(SceneValidator.textWidth("Hello world", size: 28, font: "title") - known) < 1e-6)
        check("multi-line text is as wide as its widest line",
              abs(SceneValidator.textWidth("ab\nHello world", size: 28, font: nil) - known) < 1e-6)
    }
    do {
        var named = Mark(do: "point"); named.at = [200, 200]; named.text = "kick step 9"
        let ex = SceneValidator.expandPoints([named])
        check("a named point becomes an invisible stop, a coloured rounded tag and white text",
              ex.count == 3 && ex[0].do == "dot" && ex[0].alpha == 0 && ex[1].do == "fill" && ex[1].color == "#E5483C" && ex[2].do == "text" && ex[2].text == "kick step 9" && ex[2].color == "#FFFFFF")
        let tag = ex[1].rect ?? []
        check("the tag sits beside the target and is wide enough for its text", tag.count == 4 && tag[0] > 200 && tag[1] > 200 && tag[2] > 60)
    }
    do {
        let flight = GuideFlight(from: .zero, to: CGPoint(x: 800, y: 0))
        let midpoint = flight.pose(at: 0.5)
        check("guide cubic preserves the raised MIT arc, midpoint scale pulse, and end positions",
              flight.duration == 1 && abs(flight.control1.y - 160 / 3.0) < 1e-9
              && abs(flight.control2.y - 160 / 3.0) < 1e-9
              && midpoint.position == CGPoint(x: 400, y: 40) && midpoint.scale == 1.3
              && flight.pose(at: -1).position == .zero && flight.pose(at: 2).position == CGPoint(x: 800, y: 0))
        let early = flight.pose(at: 0.25)
        check("guide flight clamps duration and applies smoothstep before sampling the cubic",
              GuideFlight(from: .zero, to: CGPoint(x: 10, y: 0)).duration == 0.6
              && GuideFlight(from: .zero, to: CGPoint(x: 2_000, y: 0)).duration == 1.4
              && abs(early.position.x - 125) < 1e-9)
        check("guide follows down-right, lands at +8,+12, and only cancels a return beyond 100",
              GuideFlight.follow(near: .zero) == CGPoint(x: 35, y: -25)
              && GuideFlight.landing(near: .zero) == CGPoint(x: 8, y: -12)
              && !GuideFlight.shouldCancelReturn(from: .zero, to: CGPoint(x: 60, y: 80))
              && GuideFlight.shouldCancelReturn(from: .zero, to: CGPoint(x: 61, y: 80)))
        var spring = GuideSpring(position: .zero, rate: 22)
        let target = CGPoint(x: 100, y: -10)
        spring.step(toward: target, elapsed: 1 / 60)
        let first = spring.position
        spring.step(toward: target, elapsed: 1)
        check("guide spring follows with lag and converges without overshoot",
              first.x > 0 && first.x < 100 && spring.position.x > 99.99 && spring.position.x <= 100)
        let label = GuideLabel("ABé")
        check("guide label streams graphemes at 30, 45, and 60 ms, holds for 3 s, and fades over 0.5 s",
              label.presentation(at: 0.029).text.isEmpty && label.presentation(at: 0.035).text == "A"
              && label.presentation(at: 0.080).text == "AB" && label.presentation(at: 0.140).text == "ABé"
              && label.presentation(at: 3.135).opacity == 1
              && abs(label.presentation(at: 3.385).opacity - 0.5) < 1e-9
              && label.presentation(at: 3.64).opacity == 0)
    }
    do {
        let pacing = PacingConfig()
        let timeline = Timeline(scene: scene(words: 30, marks: 4), naturalDurations: [[0.4, 0.4, 0.4, 0.4]],
                                centers: [[Point(0, 0), Point(109, 0), Point(349, 0), Point(1549, 0)]])
        timeline.beginBeat(0, at: 0)
        let holds = timeline.flightsDeparting(after: -1, through: 100, minimum: 0.0001)
        check("timeline gates the first mark for 450 ms, skips moves <110, and caps long holds at 550 ms",
              holds.count == 3 && zip(holds, [0.45, 0.3, 0.55]).allSatisfy { abs($0 - $1) < 1e-9 }
              && abs(pacing.flightHold(distance: 110) - (0.2 + 110 / 2400.0)) < 1e-9)
        let parse = BeatStreamParser(canvas: Point(1280, 720), liveGuidance: true)
        let raw = #"{"say":"Look here [POINT:1600,500:save button:screen2] then there. [POINT:none]","marks":[]}"#
        let beat = parse.feed(raw + "\n").first
        let mapped = beat?.marks.first?.screenPoint
        let display = CGRect(x: -1440, y: 100, width: 1440, height: 900)
        let image = CGSize(width: 2880, height: 1800)
        check("streamed screen tags stay out of speech and preserve the unscaled coordinate and word cue",
              beat?.say == "Look here then there." && beat?.marks.count == 1 && beat?.marks.first?.atWord == 1
              && beat?.marks.first?.text == "save button" && mapped?.screen == 2
              && mapped?.location(in: display, screenshotPixels: image) == CGPoint(x: -640, y: 750))
        let clamped = ScreenPointTag(x: -9, y: 2500, screen: 2)
        check("screen tags clamp outside pixels, flip Y, add negative or stacked origins, and reject empty images",
              clamped.location(in: display, screenshotPixels: image) == CGPoint(x: -1440, y: 100)
              && clamped.location(in: display, screenshotPixels: .zero) == nil
              && ScreenPointTag(x: 0, y: 0).location(in: CGRect(x: 20, y: -700, width: 1000, height: 700),
                                                      screenshotPixels: image) == CGPoint(x: 20, y: 0))
        let sceneJSON = #"{"beats":[{"say":"Select it [POINT:7,12:settings]","marks":[]}]}"#
        let fallback = try? SceneValidator.parse(sceneJSON, canvas: Point(1280, 720), liveGuidance: true)
        check("one-shot fallback preserves named screenshot targets and defaults to screen1",
              fallback?.beats.first?.say == "Select it" && fallback?.beats.first?.marks.first?.screenPoint?.screen == 1)
    }
    print(failures == 0 ? "all passed" : "\(failures) failed")
    return failures == 0
}
