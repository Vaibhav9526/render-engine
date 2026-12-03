import AppKit
import CoreGraphics
import Foundation
import OREAgent
import OREApp
import OREScene
import OREVoice
import ORESpatial
import ORERender

var failures = 0
func check(_ name: String, _ ok: Bool) { print(ok ? "PASS" : "FAIL", name); if !ok { failures += 1 } }

func sceneTests() {
    let marks = (0..<4).map { _ in Mark(kind: "text", duration: 0.6, advance: 0.5) }   // natural total 1.5 + 0.6 = 2.1
    let calm = LinePlanner.plan(marks, lineDuration: 2.1)
    check("on-pace line draws at pace 1", abs(calm.pace - 1) < 0.001 && calm.rest < 0.001)
    let long = LinePlanner.plan(marks, lineDuration: 6)
    check("a long line is capped at 1.4x and the spare time is a rest", abs(long.pace - 1.4) < 0.001 && long.rest > 2.5)
    let short = LinePlanner.plan(marks, lineDuration: 1.2)
    check("a short line rushes below 0.8 but not into pop-ins", short.pace < 0.8 && short.pace >= 0.3)
    let tiny = LinePlanner.plan(marks, lineDuration: 0.1)
    check("pace never falls below the floor", abs(tiny.pace - 0.3) < 0.001)
    check("marks start in order and are spread across the line", zip(calm.marks, calm.marks.dropFirst()).allSatisfy { $0.start < $1.start } && calm.marks.last!.start > 1.0)
    check("an empty beat is all rest", LinePlanner.plan([], lineDuration: 2).rest == 2)

    var pace = PaceEstimator(initialCharsPerSecond: 14)
    let text = String(repeating: "a", count: 60)
    check("initial estimate uses the default pace", abs(pace.estimate(text) - 60.0 / 14) < 0.001)
    pace.observe(text, duration: 3.0)   // measured 20 chars per second
    check("measured pace moves the estimate toward the voice", pace.charsPerSecond > 14 && pace.charsPerSecond < 20)
    for _ in 0..<12 { pace.observe(text, duration: 3.0) }
    check("estimate converges on the measured pace", abs(pace.charsPerSecond - 20) < 0.2)
}

func voiceTests() {
    let lines = [("One short line here.", 2.0), ("A second line follows right away.", 2.5), ("Third.", 1.0)]
        .map { SynthesizedLine(text: $0.0, duration: $0.1, wordOffsets: Gapless.estimatedWordOffsets($0.0, duration: $0.1)) }
    // All three texts arrive within the first 0.4 s (say is parsed before its marks); synthesis takes 0.6 s each.
    let ready = Gapless.readyTimes(textArrivedAt: [0.0, 0.2, 0.4], synthesisLatency: [0.6, 0.6, 0.6])
    let plan = Gapless.schedule(lines: lines, readyAt: ready)
    check("the first line waits only for its own synthesis", abs(plan[0].start - 0.6) < 1e-9)
    check("later lines start exactly when the previous ends (no gap)", plan[1].gap == 0 && abs(plan[1].start - plan[0].end) < 1e-9 && plan[2].gap == 0)
    // v1 behaviour for comparison: next sentence requested only after the previous one ends, plus a 0.35 s pause.
    let v1Starts = [0.6, 0.6 + 2.0 + 0.35 + 0.6, 0.6 + 2.0 + 0.35 + 0.6 + 2.5 + 0.35 + 0.6]
    check("the third line starts 1.9 s earlier than with the v1 per-beat request and pause", abs((v1Starts[2] - plan[2].start) - 1.9) < 1e-9)
    let slow = Gapless.schedule(lines: lines, readyAt: [0.6, 9.0, 9.1])
    check("a slow synthesis creates a gap only for that line", slow[1].gap > 6 && slow[2].gap == 0)
    check("word times are absolute and increasing", zip(plan[1].wordTimes, plan[1].wordTimes.dropFirst()).allSatisfy { $0 < $1 } && plan[1].wordTimes[0] == plan[1].start)
    let offs = Gapless.estimatedWordOffsets("aa bbbbbb", duration: 4)
    check("estimated word offsets follow word length", offs.count == 2 && offs[0] == 0 && abs(offs[1] - 1.0) < 1e-9)
}

func parserTests() {
    func line(_ pcm: Int, chars: String, starts: [Double], ends: [Double]) -> String {
        let raw = Data(count: pcm * 2).base64EncodedString()
        let cs = chars.map { "\"\($0)\"" }.joined(separator: ",")
        return "{\"audio_base64\":\"\(raw)\",\"alignment\":{\"characters\":[\(cs)],\"character_start_times_seconds\":\(starts),\"character_end_times_seconds\":\(ends)}}"
    }
    var p = TTSChunkParser()
    _ = p.ingest(line: line(24_000, chars: "hi yo", starts: [0, 0.1, 0.2, 0.3, 0.4], ends: [0.1, 0.2, 0.3, 0.4, 0.5]))
    check("two words from one chunk", p.words.count == 2 && abs(p.words[1].start - 0.3) < 1e-9)
    check("duration follows samples", abs(p.duration - 1.0) < 1e-9)
    // second chunk stream-relative (times continue from 1.0)
    _ = p.ingest(line: line(24_000, chars: " ok", starts: [1.0, 1.1, 1.2], ends: [1.1, 1.2, 1.3]))
    check("stream-relative alignment is kept as is", p.words.count == 3 && abs(p.words[2].start - 1.1) < 1e-9)
    // third chunk chunk-relative (times restart at 0)
    _ = p.ingest(line: line(24_000, chars: " ab", starts: [0, 0.1, 0.2], ends: [0.1, 0.2, 0.3]))
    check("chunk-relative alignment is shifted by the audio before it", p.words.count == 4 && abs(p.words[3].start - 2.1) < 1e-9)
    var q = TTSChunkParser()
    check("garbage line is rejected", q.ingest(line: "not json") == nil)

    var pos = PlayedPosition(sampleRate: 24_000)
    pos.scheduled(frames: 12_000, at: 10.0); pos.scheduled(frames: 12_000, at: 10.0)
    check("position interpolates inside the playing buffer", abs(pos.seconds(at: 10.25) - 0.25) < 1e-9)
    check("position is capped at the buffer length during an underrun", abs(pos.seconds(at: 99) - 0.5) < 1e-9)
    pos.playedBack(at: 10.5)
    check("a played-back buffer is counted", abs(pos.seconds(at: 10.5) - 0.5) < 1e-9)
    pos.playedBack(at: 11.0)
    check("everything played equals the audio length", abs(pos.seconds(at: 50) - 1.0) < 1e-9)
}

func agentTests() {
    let canvas = CGSize(width: 800, height: 600)
    var parser = BeatStreamParser(canvas: canvas)
    check("partial say emits no event", parser.feed(#"{"say":"Watch the ca"#).isEmpty)
    check("closing the say string emits narration before any marks",
          parser.feed(#"fé lever pivot around its base.""#) == [.sayReady(beatID: 0, say: "Watch the café lever pivot around its base.")])
    check("a partial mark with escaped quotes does not emit early",
          parser.feed(#","marks":[{"do":"text","at":[-7,900],"text":"A \"braced { lab"#).isEmpty)
    let first = parser.feed(#"el}\"","atWord":99}"#)
    let streamedMark: Mark? = first.first.flatMap {
        if case .markReady(0, 0, let mark) = $0 { return mark }
        return nil
    }
    check("a complete mark emits before the array closes and ignores model timing",
          streamedMark?.kind == "text" && streamedMark?.text == #"A "braced { label}""#
          && streamedMark?.at == CGPoint(x: 0, y: 600) && (streamedMark?.duration ?? 0) < 1)
    let badMarkAndEnd = parser.feed(#",{"do":"unknown"}]}"#)
    check("unknown marks are dropped and closing a beat emits its final scene marks",
          badMarkAndEnd.count == 1 && badMarkAndEnd.first == streamedMark.map {
              .beatDone(beatID: 0, beat: Beat(say: "Watch the café lever pivot around its base.", marks: [$0]))
          })
    check("EOF does not duplicate a completed beat", parser.finish().isEmpty)

    let corrupt = #"{"marks":[],"say":"Wrong field order."}"# + "\r\n"
        + #"{"say":"This broken beat has usable speech.","marks":[{"do":"dot","at":[10,20]},"# + "\n"
        + #"{"do":"dot","at":[40,50]}"# + "\n"
    let recovered = parser.feed(corrupt)
    check("a line with keys in the wrong order is kept as a late beat, not dropped",
          recovered.first == .sayReady(beatID: 1, say: "Wrong field order.")
          && recovered.contains(.beatDone(beatID: 1, beat: Beat(say: "Wrong field order.", marks: []))))
    check("malformed lines recover at newline and close narration already delivered",
          recovered.contains(.sayReady(beatID: 2, say: "This broken beat has usable speech.")) && parser.skippedLines == 2)
    check("a late beat starts a new event group after a malformed standalone mark",
          parser.feed(#"{"say":"Now the next numbered lever appears."#).isEmpty
          && parser.feed("\"") == [.sayReady(beatID: 3, say: "Now the next numbered lever appears.")])
    let late = parser.feed(#","marks":[{"do":"line","pts":[[0,1],[70,80]]}"#)
    check("keys in any order, with extra leading keys, still deliver the narration",
          { var q = BeatStreamParser(canvas: canvas); let e = q.feed(#"{"id":7,"marks":[{"do":"dot","at":[5,6]}],"say":"Order should not matter."}"# + "\n")
            return e.first == .sayReady(beatID: 0, say: "Order should not matter.") && e.count == 3 }())
    check("a delayed mark still arrives with the already-spoken beat ID",
          late.count == 1 && late.contains { if case .markReady(3, 0, _) = $0 { return true }; return false })
    check("EOF closes a truncated beat without claiming a new say",
          parser.finish().contains { if case .beatDone(3, _) = $0 { return true }; return false })

    let display = ScreenshotDisplay(number: 2, frame: CGRect(x: -1440, y: 100, width: 1440, height: 900),
                                    pixels: CGSize(width: 2880, height: 1800))
    var repairs = BeatStreamParser(canvas: canvas, displays: [display])
    let points = repairs.feed(#"{"say":"Look here [POINT:1600,500:save button:screen2] and there [POINT:-20,9000:corner:screen2]. [POINT:none]","marks":[]}"#)
    let pointMarks = points.compactMap { event -> Mark? in
        if case .markReady(_, _, let mark) = event { return mark }
        return nil
    }
    check("screen tags are stripped from narration and become labelled point marks",
          points.first == .sayReady(beatID: 0, say: "Look here and there.")
          && pointMarks.map(\.text) == ["save button", "corner"] && pointMarks.first?.at == nil)
    check("point mapping scales pixels, clamps edges, flips Y, and accounts for a negative origin",
          pointMarks.map(\.screenLocation) == [CGPoint(x: -640, y: 750), CGPoint(x: -1440, y: 100)]
          && pointMarks.first?.screenPoint?.location(on: ScreenshotDisplay(number: 1, frame: display.frame, pixels: display.pixels)) == nil)
    _ = repairs.feed("\n")
    let defaultScreen = repairs.feed(#"{"say":"Click this control [POINT:5,40:menu] when ready.","marks":[]}"#)
    check("unattached or unnumbered targets retain the screen1 cue without guessing a global position",
          defaultScreen.contains {
              if case .markReady(_, _, let mark) = $0 { return mark.screenPoint?.screen == 1 && mark.screenLocation == nil }
              return false
          })
    _ = repairs.feed("\n")
    let arrow = repairs.feed(#"{"say":"Follow this arrow toward the target.","marks":[{"do":"arrow","pts":[[20,100],[160,100]]}"#)
    let final = repairs.feed(#",{"do":"rect","at":[200,90],"w":60,"h":40}]}"#)
    check("an arrow arrives immediately and the final beat snaps it to a later target",
          arrow.contains {
              if case .markReady(_, _, let mark) = $0 { return mark.points?.last == CGPoint(x: 160, y: 100) }
              return false
          } && final.contains {
              if case .beatDone(_, let beat) = $0 { return beat.marks.first?.points?.last == CGPoint(x: 192, y: 100) }
              return false
          })
    var alreadyKnown = BeatStreamParser(canvas: canvas)
    let knownTarget = alreadyKnown.feed(#"{"say":"Follow the arrow toward the visible target.","marks":[{"do":"rect","at":[200,90],"w":60,"h":40},{"do":"arrow","pts":[[20,100],[160,100]]}"#)
    let finished = alreadyKnown.feed("]}")
    check("arrow repair runs only when the beat closes, even if the target was already known",
          knownTarget.contains {
              if case .markReady(0, 1, let mark) = $0 { return mark.points?.last == CGPoint(x: 160, y: 100) }
              return false
          } && finished.contains {
              if case .beatDone(0, let beat) = $0 { return beat.marks.last?.points?.last == CGPoint(x: 192, y: 100) }
              return false
          })
    _ = repairs.feed("\n")
    let stage = repairs.feed(##"{"say":"The solids show how the pieces move.","marks":[{"do":"stage3d","stageID":"s1","rect":[10,20,300,250],"parts":[{"kind":"box","color":"#121212"},{"kind":"sphere","color":"#c8774a"},{"kind":"cone"}]}]}"##)
    check("3D validation replaces near-black or missing materials with steel and preserves useful colors",
          stage.contains {
              if case .markReady(_, _, let mark) = $0 {
                  return mark.stageID == "s1" && mark.parts?.map(\.color) == ["#9aa3b2", "#c8774a", "#9aa3b2"]
              }
              return false
          })
    let prompt = AgentPrompt.instructions(canvas: canvas)
    check("prompt requests say-first concise beats and omits word pins",
          prompt.contains("8–12 JSON Lines") && prompt.contains("6–12 words") && prompt.contains("\"say\" FIRST")
          && !prompt.contains("atWord") && prompt.contains("\"paint:leaf\"") && !prompt.contains("#"))
    check("prompt narrates one part per beat in a warm tone, uses 3D selectively, and grounds screen targets",
          prompt.contains("one part per beat") && prompt.contains("always speak while sketching")
          && prompt.contains("cheerful, warm, playful, light") && prompt.contains("only when asked for 3D or")
          && prompt.contains("point to or ring the real thing") && prompt.contains("cropped image"))
    check("spatial context and its attachment label accompany the original question",
          AgentPrompt.user(question: "What does that do?", displays: [display], spatialContext: "Circle around Save")
            .contains("Spatial context: Circle around Save\nImages in attachment order: screen2"))

    var bounded = BeatStreamParser(canvas: canvas, displays: [display])
    let pointOnly = bounded.feed(#"{"beat":1,"marks":[],"say":"[POINT:70,80:Save:screen2]"}"# + "\n")
    check("a recovered point-only beat retains its cue without starting speech", pointOnly.count == 2 && pointOnly.contains {
        if case .markReady(0, 0, let mark) = $0 { return mark.screenPoint?.screen == 2 }
        return false
    })
    let tooLong = #"{"say":"one two three four five six seven eight nine ten eleven twelve thirteen fourteen","marks":[]}"# + "\n"
    let emitted = bounded.feed(String(repeating: tooLong, count: 14))
    check("validator caps spoken words and total beats", emitted.count == 22 &&
          emitted.first == .sayReady(beatID: 1, say: "one two three four five six seven eight nine ten eleven twelve"))

    var materials = BeatStreamParser(canvas: canvas)
    let named = materials.feed(#"{"say":"These materials show the differences in this example.","marks":[{"do":"stage3d","rect":[10,20,200,160],"parts":[{"kind":"cyl","mat":"steel"},{"kind":"tube","mat":"glass","color":"sky"}]}]}"#)
    check("named material presets and optional real tone colors survive decoding", named.contains {
        if case .markReady(0, 0, let mark) = $0 {
            return mark.parts?.map(\.mat) == ["steel", "glass"] && mark.parts?.map(\.color) == [nil, "sky"]
        }
        return false
    })
}


let arguments = Array(CommandLine.arguments.dropFirst())
func sayQueueTests() {
    var parser = BeatStreamParser(canvas: CGSize(width: 800, height: 600))
    let queue = SayQueue()
    var spoken: [String] = [], drawn = 0, order: [String] = []
    queue.onSay = { _, t in spoken.append(t); order.append("say") }
    queue.onMark = { _, _, _ in drawn += 1; order.append("mark") }
    let chunks = [(#"{"say":"First sentence"#, 0.1), (#" goes here.""#, 0.5),
                  (#","marks":[{"do":"dot","at":[10,20]},"#, 0.7),
                  (#"{"do":"dot","at":[30,40]}]}"# + "\n", 1.4),
                  (#"{"say":"Second one follows.","marks":[{"do":"dot","at":[50,60]}]}"# + "\n", 2.0)]
    for (c, t) in chunks { queue.noteDelta(at: t); queue.ingest(parser.feed(c), at: t) }
    check("sentences reach the voice in order", spoken == ["First sentence goes here.", "Second one follows."])
    check("marks are passed on for drawing", drawn == 3)
    check("speech was handed over before any mark of its beat", queue.speechNeverWaitedOnMarks && order.first == "say")
    check("first delta, say, mark and beat completion are separately timed",
          queue.firstDeltaAt == 0.1 && queue.timings[0]?.sayReadyAt == 0.5
          && queue.timings[0]?.firstMarkAt == 0.7 && queue.timings[0]?.beatDoneAt == 1.4)
    let silentEvents = parser.feed(#"{"say":"[POINT:1,2:Open]","marks":[]}"# + "\n")
    check("say-first point-only records stream a mark and close with no audible text", silentEvents.count == 2)
    queue.ingest(silentEvents, at: 2.1)
    queue.ingest(parser.feed(#"{"say":"The next sentence is still delivered.","marks":[]}"#), at: 2.2)
    check("a silent point beat does not block later narration", spoken.last == "The next sentence is still delivered.")
}

final class AudioProbe: VoiceEvents {
    var log: [String] = []
    var times: [String: Double] = [:]
    func lineStarted(_ index: Int, at: Double) { log.append("start\(index)"); times["start\(index)"] = at }
    func wordReached(line: Int, word: Int, at: Double) { log.append("w\(line).\(word)") }
    func lineFinished(_ index: Int, at: Double) { log.append("end\(index)"); times["end\(index)"] = at }
}

func audioTests() {
    let probe = AudioProbe()
    let player = GaplessPlayer(events: probe)
    player.muted = true
    // Two silent sentences of 0.5 s and 0.4 s, queued together.
    do {
        try player.enqueue(index: 0, pcm: [Int16](repeating: 0, count: 12_000), wordOffsets: [0, 0.2, 0.35])
        try player.enqueue(index: 1, pcm: [Int16](repeating: 0, count: 9_600), wordOffsets: [0, 0.2])
    } catch { check("audio engine starts (\(error))", false); return }
    let until = Date().addingTimeInterval(4)
    while Date() < until, !probe.log.contains("end1") { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    player.stop()
    check("both sentences started and finished", probe.log.contains("start0") && probe.log.contains("end0") && probe.log.contains("start1") && probe.log.contains("end1"))
    check("events arrive in playback order", {
        let order = ["start0", "end0", "start1", "end1"].compactMap { probe.log.firstIndex(of: $0) }
        return order == order.sorted() && order.count == 4 }())
    check("every word was reported", ["w0.0", "w0.1", "w0.2", "w1.0", "w1.1"].allSatisfy { probe.log.contains($0) })
    if let e0 = probe.times["end0"], let s1 = probe.times["start1"] {
        check("the second sentence starts within 30 ms of the first ending (gapless)", abs(s1 - e0) < 0.03)
    } else { check("gapless timing was recorded", false) }
}

func spatialTests() {
    var hover = Trail()
    for i in 0..<10 { hover.add(x: 400 + Double(i % 3), y: 300 + Double(i % 2), at: Double(i) * 0.06) }
    check("a resting pointer is a hover", { if case .hover = hover.classify() { return true }; return false }())
    var quick = Trail(); quick.add(x: 10, y: 10, at: 0); quick.add(x: 11, y: 10, at: 0.1)
    check("a pointer that barely arrived is not a hover yet", quick.classify() == .none)
    var circle = Trail()
    for i in 0...40 { let a = Double(i) / 40 * 2 * .pi; circle.add(x: 500 + 80 * cos(a), y: 400 + 80 * sin(a), at: Double(i) * 0.02) }
    check("a loop is a circle with its bounding box", { if case let .circle(r) = circle.classify() { return abs(r.width - 160) < 1 } ; return false }())
    var swipe = Trail()
    for i in 0...30 { swipe.add(x: 100 + Double(i) * 10, y: 200, at: Double(i) * 0.02) }
    check("a straight swipe is a stroke", { if case .stroke = swipe.classify() { return true }; return false }())
    let display = CGSize(width: 1440, height: 900)
    let rect = circle.focusRect(in: display)
    check("the focus rect pads the circle and stays on screen", rect != nil && rect!.width > 160 && rect!.minX >= 0 && rect!.maxX <= 1440)
    var edge = Trail()
    for i in 0..<10 { edge.add(x: 5, y: 5, at: Double(i) * 0.06) }
    let corner = edge.focusRect(in: display)
    check("a hover at a corner is clamped to the display", corner != nil && corner!.minX == 0 && corner!.minY == 0 && corner!.width < 280)
    let px = SpatialMapping.pixelRect(CGRect(x: 100, y: 50, width: 200, height: 100), display: display, imagePixels: CGSize(width: 2880, height: 1800))
    check("display points map to retina pixels", px == CGRect(x: 200, y: 100, width: 400, height: 200))
    let text = SpatialPrompt.describe(.hover(x: 400, y: 300), element: ElementInfo(role: "AXButton", title: "Save", app: "Notes"), display: display)
    check("the prompt names the spot and the element", text.contains("(400, 300)") && text.contains("AXButton") && text.contains("\"Save\"") && text.contains("Notes"))
    check("no gesture gives no prompt", SpatialPrompt.describe(.none, element: nil, display: display).isEmpty)
}

@MainActor
func appTests() {
    var reads = 0
    var stored: String?
    let cache = CredentialCache(read: { reads += 1; return stored }, write: { stored = $0 }, remove: { stored = nil })
    check("Keychain misses are cached across settings and voice reads",
          cache.savedKey == nil && cache.config(environment: [:]) == nil && reads == 1)
    do {
        try cache.save("  test-value\n")
        let cached = cache.config(environment: [:])?.apiKey
        let override = cache.config(environment: ["ELEVENLABS_API_KEY": "fixture-override"])?.apiKey
        try cache.clear()
        check("save and remove update the process cache without another Keychain read",
              cached == "test-value" && override == "fixture-override" && cache.savedKey == nil && stored == nil && reads == 1)
    } catch { check("credential cache saves and removes", false) }
    check("Settings Paste stores private-pasteboard text and Edit registers Command-V", AppShell.testSettingsPaste())

    var chord = TalkChord()
    check("Control-Option begins on the second modifier and releases on either modifier",
          chord.update(.control) == nil && chord.update([.control, .option]) == .pressed
          && chord.update([.control, .option, .shift]) == nil && chord.update(.option) == .released
          && chord.update([]) == nil)
    let ready = PermissionState(microphone: true, screenRecording: true, inputMonitoring: false)
    let missing = PermissionState(microphone: true, screenRecording: false, inputMonitoring: true)
    check("onboarding requires microphone and screen but not Input Monitoring", ready.canContinue && !missing.canContinue)
    let caption = CaptionFocus(text: "The  beam pivots.", wordIndex: 1)
    check("captions highlight the current word and preserve spaces around it",
          caption.before == "The  " && caption.current == "beam" && caption.after == " pivots."
          && CaptionFocus(text: "Untimed", wordIndex: nil).after == "Untimed")
    check("the reference icon and both mascot poses load from the SwiftPM bundle", AppShellPreview.hasReferenceArtwork)
}

let command = arguments.first ?? ""
switch command {
case "selftest":
    sceneTests()
    voiceTests()
    agentTests()
    sayQueueTests()
    spatialTests()
    parserTests()
    for (name, passed) in stageSelfTests() { check(name, passed) }
    MainActor.assumeIsolated { appTests() }
    print(failures == 0 ? "all passed" : "\(failures) FAILED")
    exit(failures == 0 ? 0 : 1)
case "assistant":
    MainActor.assumeIsolated { AppShell.run() }
case "notch-preview":
    guard arguments.count == 2 else {
        print("usage: ore notch-preview <directory>")
        exit(2)
    }
    do {
        let directory = URL(fileURLWithPath: arguments[1], isDirectory: true)
        try MainActor.assumeIsolated { try AppShellPreview.write(to: directory) }
        print("Wrote menu bar, notch, captions, settings and onboarding previews.")
    } catch {
        print("Preview failed: \(error.localizedDescription)")
        exit(1)
    }
case "selftest-audio":
    audioTests()
    print(failures == 0 ? "all passed" : "\(failures) FAILED")
    exit(failures == 0 ? 0 : 1)
case "voice-live":
    // Requests every sentence at once (as soon as its text is known) and reports when each is ready. No playback.
    guard let config = ElevenLabsConfig.fromEnvironment() else { print("set ELEVENLABS_API_KEY"); exit(2) }
    let sentences = ["Here is how a lever works.", "Push down on one end of the beam.", "The other end lifts the weight.", "A longer arm needs less force."]
    let started = Date()
    Task {
        do {
            var results = [SynthesisResult?](repeating: nil, count: sentences.count)
            var ready = [Double](repeating: 0, count: sentences.count)
            try await withThrowingTaskGroup(of: (Int, SynthesisResult, Double).self) { group in
                for (i, t) in sentences.enumerated() {
                    group.addTask { let r = try await ElevenLabsClient.synthesize(t, config: config); return (i, r, Date().timeIntervalSince(started)) }
                }
                for try await (i, r, at) in group { results[i] = r; ready[i] = at - r.totalLatency + r.firstAudioLatency }
            }
            let lines = results.compactMap { $0?.line }
            let plan = Gapless.schedule(lines: lines, readyAt: ready)
            for (i, p) in plan.enumerated() {
                print(String(format: "line %d: first audio %.0f ms, plays %.2f s, starts at %.2f s, gap %.2f s, %d words", i + 1,
                             results[i]!.firstAudioLatency * 1000, lines[i].duration, p.start, p.gap, lines[i].wordOffsets.count))
            }
            if CommandLine.arguments.contains("--play") {
                final class Probe: VoiceEvents {
                    var starts: [Int: Double] = [:], ends: [Int: Double] = [:], words = 0
                    func lineStarted(_ i: Int, at: Double) { starts[i] = at }
                    func wordReached(line: Int, word: Int, at: Double) { words += 1 }
                    func lineFinished(_ i: Int, at: Double) { ends[i] = at }
                }
                let probe = Probe()
                let player = GaplessPlayer(events: probe)
                for (i, r) in results.enumerated() { try player.enqueue(index: i, pcm: r!.pcm, wordOffsets: r!.line.wordOffsets) }
                let t0 = Date()
                while Date().timeIntervalSince(t0) < 14, probe.ends.count < sentences.count { await Task.yield(); try await Task.sleep(nanoseconds: 20_000_000) }
                player.stop()
                if let first = probe.starts[0], let last = probe.ends[sentences.count - 1] {
                    let audio = results.compactMap { $0?.line.duration }.reduce(0, +)
                    print(String(format: "heard: %.2f s of wall time for %.2f s of audio (%.0f ms of silence in total)", last - first, audio, max(0, last - first - audio) * 1000))
                }
                print("played \(probe.ends.count) of \(sentences.count) lines, \(probe.words) word events")
            }
            print(String(format: "answer ends at %.2f s; v1 style (request after previous ends + 0.35 s pause) would end at about %.2f s",
                         plan.last!.end, v1End(results.compactMap { $0 })))
            exit(0)
        } catch { print("failed:", error); exit(1) }
    }
    RunLoop.main.run()
case "snapshot3d":
    guard arguments.count == 5, let time = Double(arguments[2]), time.isFinite else {
        print("Usage: ore snapshot3d <scene.json> <seconds> <output.png> <#rrggbb|transparent>")
        exit(2)
    }
    do {
        let input = try Data(contentsOf: URL(fileURLWithPath: arguments[1]))
        let scene = try JSONDecoder().decode(StageScene.self, from: input)
        let renderer = try StageRenderer(scene: scene)
        let png = try renderer.png(at: time, background: arguments[4])
        try png.write(to: URL(fileURLWithPath: arguments[3]), options: .atomic)
    } catch {
        FileHandle.standardError.write(Data(("snapshot3d: " + error.localizedDescription + "\n").utf8))
        exit(1)
    }
default:
    print("ore v2. commands: assistant, notch-preview <directory>, selftest, selftest-audio, voice-live, snapshot3d")
}

func v1End(_ r: [SynthesisResult]) -> Double {
    var t = 0.0
    for x in r { t += x.firstAudioLatency + x.line.duration + 0.35 }
    return t - 0.35
}
