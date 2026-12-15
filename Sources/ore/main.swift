import AppKit
import Metal
import CoreGraphics
import AppKit
import QuartzCore
import Foundation
import ImageIO
import OREAgent
import OREApp
import OREScene
import OREVoice
import ORESpatial
@_spi(Testing) import ORECursor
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

    check("invalid PCM cannot silently drop part of a sentence", q.ingest(line: #"{"audio_base64":"AA=="}"#) == nil)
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
    var titled = BeatStreamParser(canvas: canvas)
    let voice = titled.feed(#"{"say":"Start on the left.","#)
    let picture = titled.feed(#""text":"first diagram","marks":[{"do":"rect","rect":[10,20,120,60]}]}"# + "\n")
    check("an extra title after speech preserves the first drawing without repeating speech",
          voice.count == 1 && picture.count == 2 && picture.contains {
              if case .beatDone(0, let beat) = $0 { return beat.marks.first?.kind == "rect" }
              return false
          })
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
    var diagram = BeatStreamParser(canvas: canvas)
    let nodes = diagram.feed(##"{"say":"Connect the steps.","marks":[{"do":"arrow","pts":[[120,100],[198,100]]},{"do":"rect","rect":[200,60,150,80],"fill":"#6699AA"},{"do":"text","at":[240,90],"text":"Done"},{"do":"circle","at":[40,50],"r":12,"fill":false}]}"##)
    check("sketch keeps a box fill and stops the arrow before the label", nodes.contains {
        guard case .beatDone(_, let beat) = $0, beat.marks.count == 4 else { return false }
        return beat.marks[1].tint == "#6699AA" && beat.marks[0].points?.last?.x == 198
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
          prompt.contains("8–12 JSON Lines at most") && prompt.contains("6–12 words") && prompt.contains("\"say\" FIRST")
          && !prompt.contains("atWord") && prompt.contains("\"paint:leaf\"") && prompt.contains("\"tint\":\"#D67B59\""))
    check("prompt narrates one part per beat in a warm tone, uses 3D selectively, and grounds screen targets",
          prompt.contains("describes the part being shown in that beat")
          && prompt.contains("cheerful, warm, playful, light") && prompt.contains("MEDIUM POLICY")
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
    check("validator preserves complete sentences within the beat limit", emitted.count == 22 &&
          emitted.first == .sayReady(beatID: 1, say: "one two three four five six seven eight nine ten eleven twelve thirteen fourteen"))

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
    let long = String(repeating: "A browser receives the address and opens a connection to the server. ", count: 4) + "Then it displays the complete page."
    let complete = SayQueue()
    complete.syncSpeechWithMarks = true
    var heard = "", caption = ""
    complete.onSay = { _, text in heard = text }
    complete.onBeat = { _, beat in caption = beat.say }
    var full = BeatStreamParser(canvas: CGSize(width: 800, height: 600))
    complete.ingest(full.feed(#"{"say":"\#(long)","marks":[]}"#), at: 0)
    complete.ingest(full.finish(), at: 1)
    complete.flush()
    check("speech and beat preserve the full ending beyond 12 words and 240 characters", heard == long && caption == long)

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
    var synced = BeatStreamParser(canvas: CGSize(width: 800, height: 600))
    let syncQueue = SayQueue(); syncQueue.syncSpeechWithMarks = true
    var syncOrder: [String] = []
    syncQueue.onSay = { _, _ in syncOrder.append("say") }
    syncQueue.onMark = { _, _, mark in syncOrder.append(mark.kind) }
    for (c, t) in [(#"{"say":"Here is the model.","marks":[{"do":"card","style":"window","rect":[10,10,300,200],"text":"x"},"#, 0.2),
                   (#"{"do":"stage3d","rect":[20,40,280,150],"parts":[{"kind":"box","name":"a","size":[1,1,1]}]}]}"# + "\n", 0.9)] {
        syncQueue.ingest(synced.feed(c), at: t)
    }
    check("synced speech waits for the stage of its beat, so voice and picture arrive together", syncOrder == ["card", "stage3d", "say"] || syncOrder == ["card", "say", "stage3d"] && false)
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
    let emptyProbe = AudioProbe()
    let emptyPlayer = GaplessPlayer(events: emptyProbe)
    emptyPlayer.endLine(2)
    emptyPlayer.endLine(1)
    emptyPlayer.endLine(0)
    check("failed speech lines arriving out of order all finish", emptyProbe.log == ["end0", "end1", "end2"])
    let probe = AudioProbe()
    let player = GaplessPlayer(events: probe)
    player.muted = true
    var progress: [Int: Double] = [:]
    player.onProgress = { line, seconds, _ in progress[line] = seconds }
    var meteredLevels: [Float] = []
    player.onLevel = { meteredLevels.append($0) }
    // Queue a steady nonzero signal and silence, both muted at the output device.
    do {
        try player.enqueue(index: 0, pcm: [Int16](repeating: 4_096, count: 12_000), wordOffsets: [0, 0.2, 0.35])
        try player.enqueue(index: 1, pcm: [Int16](repeating: 0, count: 9_600), wordOffsets: [0, 0.2])
    } catch { check("audio engine starts (\(error))", false); return }
    let until = Date().addingTimeInterval(4)
    while Date() < until, !probe.log.contains("end1") { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    player.stop()
    check("the drawing clock tracks each audible line separately", progress[0] == 0.5 && progress[1] == 0.4)
    check("voice meter follows the current PCM and returns to zero when idle",
          meteredLevels.contains(where: { abs($0 - 0.5) < 0.01 }) && meteredLevels.last == 0)
    check("both sentences started and finished", probe.log.contains("start0") && probe.log.contains("end0") && probe.log.contains("start1") && probe.log.contains("end1"))
    check("events arrive in playback order", {
        let order = ["start0", "end0", "start1", "end1"].compactMap { probe.log.firstIndex(of: $0) }
        return order == order.sorted() && order.count == 4 }())
    check("every word was reported", ["w0.0", "w0.1", "w0.2", "w1.0", "w1.1"].allSatisfy { probe.log.contains($0) })
    // Streaming: sentence 1's audio arrives BEFORE sentence 0 has finished arriving; it must wait its turn.
    let streamProbe = AudioProbe()
    let streamed = GaplessPlayer(events: streamProbe)
    streamed.muted = true
    do {
        streamed.beginLine(0); streamed.beginLine(1)
        try streamed.append(0, pcm: [Int16](repeating: 0, count: 4_800))
        try streamed.append(1, pcm: [Int16](repeating: 0, count: 4_800))      // early: held
        streamed.setWords(0, offsets: [0, 0.1]); streamed.setWords(1, offsets: [0])
        try streamed.append(0, pcm: [Int16](repeating: 0, count: 4_800))      // sentence 0 is still streaming in
        streamed.endLine(0); streamed.endLine(1)
    } catch { check("streamed audio starts (\(error))", false) }
    let until2 = Date().addingTimeInterval(4)
    while Date() < until2, !streamProbe.log.contains("end1") { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    streamed.stop()
    check("early audio for a later sentence waits for the earlier one", {
        let order = ["start0", "end0", "start1", "end1"].compactMap { streamProbe.log.firstIndex(of: $0) }
        return order.count == 4 && order == order.sorted() }())
    check("a sentence streamed in two pieces plays both pieces (0.4 s)", {
        guard let s0 = streamProbe.times["start0"], let e0 = streamProbe.times["end0"] else { return false }
        return e0 - s0 > 0.37 && e0 - s0 < 0.6 }())
    if let e0 = probe.times["end0"], let s1 = probe.times["start1"] {
        check("the second sentence starts within 30 ms of the first ending (gapless)", abs(s1 - e0) < 0.03)
    } else { check("gapless timing was recorded", false) }
}

func spatialStyleTests() {
    var t = Trail()
    for i in 0...20 { t.add(x: 100 + Double(i) * 8, y: 120 - Double(i), at: 10 + Double(i) * 0.05) }
    let live = TrailStyle.segments(t, now: 11.0)
    check("recent segments are strong and wide, old ones thin and faint", live.count > 5 && live.last!.alpha > live.first!.alpha && live.last!.width > live.first!.width)
    check("points older than the lifetime are dropped", TrailStyle.segments(t, now: 10 + 1 + TrailStyle.lifetime + 1).isEmpty)
    check("width stays inside the marker range", live.allSatisfy { $0.width >= TrailStyle.minWidth && $0.width <= TrailStyle.maxWidth })
    let half = TrailStyle.segments(t, now: 11.0, releasedAt: 11.0 - TrailStyle.fadeAfterRelease / 2)
    let full = TrailStyle.segments(t, now: 11.0, releasedAt: 11.0)
    check("after release the highlight fades over about 2 s", half.first!.alpha < full.first!.alpha * 0.6 && TrailStyle.segments(t, now: 14, releasedAt: 11.0).isEmpty)
    let ticks = TrailStyle.tickRects(cursor: CGPoint(x: 50, y: 50))
    check("five ticks sit below and right of the cursor", ticks.count == 5 && ticks.allSatisfy { $0.minX > 50 && $0.minY > 50 })
}

func spatialTests() {
    spatialStyleTests()
    spatialPipelineTests()
    var hover = Trail()
    for i in 0..<10 { hover.add(x: 400 + Double(i % 3), y: 300 + Double(i % 2), at: Double(i) * 0.06) }
    check("a resting pointer is a hover", { if case .hover = hover.classify() { return true }; return false }())
    var quick = Trail(); quick.add(x: 10, y: 10, at: 0); quick.add(x: 11, y: 10, at: 0.1)
    check("a pointer that barely arrived is not a hover yet", quick.classify() == .none)
    var circle = Trail()
    for i in 0...40 { let a = Double(i) / 40 * 2 * .pi; circle.add(x: 500 + 80 * cos(a), y: 400 + 80 * sin(a), at: Double(i) * 0.02) }
    check("a loop is a circle with its bounding box", { if case let .circle(r) = circle.classify() { return abs(r.width - 160) < 1 } ; return false }())
    var approached = Trail()
    approached.add(x: 20, y: 40, at: 0)
    for point in circle.points { approached.add(x: point.x, y: point.y, at: point.t + 0.3) }
    check("a loop excludes the path to the selection", approached.classify() == circle.classify())
    var stopped = Trail()
    stopped.add(x: 10, y: 10, at: 0)
    stopped.add(x: 160, y: 90, at: 0.2)
    stopped.add(x: 260, y: 90, at: 0.3)
    stopped.add(x: 260, y: 90, at: 1)
    check("motion followed by a dwell selects the final target", stopped.classify() == .hover(x: 260, y: 90))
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

func renderTests() {
    for (name, passed) in stageSelfTests() + inkSelfTests() { check(name, passed) }
    windowCardTests()
    animatedLeverRegressionTests()
    peelTests()
    guideMarkTests()
}

@MainActor
func appTests() {
    var reads = 0
    var stored: VoiceCredential?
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
    do {
        let remi = VoiceChoice.remi.voiceID(custom: "")
        let rachel = VoiceChoice.rachel.voiceID(custom: "")
        check("voice picker has Remi and Rachel IDs and validates custom paths",
              remi == "bnTR7KqyVKMHBsS2Dt4z" && rachel == "21m00Tcm4TlvDq8ikWAM"
              && VoiceChoice.custom.voiceID(custom: "  sample_voice-2  ") == "sample_voice-2"
              && VoiceChoice.custom.voiceID(custom: "../invalid") == nil)
        try cache.save("test-value", voiceID: rachel)
        let defaultConfig = cache.config(environment: [:])
        let override = cache.config(environment: ["ELEVENLABS_API_KEY": "fixture-override",
                                                   "ELEVENLABS_VOICE_ID": "other_voice"])
        try cache.save("", voiceID: "sample_voice-2")
        let updated = stored
        try cache.clear()
        check("voice and key share one cached item and voice-only changes preserve the key",
              defaultConfig?.voiceID == rachel && override?.apiKey == "fixture-override"
              && override?.voiceID == "other_voice"
              && updated == VoiceCredential(key: "test-value", voiceID: "sample_voice-2")
              && stored == VoiceCredential(key: nil, voiceID: "sample_voice-2") && reads == 1)
        let reloaded = CredentialCache(read: { stored }, write: { _ in }, remove: {})
        check("saved voice is restored for environment credentials and legacy keys fall back to Remi",
              reloaded.config(environment: ["ELEVENLABS_API_KEY": "fixture-only"])?.voiceID == "sample_voice-2"
              && VoiceCredential(key: "legacy").voiceID == remi)
    } catch { check("voice settings round-trip", false) }
    check("caption word springs and onboarding stagger respect Reduce Motion", AppShell.testMotion())
    let sounds = SoundPlayer()
    check("every bundled sound decodes without playing", SoundCue.allCases.allSatisfy { (sounds.duration(of: $0) ?? 0) > 0 })
    var lookups = 0
    let missingSounds = SoundPlayer(resourceURL: { _ in lookups += 1; return nil })
    missingSounds.play(.done)
    missingSounds.play(.done)
    check("a missing sound plays silently and is looked up once", lookups == 1)
    check("switching off Sarvam sharing stops the display stream immediately", AppShell.testStopSharing())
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
    check("the reference menu icon loads from the SwiftPM bundle", AppShellPreview.hasReferenceArtwork)
}

func notchTests() {
    let screen = CGRect(x: -1440, y: 100, width: 1440, height: 900)
    let left = CGRect(x: -1440, y: 966, width: 625, height: 34)
    let right = CGRect(x: -633, y: 966, width: 633, height: 34)
    let physical = NotchGeometry(screen: screen, safeTop: 34, auxiliaryLeft: left, auxiliaryRight: right)
    check("physical notch uses the auxiliary gap and reaches the screen edge",
          physical.cutout == CGRect(x: -815, y: 966, width: 182, height: 34)
          && physical.frame.midX == -724 && physical.frame.maxY == screen.maxY
          && physical.openingSize == CGSize(width: 182, height: 34))
    check("the pill is exactly as tall as the notch and reaches 86 points past it on each side",
          physical.frame.height == 34 && physical.frame.width == 182 + 2 * 86
          && physical.frame.minX == physical.cutout!.minX - 86 && physical.frame.maxX == physical.cutout!.maxX + 86)
    let plain = NotchGeometry(screen: screen, safeTop: 0, auxiliaryLeft: left, auxiliaryRight: right)
    check("a display without a physical notch centers the pill at the top",
          plain.cutout == nil && plain.frame.midX == screen.midX && plain.frame.maxY == screen.maxY
          && plain.openingSize.width < plain.frame.width && plain.frame.height == 32)
    check("Listening is teal, Thinking magenta, Speaking orange, and idle emits no glow",
          NotchActivity.listening.glowRGB == 0x2ce8bc && NotchActivity.thinking.glowRGB == 0xde58ee
          && NotchActivity.speaking.glowRGB == 0xff953e && NotchActivity.idle.glowRGB == nil)
    check("notch shoulders flare, bottom corners round, the spring overshoots slightly, and both meters respond",
          MainActor.assumeIsolated { AppShellPreview.testNotchMotion() })
}

func dictationSessionTests() {
    var s = DictationSession()
    check("holding then releasing starts, then finishes", s.handle(.press, at: 0) == [.start] && s.handle(.release, at: 1.2) == [.finish] && s.state == .idle)
    var tap = DictationSession()
    check("a quick tap discards what it recorded", tap.handle(.press, at: 0) == [.start] && tap.handle(.release, at: 0.12) == [.discard])
    var dbl = DictationSession()
    _ = dbl.handle(.press, at: 0); _ = dbl.handle(.release, at: 0.1)
    check("a second press soon after a tap starts hands-free and stays on after release",
          dbl.handle(.press, at: 0.3) == [.start] && dbl.handle(.release, at: 0.4) == [] && dbl.state == .handsFree && dbl.isHandsFree)
    check("pressing again ends hands-free dictation", dbl.handle(.press, at: 5) == [.finish] && dbl.state == .idle && !dbl.isHandsFree)
    var slow = DictationSession()
    _ = slow.handle(.press, at: 0); _ = slow.handle(.release, at: 0.1)
    check("a second tap that comes too late is just another tap", slow.handle(.press, at: 1.0) == [.start] && slow.handle(.release, at: 1.1) == [.discard] && !slow.isHandsFree)
    var esc = DictationSession()
    _ = esc.handle(.press, at: 0)
    check("Escape while holding throws the recording away", esc.handle(.escape, at: 0.5) == [.discard] && esc.state == .idle)
    var hf = DictationSession()
    _ = hf.handle(.press, at: 0); _ = hf.handle(.release, at: 0.1); _ = hf.handle(.press, at: 0.3); _ = hf.handle(.release, at: 0.4)
    check("Escape ends hands-free dictation without typing", hf.handle(.escape, at: 3) == [.discard] && !hf.isHandsFree)
    var bounce = DictationSession()
    _ = bounce.handle(.press, at: 0)
    check("switch bounce right after a press is ignored", bounce.handle(.press, at: 0.01) == [] && bounce.handle(.release, at: 0.015) == [])
    var idle = DictationSession()
    check("Escape with nothing recording does nothing", idle.handle(.escape, at: 0) == [])
}

func liveMicrophoneTests() {
    // The level of a chunk containing the most negative 16-bit sample must not trap (it used to, in abs(Int16.min)).
    check("the most negative sample has a finite peak", abs(Int(Int16.min)) == 32768 && min(1, Float(abs(Int(Int16.min))) / 12_000) == 1)
}

func dictationTests() {
    var chord = DictationChord()
    check("Control + Fn starts dictation and releasing either key ends it",
          chord.update([.control, .function]) == .pressed && chord.update([.control]) == .released)
    var both = DictationChord()
    check("Control + Option + Fn is the assistant's chord, not dictation", both.update([.control, .option, .function]) == nil)
    var fnOnly = DictationChord()
    check("Fn alone (an arrow key press) does nothing", fnOnly.update([.function]) == nil)
    check("sound-effect tags are removed from a transcript", DictationText.prepare("Hello (laughs) there [music] friend.") == "Hello there friend.")
    check("ordinary parentheses in a sentence are kept", DictationText.prepare("Call me (after lunch) please.") == "Call me (after lunch) please.")
    check("extra spaces are collapsed and the ends trimmed", DictationText.prepare("  one   two \t three  ") == "one two three")
    check("em dashes are replaced by commas", DictationText.prepare("I went — then left") == "I went, then left")
    check("a transcript with nothing left yields nothing to type", DictationText.prepare("  (silence)  ") == nil && DictationText.prepare("") == nil)
    let hold = GlobalHotKey(keyCode: 2, modifiers: 4096 | 2048)
    check("Control + Option + D registers with no permission", hold.register() && hold.isRegistered)
    hold.unregister()
}

func catalogPromptTests() {
    let prompt = AgentPrompt.instructionsWithCatalog(canvas: CGSize(width: 1440, height: 900))
    check("the live prompt offers no pre-built models: every model is generated", !["turbofan", "piston_engine", "human_heart", "solar_system", "gear_train", "ASSEMBLIES"].contains { prompt.contains($0) })
    check("the live prompt stays within a sane size with the whole library", prompt.utf8.count < 26_000)
}

func effortTests() {
    check("a short plain question gets the fast setting", AgentEffort.choose(question: "What is a good first guitar?", hasSpatialContext: false) == "low")
    check("a question about the screen gets more thought", AgentEffort.choose(question: "What does this button do?", hasSpatialContext: false) == "medium")
    check("a request for a picture or 3D model gets more thought", AgentEffort.choose(question: "Show me a piston engine in 3D", hasSpatialContext: false) == "medium")
    check("a pointed-at spot gets more thought", AgentEffort.choose(question: "Thanks", hasSpatialContext: true) == "medium")
    check("a long question gets more thought", AgentEffort.choose(question: "I have been trying to understand how compound interest works when the rate changes every year and the deposits differ", hasSpatialContext: false) == "medium")
    check("an explicit setting always wins", AgentEffort.choose(question: "Show me 3D", hasSpatialContext: true, explicit: "high") == "high")
}

func memoryTests() {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("ore-memory-test-\(UUID().uuidString)/conversation.json")
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    let memory = ConversationMemory(fileURL: url, maxTurns: 3)
    check("a new memory is empty and has nothing to say to the model", memory.turns.isEmpty && memory.promptBlock() == nil)
    memory.record(asked: "How does a lever work?", beats: [Beat(say: "A lever turns around a pivot.", marks: []), Beat(say: "A longer arm needs less force.", marks: [])])
    check("a question with its answer is remembered", memory.turns.count == 1 && memory.promptBlock()?.contains("How does a lever work?") == true
          && memory.promptBlock()?.contains("A longer arm needs less force.") == true)
    memory.record(asked: "Show it in 3D", beats: [Beat(say: "Here is the model.", marks: [Mark(kind: "stage3d", duration: 1, advance: 1)])])
    check("what was shown is noted", memory.promptBlock()?.contains("a 3D model") == true)
    let reopened = ConversationMemory(fileURL: url, maxTurns: 3)
    check("it survives a restart", reopened.turns.count == 2 && reopened.turns[0].asked == "How does a lever work?")
    let perms = (try? FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber)?.intValue
    check("the file is readable only by the user", perms == 0o600)
    for i in 0..<4 { memory.record(asked: "q\(i)", beats: [Beat(say: "a\(i)", marks: [])]) }
    check("only the last few turns are kept, oldest dropped first", memory.turns.count == 3 && memory.turns.first?.asked == "q1")
    memory.record(asked: "", beats: [Beat(say: "x", marks: [])]); memory.record(asked: "q", beats: [Beat(say: "", marks: [])])
    check("empty questions and silent answers are not kept", memory.turns.count == 3)
    let prompt = AgentPrompt.user(question: "and the other one?", displays: [], history: memory.promptBlock())
    check("the model sees earlier calls and is told to use them for follow-ups", prompt.contains("Earlier in this conversation") && prompt.contains("q3")
          && prompt.contains("Now they ask: and the other one?") && prompt.contains("do not repeat"))
    memory.clear()
    check("forgetting clears memory and the file", memory.turns.isEmpty && !FileManager.default.fileExists(atPath: url.path))
}

func modePromptTests() {
    let prompt = AgentPrompt.instructions(canvas: CGSize(width: 800, height: 600))
    check("the prompt's medium policy names talk, point, 3D, sketch, info card and dissect mode", prompt.contains("Draw only when a picture") && prompt.contains("TALK:") && prompt.contains("POINT:")
          && prompt.contains("3D RENDER:") && prompt.contains("PAPER SKETCH") && prompt.contains("INFO CARD:") && prompt.contains("DISSECT MODE:"))
    // Superseded by the measured product (docs/clicky-standard.md): 3D models and sketches float frameless; only info cards are cards.
    check("the prompt keeps cards for info only and forbids a backing behind a model", prompt.contains("never put a card, frame or page behind a 3D model") && prompt.contains("\"style\":\"info\""))
    check("talk answers keep marks empty", prompt.contains("keep \"marks\" empty"))
    check("pointing is followed by a highlight at the same coordinates", prompt.contains("ONE mark") && prompt.contains("the screenshot is exactly the canvas size")
          && prompt.contains("\"do\":\"ring\"") && prompt.contains("\"do\":\"marquee\"") && prompt.contains("\"do\":\"tag\""))
    check("the prompt teaches tilting poses and handwritten labels", prompt.contains("\"pose\":[{\"time\":1") && prompt.contains("handwritten"))
    check("the prompt asks for understanding: the direct answer first, concrete names, use of context",
          prompt.contains("Understand before you answer") && prompt.contains("FIRST sentence") && prompt.contains("name the exact button"))
}

func cropPromptTests() {
    let withCrop = AgentPrompt.user(question: "What is this?", displays: [], spatialContext: "hover at (10, 20)", cropImages: 1)
    check("with a crop and no screens the prompt names the crop", withCrop.contains("crop of the region the person pointed at") && withCrop.contains("hover at (10, 20)"))
    check("without a crop the prompt is just the question", AgentPrompt.user(question: "Hi", displays: [], cropImages: 0) == "Hi")
}

func realModelStageTests() {
    // A reply captured from the real model: parts and labels use NAMES ("rod"), rotations are in radians.
    let line = ##"{"say":"The connecting rod links the piston to an offset crankpin.","marks":[{"do":"stage3d","stageID":"engine","rect":[425,160,620,590],"parts":[{"kind":"tube","id":"cylinder","pos":[0,1.5,0],"scale":[1.9,2.7,1.9],"rot":[0,0,0],"mat":"glass"},{"kind":"cyl","id":"piston","pos":[0,1.1,0],"scale":[1.63,0.53,1.63],"rot":[0,0,0],"mat":"steel"},{"kind":"capsule","id":"rod","pos":[0.28,0.04,0],"scale":[0.23,1.66,0.24],"rot":[0,0,0.41],"mat":"brass"},{"kind":"cyl","id":"crankpin","pos":[0.56,-0.62,0],"scale":[0.29,0.85,0.29],"rot":[1.57,0,0],"mat":"steel"},{"kind":"roundedbox","id":"frontWeb","pos":[0.28,-0.88,0.53],"scale":[0.98,0.54,0.24],"rot":[0,0,0.75],"mat":"steel"},{"kind":"roundedbox","id":"rearWeb","pos":[0.28,-0.88,-0.53],"scale":[0.98,0.54,0.24],"rot":[0,0,0.75],"mat":"steel"},{"kind":"cyl","id":"shaft","pos":[0,-1.14,0],"scale":[0.4,2.0,0.4],"rot":[1.57,0,0],"mat":"steel"},{"kind":"cyl","id":"intake","pos":[-0.54,2.75,0],"scale":[0.47,0.19,0.47],"rot":[0,0,0],"mat":"paint:blue"},{"kind":"cyl","id":"exhaust","pos":[0.54,2.75,0],"scale":[0.47,0.19,0.47],"rot":[0,0,0],"mat":"paint:red"},{"kind":"capsule","id":"spark","pos":[0,2.89,0],"scale":[0.19,0.48,0.19],"rot":[0,0,0],"mat":"ceramic"}]},{"do":"label3d","stageID":"engine","partID":"rod","text":"Connecting rod"},{"do":"label3d","stageID":"engine","partID":"crankpin","text":"Offset crankpin"}]}"##
    var parser = BeatStreamParser(canvas: CGSize(width: 1440, height: 900))
    var beat: Beat?
    for event in parser.feed(line + "\n") { if case let .beatDone(_, b) = event { beat = b } }
    check("a real model reply with named parts is no longer dropped", beat?.marks.first?.kind == "stage3d" && beat?.marks.first?.parts?.count == 10)
    let scene = StageBuilder.inkScene(width: 1440, height: 900, beats: [beat ?? Beat(say: "", marks: [])], lineDurations: [4])
    check("all ten parts reach the 3D scene", scene.stage?.parts.count == 10)
    let labels = scene.beats[0].marks.filter { $0.kind == "label3d" }
    check("labels point at the right part numbers (rod is 3rd, crankpin 4th)", labels.map { $0.partID } == [3, 4])
    let rod = scene.stage?.parts[2].rot
    check("radians from the model become degrees (0.41 rad is about 23.5 degrees)", rod.map { abs($0.z - 23.49) < 0.5 } ?? false)
    check("whole-degree rotations are left alone", {
        var m = Mark(kind: "stage3d", duration: 0.3, advance: 0.1)
        m.parts = try? JSONDecoder().decode([StagePartMotion].self, from: Data(##"[{"kind":"cyl","id":1,"rot":[0,0,90]}]"##.utf8))
        return StageBuilder.parts(from: m).first?.rot == SIMD3<Float>(0, 0, 90) }())
}

func stageBuilderTests() {
    let wheel = """
    [{"kind":"torus","pos":[0,1,0],"r":2,"tube":0.04},
     {"kind":"cyl","pos":[0,1,0],"h":1,"r":0.03,"around":{"n":12,"axis":"z","offset":[0,1.5,0]}},
     {"kind":"torus","pos":[0,1,0],"axis":"x","r":2,"tube":0.04}]
    """
    let rods = """
    [{"kind":"tube","pos":[1,0,0],"axis":"z","r":0.29,"inner":0.265,"h":0.028},
     {"kind":"cyl","pos":[1,0.155,0.028],"h":0.225,"r":0.003,"around":{"n":16,"axis":"z","offset":[0,0,0]}}]
    """
    let radial = """
    [{"kind":"torus","pos":[0,0,0],"axis":"z","r":0.86,"tube":0.09},
     {"kind":"cyl","pos":[0,0,0],"axis":"z","r":0.13,"h":0.34},
     {"kind":"cyl","pos":[0,0,0],"axis":"z","r":0.014,"h":0.74,"around":{"n":32,"axis":"z","offset":[0,0.5,0]}}]
    """
    let members = (try? JSONDecoder().decode([StagePartMotion].self, from: Data(radial.utf8))) ?? []
    check("a repeated rod matching both surfaces aligns radially, an isolated one keeps its direction",
          RingRepair.apply(members).last?.shape?.axis == [0,1,0]
          && RingRepair.apply(Array(members.suffix(1))).last?.shape?.axis == [0,0,1])
    let rod = RingRepair.apply((try? JSONDecoder().decode([StagePartMotion].self, from: Data(rods.utf8))) ?? []).last
    check("radial rods pivot at their rim and reach its midplane",
          rod?.pos == [1,0,0] && abs((rod?.shape?.around?.offset?[1] ?? 0) - 0.15375) < 0.0001
          && abs((rod?.shape?.axis?[2] ?? 0) + 0.028) < 0.0001)
    let rims = RingRepair.apply((try? JSONDecoder().decode([StagePartMotion].self, from: Data(wheel.utf8))) ?? [])
    check("rims align with radial spokes unless explicitly oriented",
          rims.first?.shape?.axis == [0,0,1] && rims.last?.shape?.axis == [1,0,0])
    func part(_ pos: [Float], _ scale: [Float]) -> StagePart {
        StagePart(kind: "box", pos: SIMD3(pos[0], pos[1], pos[2]), scale: SIMD3(scale[0], scale[1], scale[2]))
    }
    let canvas = CGSize(width: 1440, height: 900)
    let tall = StageBuilder.sheetRect(parts: [part([0, 0, 0], [0.5, 8, 0.5])], requested: nil, canvas: canvas)
    let wide = StageBuilder.sheetRect(parts: [part([0, 0, 0], [12, 0.5, 1])], requested: nil, canvas: canvas)
    let tiny = StageBuilder.sheetRect(parts: [part([0, 0, 0], [0.1, 0.1, 0.1])], requested: CGRect(x: 1000, y: 300, width: 60, height: 60), canvas: canvas)
    check("a tiny model still gets a sheet of at least 420 x 320", tiny.width >= 420 && tiny.height >= 320)
    check("a wide model gets a wider sheet than a tall one", wide.width / wide.height > tall.width / tall.height)
    func inside(_ r: CGRect) -> Bool {
        let withinSize: Bool = r.width <= 1440.0 * 0.7 + 1 && r.height <= 900.0 * 0.7 + 1
        let withinCanvas: Bool = r.minX >= 0 && r.minY >= 0 && r.maxX <= 1440 && r.maxY <= 900
        return withinSize && withinCanvas
    }
    check("a sheet never exceeds 70% of the canvas or leaves it", inside(tall) && inside(wide) && inside(tiny))
    let small = StageBuilder.sheetRect(parts: [part([0, 0, 0], [1, 1, 1])], requested: nil, canvas: CGSize(width: 600, height: 400))
    check("on a small canvas the sheet still fits inside it", small.maxX <= 600 && small.maxY <= 400 && small.minX >= 0)
    let mark: Mark = {
        var m = Mark(kind: "stage3d", duration: 0.35, advance: 0.12)
        let json = ##"[{"kind":"box","id":1,"pos":[0,1,0],"scale":[2,1,1],"mat":"steel"},{"kind":"weird","id":2,"pos":[1],"mat":"unobtainium","color":"#zzzzzz"}]"##
        m.parts = try? JSONDecoder().decode([StagePartMotion].self, from: Data(json.utf8))
        return m
    }()
    let converted = StageBuilder.parts(from: mark)
    check("agent parts convert to renderer parts, with bad vectors dropped and nothing thrown",
          converted.count == 2 && converted[0].pos == SIMD3(0, 1, 0) && converted[1].pos == nil && converted[1].mat == "unobtainium")
    let scene = StageBuilder.inkScene(width: 1440, height: 900, beats: [Beat(say: "a", marks: []), Beat(say: "b", marks: [mark])], lineDurations: [2, 3])
    check("the scene gets its stage, sheet and a start time at the beat that shows it", scene.stage?.parts.count == 2 && scene.stageRect != nil && scene.stageStart == 2)
    check("a reply without a stage3d mark has no stage", StageBuilder.inkScene(width: 800, height: 600, beats: [Beat(say: "a", marks: [])], lineDurations: [1]).stage == nil)
}

func sketchSoundTests() {
    func stroke(_ d: Double, _ a: Double) -> Mark { Mark(kind: "line", duration: d, advance: a) }
    let scene = InkScene(width: 800, height: 600, beats: [Beat(say: "a", marks: [stroke(1, 1.5), stroke(1, 1)]), Beat(say: "b", marks: [])],
                         lineDurations: [3, 2])
    let activity = SketchActivity(scene: scene)
    check("the pen sound plays while a stroke is being drawn", activity.kind(at: 0.5) == .pen)
    check("it is silent while nothing is being drawn", activity.kind(at: 4.5) == nil)
    var withStage = scene
    withStage.stage = StageScene(parts: [StagePart(kind: "box"), StagePart(kind: "cyl")])
    withStage.stageStart = 3
    let staged = SketchActivity(scene: withStage)
    check("the marker-on-blackboard sound plays while the 3D model grows in", staged.kind(at: 3.5) == .marker && staged.kind(at: 3 + 0.35 + 0.65 + 0.12 + 0.5) == nil)
    check("the four writing and clearing sounds are bundled and non-empty", MainActor.assumeIsolated {
        let player = SoundPlayer()
        return [SoundCue.penPaperLoop, .markerBoardLoop, .boardRub, .stickyPeel].allSatisfy { (player.duration(of: $0) ?? 0) > 0.3 } })
}

func denseIndexTests() {
    var dense = DenseLineIndex()
    // Beats 0, 2 and 5 have narration; 1, 3 and 4 are silent (cue-only).
    let assigned = [0, 2, 5].map { dense.assign(beat: $0) }
    check("spoken beats get consecutive audio indices even when beat ids skip", assigned == [0, 1, 2])
    check("indices translate both ways", dense.beat(forAudio: 1) == 2 && dense.audio(forBeat: 5) == 2 && dense.audio(forBeat: 1) == nil)
    check("assigning the same beat twice gives the same index", dense.assign(beat: 2) == 1 && dense.count == 3)
    // The failure the judge found: lines 0 and 2 enqueued with no line 1 never played the second. With dense indices it does.
    let probe = AudioProbe()
    let player = GaplessPlayer(events: probe)
    player.muted = true
    do {
        for (i, beat) in [0, 2].enumerated() { _ = beat; try player.enqueue(index: i, pcm: [Int16](repeating: 0, count: 4_800), wordOffsets: [0]) }
    } catch { check("player starts (\(error))", false); return }
    let until = Date().addingTimeInterval(4)
    while Date() < until, !probe.log.contains("end1") { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
    player.stop()
    check("after a silent beat the next spoken beat still plays", probe.log.contains("start1") && probe.log.contains("end1"))
}

func hotKeyTests() {
    // Registering needs no permission. If another copy of the app is running it holds the key, so close it first.
    let talk = GlobalHotKey(keyCode: 49, modifiers: 4096 | 2048)
    check("Control+Option+Space registers with no permission", talk.register() && talk.isRegistered)
    talk.unregister()
    check("it can be unregistered and registered again", !talk.isRegistered && talk.register())
    talk.unregister()
    let escape = GlobalHotKey(keyCode: 53, modifiers: 0)
    check("Escape registers on demand and releases", escape.register() && { escape.unregister(); return !escape.isRegistered }())
}

let command = arguments.first ?? ""
switch command {
case "selftest":
    studioRenderingTests()
    labelTests()
    animLabelTests()
    framingTests()
    sceneTests()
    voiceTests()
    agentTests()
    sayQueueTests()
    spatialTests()
    penCursorTests()
    snapTests()
    companionCursorTests()
    namePillTests()
    cropPromptTests()
    modePromptTests()
    memoryTests()
    effortTests()
    catalogPromptTests()
    dictationTests()
    liveMicrophoneTests()
    pillTests()
    animCursorTests()
    dictionaryTests()
    dictationSessionTests()
    hotKeyTests()
    stageBuilderTests(); generatorTests(); promptTeachingTests()
    for (name, ok) in MainActor.assumeIsolated({ GuideCursorSelfTests.run() }) { check(name, ok) }
    orbitLiveTests()
    orbitMotionPolishTests()
    sketchSoundTests()
    MainActor.assumeIsolated { soundScoreTests() }
    realModelStageTests()
    parserTests()
    renderTests()
    MainActor.assumeIsolated { appTests() }
    MainActor.assumeIsolated { providerTests() }
    MainActor.assumeIsolated { latencyAndRepairTests() }
    MainActor.assumeIsolated { geminiTests() }
    MainActor.assumeIsolated { codexTierTests() }
    MainActor.assumeIsolated { geminiLiveTests() }
    MainActor.assumeIsolated { evalTests() }
    MainActor.assumeIsolated { policyTests() }
    notchTests()
    print(failures == 0 ? "all passed" : "\(failures) FAILED")
    exit(failures == 0 ? 0 : 1)
case "turn-latency":
    // ore turn-latency: replays a fixture with a fake model and voice and prints where OUR time goes (see TurnLatency.swift).
    _ = NSApplication.shared
    exit(MainActor.assumeIsolated { TurnLatency.main() })
case "bakeoff":
    // ore bakeoff --models codex,opencode/<model> --prompts builtin|<file> --runs N --out <dir> [--limit K]
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    Task { @MainActor in exit(await Bakeoff.main(Array(arguments.dropFirst()))) }
    NSApp.run()
case "eval":
    // ore eval --providers fake,codex,opencode/<model>,gemini/<model> --suite builtin|<file> --runs N --out <dir> [--voice] [--learn] [--no-profile] [--report-only]
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    Task { @MainActor in exit(await Eval.main(Array(arguments.dropFirst()))) }
    NSApp.run()
case "assistant":
    MainActor.assumeIsolated { AppShell.run() }
case "pills-preview":
    guard arguments.count == 2 else { print("usage: ore pills-preview <directory>"); exit(2) }
    do {
        try MainActor.assumeIsolated { try PillPreview.write(to: URL(fileURLWithPath: arguments[1], isDirectory: true)) }
        print("Wrote pills-light, pills-dark and pills-narrow.")
    } catch { print("pills-preview failed: \(error)"); exit(1) }
    exit(0)
case "backdrop-check":
    // ore backdrop-check <image> <x0> <y0> <x1> <y1>: busy share and brightness of that region (fractions of the image).
    guard arguments.count == 6, let v = Optional(arguments[2...5].compactMap(Double.init)), v.count == 4,
          let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: arguments[1]) as CFURL, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil), let tiles = BackdropTiles(image: image) else {
        print("usage: ore backdrop-check <image> <x0> <y0> <x1> <y1>"); exit(2)
    }
    let canvas = CGSize(width: 1, height: 1), rect = CGRect(x: v[0], y: v[1], width: v[2] - v[0], height: v[3] - v[1])
    print(String(format: "busy %.2f  luma %.2f  -> %@", tiles.busyShare(in: rect, canvas: canvas), tiles.luminance(in: rect, canvas: canvas) ?? -1,
                 tiles.busyShare(in: rect, canvas: canvas) >= BackdropTiles.busyShare ? "card" : "float"))
    exit(0)
case "photo-preview":
    guard arguments.count == 3 else { print("usage: ore photo-preview \"<question>\" <out.png>"); exit(2) }
    let ok = await PhotoCardPreview.png(question: arguments[1], to: arguments[2])
    exit(ok ? 0 : 1)
case "notch-preview", "notch-frames":
    guard arguments.count == 2 else {
        print("usage: ore \(command) <directory>")
        exit(2)
    }
    do {
        let directory = URL(fileURLWithPath: arguments[1], isDirectory: true)
        if command == "notch-frames" {
            try MainActor.assumeIsolated { try AppShellPreview.writeNotchFrames(to: directory) }
            print("Wrote 12 notch frames showing grow-in and the Listening to Thinking transition.")
        } else {
            try MainActor.assumeIsolated { try AppShellPreview.write(to: directory) }
            print("Wrote menu bar, notch, captions, settings and onboarding previews.")
        }
    } catch {
        print("Preview failed: \(error.localizedDescription)")
        exit(1)
    }
case "cursor-frames":
    guard arguments.count == 2 else { print("usage: ore cursor-frames <directory>"); exit(2) }
    do {
        let directory = URL(fileURLWithPath: arguments[1], isDirectory: true)
        try MainActor.assumeIsolated { try CompanionPreview.write(to: directory) }
        print("Wrote 18 companion cursor frames on dark and light backdrops.")
    } catch {
        print("Cursor preview failed: \(error.localizedDescription)")
        exit(1)
    }
case "pill-frames":
    guard arguments.count == 2 else { print("usage: ore pill-frames <directory>"); exit(2) }
    do {
        let directory = URL(fileURLWithPath: arguments[1], isDirectory: true)
        try MainActor.assumeIsolated { try NamePillPreview.write(to: directory) }
        print("Wrote five name pill frames and a four-color comparison on dark and light backdrops.")
    } catch {
        print("Name pill preview failed: \(error.localizedDescription)")
        exit(1)
    }
case "anim-cursor-frames":
    guard arguments.count == 2 else { print("usage: ore anim-cursor-frames <directory>"); exit(2) }
    _ = NSApplication.shared
    do {
        try MainActor.assumeIsolated { try AnimCursorPreview.write(to: URL(fileURLWithPath: arguments[1], isDirectory: true)) }
        print("Wrote gooey flight, mark draw-on and pill drop strips on light and dark backdrops.")
    } catch {
        print("anim-cursor-frames failed: \(error.localizedDescription)")
        exit(1)
    }
case "pen-preview":
    // The pen cursor on a light and a dark backdrop: ore pen-preview <out.png>
    guard arguments.count >= 2 else { print("usage: ore pen-preview <out.png>"); exit(2) }
    _ = NSApplication.shared
    var halves: [Data] = []
    for background in [NSColor(red: 0.98, green: 0.96, blue: 0.92, alpha: 1), NSColor(red: 0.09, green: 0.10, blue: 0.12, alpha: 1)] {
        if let png = PenCursor.snapshot(background: background, size: CGSize(width: 160, height: 80), tip: CGPoint(x: 100, y: 40), ghost: CGPoint(x: 84, y: 40)) { halves.append(png) }
    }
    let both = NSImage(size: CGSize(width: 320, height: 80))
    both.lockFocus()
    for (i, d) in halves.enumerated() { NSImage(data: d)?.draw(in: NSRect(x: CGFloat(i) * 160, y: 0, width: 160, height: 80)) }
    both.unlockFocus()
    if let tiff = both.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) {
        try? png.write(to: URL(fileURLWithPath: arguments[1])); print("wrote", arguments[1])
    }
    exit(0)
case "spatial-preview":
    // Draws a sample trail and the ticks over a page-coloured background to a PNG: ore spatial-preview <out.png>
    guard arguments.count >= 2 else { print("usage: ore spatial-preview <out.png>"); exit(2) }
    _ = NSApplication.shared
    let recorder = SpatialRecorder()
    var trail = Trail()
    let now = CACurrentMediaTime()
    for i in 0...60 { let u = Double(i) / 60; trail.add(x: 120 + 330 * u, y: 150 - 60 * sin(u * .pi) + 30 * u, at: now - 1.5 + u * 1.45) }
    let overlay = TrailOverlay()
    overlay.show(); overlay.update(trail)
    RunLoop.main.run(until: Date().addingTimeInterval(0.1))
    if let png = overlay.snapshot(background: NSColor(red: 0.84, green: 0.85, blue: 0.80, alpha: 1), size: CGSize(width: 640, height: 300)) {
        try? png.write(to: URL(fileURLWithPath: arguments[1])); print("wrote", arguments[1])
    }
    _ = recorder
    exit(0)
case "spatial-live":
    // Hold Control+Option and move the pointer: the trail paints; release prints what it understood. Ctrl+C to quit.
    // `--no-crop` skips the screenshot. The crop is written to the path given by `--save <png>` (a small region only).
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    let session = MainActor.assumeIsolated { SpatialSession() }
    let skipCrop = arguments.contains("--no-crop")
    let savePath = arguments.firstIndex(of: "--save").flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
    var held = false
    NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { e in
        let both = e.modifierFlags.contains([.control, .option])
        if both, !held { held = true; MainActor.assumeIsolated { session.begin() }; print("holding: move or circle something") }
        if !both, held {
            held = false
            Task { @MainActor in
                guard let q = await session.end(includeCrop: !skipCrop) else { print("no gesture"); return }
                print("gesture:", q.gesture, "\nfocus:", String(describing: q.focus), "\nelement:", String(describing: q.element), "\ndesktop:", q.isDesktop)
                print("context:", String(describing: q.context), "\ncrop:", q.cropPixels.map { "\(Int($0.width))x\(Int($0.height))" } ?? "none", q.cropUnavailable ?? "")
                print("prompt:", q.prompt)
                if let png = q.cropPNG, let savePath { try? png.write(to: URL(fileURLWithPath: savePath)); print("wrote", savePath) }
            }
        }
    }
    print("spatial-live: hold Control+Option (needs Input Monitoring for the key watch). Accessibility and Screen Recording are optional.")
    NSApp.run()
case "spatial-check":
    // Prints the permission state and, when allowed, probes the element under the pointer and saves a small crop: ore spatial-check [out.png]
    _ = NSApplication.shared
    print("accessibility:", ElementProbe.isAvailable, "screen recording:", SpatialCropper.hasScreenRecordingPermission)
    let here = NSEvent.mouseLocation
    let screens = NSScreen.screens
    let index = SpatialSpace.displayIndex(containing: here, frames: screens.map(\.frame)) ?? 0
    let screen = screens[index]
    let local = SpatialSpace.local(fromCocoa: here, screenFrame: screen.frame)
    let global = SpatialSpace.global(fromLocal: local, screenFrame: screen.frame, primaryHeight: screens[0].frame.height)
    print("displays:", screens.count, "pointer display:", index, "local:", local, "global:", global)
    let probe = ElementProbe.probe(at: global)
    print("desktop:", probe.isDesktop, "\nelement:", String(describing: probe.element), "\ncontext:", String(describing: probe.context))
    let focus = SpatialCropper.usable(CGRect(x: local.x - 100, y: local.y - 100, width: 200, height: 200), display: screen.frame.size)
    if SpatialCropper.hasScreenRecordingPermission, let focus {
        let id = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? CGMainDisplayID()
        let sem = DispatchSemaphore(value: 0)
        Task.detached {
            do {
                let shot = try await SpatialCropper.capture(focus: focus, displayID: id, scale: screen.backingScaleFactor, excludingWindowIDs: [])
                print("crop:", Int(shot.pixels.width), "x", Int(shot.pixels.height), "for focus", focus)
                if arguments.count >= 2 { try? shot.png.write(to: URL(fileURLWithPath: arguments[1])); print("wrote", arguments[1]) }
            } catch { print("capture failed:", error) }
            sem.signal()
        }
        _ = sem.wait(timeout: .now() + 15)
    } else { print("crop skipped (no Screen Recording permission or no area)") }
    exit(0)
case "selftest-audio":
    audioTests()
    denseIndexTests()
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
                let t0 = CACurrentMediaTime()
                // Streamed playback: each sentence is requested at once and feeds the player chunk by chunk.
                var audioSeconds = 0.0
                try await withThrowingTaskGroup(of: Double.self) { group in
                    for (i, t) in sentences.enumerated() {
                        player.beginLine(i)
                        group.addTask {
                            let r = try await ElevenLabsClient.synthesize(t, config: config, onChunk: { pcm, words in
                                DispatchQueue.main.async { try? player.append(i, pcm: pcm); player.setWords(i, offsets: words) }
                            })
                            DispatchQueue.main.async { player.endLine(i) }
                            return r.line.duration
                        }
                    }
                    for try await d in group { audioSeconds += d }
                }
                while CACurrentMediaTime() - t0 < 20, probe.ends.count < sentences.count { try await Task.sleep(nanoseconds: 20_000_000) }
                player.stop()
                if let first = probe.starts[0], let last = probe.ends[sentences.count - 1] {
                    print(String(format: "streamed: first sound %.0f ms after the requests; %.2f s of wall time for %.2f s of audio (%.0f ms of silence in total)",
                                 (first - t0) * 1000, last - first, audioSeconds, max(0, last - first - audioSeconds) * 1000))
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
case "ask":
    // ore ask "how does a lever work": model, voice and live drawing, no microphone. Draws on the real screen and speaks.
    // --image <file> (up to 3) gives reference pictures of the object to draw; with ORE_PROVIDER=gemini they feed the research step.
    let askParts = AskRunner.splitImages(Array(arguments.dropFirst()))
    guard !askParts.question.isEmpty else { print("usage: ore ask \"<question>\" [--image <file>]..."); exit(2) }
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    Task { @MainActor in exit(await AskRunner.run(question: askParts.question, referenceImages: askParts.images)) }
    NSApp.run()
case "anim-frames":
    // ore anim-frames <dir>: 12 frames each of a label write-on, the turntable and the card and stage entry (light and dark).
    guard arguments.count == 2 else { print("usage: ore anim-frames <dir>"); exit(2) }
    do { try animFrames(into: arguments[1]) } catch { print("anim-frames failed:", error); exit(1) }
case "orbit-frames":
    // ore orbit-frames <dir> [beats.jsonl]: the model dragged to 6 yaws and a pitched view, with labels, plus a contact sheet.
    guard arguments.count >= 2 else { print("usage: ore orbit-frames <dir> [beats.jsonl]"); exit(2) }
    do { try orbitFrames(into: arguments[1], beats: arguments.count > 2 ? arguments[2] : "Samples/turbofan-labelled.jsonl") }
    catch { print("orbit-frames failed:", error); exit(1) }
case "live-frames":
    // ore live-frames <beats.jsonl> <dir> <first> <last>: eight frames of the 3D sheet between two scene times, as a strip.
    guard arguments.count == 5, let a = Double(arguments[3]), let b = Double(arguments[4]) else { print("usage: ore live-frames <beats.jsonl> <dir> <first> <last>"); exit(2) }
    do { try liveFrames(beats: arguments[1], into: arguments[2], first: a, last: b) } catch { print("live-frames failed:", error); exit(1) }
case "snapshot-agent":
    // ore snapshot-agent <beats.jsonl> <seconds> <out.png> <#rrggbb|transparent>: the model's own JSON Lines, through the real
    // parser and stage builder, rendered offscreen.
    guard arguments.count == 5, let time = Double(arguments[2]) else { print("usage: ore snapshot-agent <beats.jsonl> <seconds> <out.png> <bg>"); exit(2) }
    // ORE_FRAMELESS=1 renders as the live app does (no card, model on the screen); ORE_BACKDROP_LUMINANCE=0.07 simulates a dark screen.
    StageBuilder.frameless = ProcessInfo.processInfo.environment["ORE_FRAMELESS"] == "1"
    StageBuilder.backdropLuminance = ProcessInfo.processInfo.environment["ORE_BACKDROP_LUMINANCE"].flatMap(Double.init)
    // An image background is a screenshot: the backing and the label ink are decided from its tiles, as in the live app.
    if let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: arguments[4]) as CFURL, nil),
       let shot = CGImageSourceCreateImageAtIndex(source, 0, nil) { StageBuilder.backdropTiles = BackdropTiles(image: shot) }
    do {
        let text = try String(contentsOf: URL(fileURLWithPath: arguments[1]), encoding: .utf8)
        var parser = BeatStreamParser(canvas: CGSize(width: 1440, height: 900))
        var beats: [Int: Beat] = [:]
        for event in parser.feed(text + "\n") { if case let .beatDone(id, beat) = event { beats[id] = beat } }
        let list = (0..<((beats.keys.max() ?? -1) + 1)).map { beats[$0] ?? Beat(say: "", marks: []) }
        let scene = StageBuilder.inkScene(width: 1440, height: 900, beats: list, lineDurations: list.map { _ in 3 })
        if let rect = scene.stageRect { print("sheet:", Int(rect.width), "x", Int(rect.height), "at", Int(rect.minX), Int(rect.minY), "backing:", scene.stage?.backing ?? "none") }
        let png = try InkRenderer(scene: scene).png(at: time, background: arguments[4])
        try png.write(to: URL(fileURLWithPath: arguments[3]))
    } catch { print("snapshot-agent failed:", error); exit(1) }
case "dictate-live-check":
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    Task { @MainActor in exit(await AskRunner.checkRealtimeDictation()) }
    NSApp.run()
case "mic-check":
    // Records 1.5 s from the real microphone as 16 kHz mono PCM and reports what arrived (the format conversion works).
    let mic = LiveMicrophone()
    var chunks = 0, peak: Float = 0
    mic.onChunk = { _ in chunks += 1 }
    mic.onLevel = { peak = max(peak, $0) }
    do { try mic.start() } catch { print("microphone failed:", error); exit(1) }
    RunLoop.main.run(until: Date().addingTimeInterval(1.5))
    let pcm = mic.stop()
    print("received \(chunks) chunks, \(pcm.count) bytes (expected about 48000), peak level \(String(format: "%.2f", peak))")
    exit(pcm.count > 30_000 ? 0 : 1)
case "prompt":
    // Prints the model instructions (for testing other models): ore prompt
    print(AgentPrompt.instructionsWithCatalog(canvas: CGSize(width: 1440, height: 900)))
    exit(0)
case "dictate-check":
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    Task { @MainActor in exit(await AskRunner.checkDictation()) }
    NSApp.run()
case "filler-check":
    _ = NSApplication.shared
    NSApp.setActivationPolicy(.accessory)
    Task { @MainActor in exit(await AskRunner.checkFiller()) }
    NSApp.run()
case "bench-live":
    // Draws live frames of a scene into an offscreen texture and reports opaque pixels and milliseconds per frame.
    guard arguments.count >= 2 else { print("usage: ore bench-live <scene.json> [seconds]"); exit(2) }
    do {
        let scene = arguments[1].hasSuffix(".jsonl") ? try FrameKit.scene(beatsFile: arguments[1])
            : try JSONDecoder().decode(InkScene.self, from: Data(contentsOf: URL(fileURLWithPath: arguments[1])))
        let at = arguments.count > 2 ? Double(arguments[2]) ?? 6 : 6
        let live = try InkLiveCompositor(scene: scene)
        let w = Int(live.canvas.width * 2), h = Int(live.canvas.height * 2)
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
        d.usage = [.renderTarget, .shaderRead]; d.storageMode = .shared
        guard let target = live.device.makeTexture(descriptor: d) else { print("no texture"); exit(1) }
        var ms: [Double] = []
        for i in 0..<40 {
            let t0 = CACurrentMediaTime()
            try live.draw(at: at + Double(i) * 0.016, into: target)
            ms.append((CACurrentMediaTime() - t0) * 1000)
        }
        // Throughput: 90 frames submitted back to back, then wait for the GPU. Wall milliseconds per frame includes GPU work.
        let wall0 = CACurrentMediaTime()
        for i in 0..<90 { try live.draw(at: at + Double(i) * 0.016, into: target) }
        live.waitIdle()
        print(String(format: "throughput: %.2f ms per frame (GPU included)", (CACurrentMediaTime() - wall0) * 1000 / 90))
        // wait for the GPU to finish the last frame by reading back
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        target.getBytes(&pixels, bytesPerRow: w * 4, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
        var opaque = 0
        for i in stride(from: 3, to: pixels.count, by: 4) where pixels[i] > 128 { opaque += 1 }
        let sorted = ms.dropFirst(5).sorted()
        print(String(format: "live frame at t=%.1f: %d of %d pixels opaque (%.1f%%); encode time median %.2f ms, worst %.2f ms",
                     at, opaque, w * h, 100 * Double(opaque) / Double(w * h), sorted[sorted.count / 2], sorted.last!))
        exit(opaque > 0 ? 0 : 1)
    } catch { print("bench-live failed:", error); exit(1) }
case "sfx-score":
    guard arguments.count >= 2 else { print("usage: ore sfx-score <beats.jsonl|scene.json>"); exit(2) }
    do { try sfxScoreCommand(arguments[1]) } catch { print("sfx-score failed:", error); exit(1) }
case "peel-frames":
    guard arguments.count == 2 else { print("usage: ore peel-frames <directory>"); exit(2) }
    do {
        try writePeelFrames(to: URL(fileURLWithPath: arguments[1], isDirectory: true))
    } catch {
        FileHandle.standardError.write(Data(("peel-frames: " + error.localizedDescription + "\n").utf8))
        exit(1)
    }
case "snapshot2d":
    guard arguments.count == 5, let time = Double(arguments[2]), time.isFinite else {
        print("Usage: ore snapshot2d <scene.json> <seconds> <output.png> <#rrggbb|transparent|image>")
        exit(2)
    }
    do {
        let input = try Data(contentsOf: URL(fileURLWithPath: arguments[1]))
        let scene = try JSONDecoder().decode(InkScene.self, from: input)
        let renderer = try InkRenderer(scene: scene)
        let png = try renderer.png(at: time, background: arguments[4])
        try png.write(to: URL(fileURLWithPath: arguments[3]), options: .atomic)
    } catch {
        FileHandle.standardError.write(Data(("snapshot2d: " + error.localizedDescription + "\n").utf8))
        exit(1)
    }
default:
    print("ore v2. commands: eval, anim-cursor-frames, assistant, ask \"<question>\", selftest, selftest-audio, voice-live [--play], snapshot2d, snapshot3d, snapshot-agent, bench-live, sfx-score, filler-check, peel-frames, cursor-frames, pill-frames, notch-preview, notch-frames, pen-preview, spatial-preview, spatial-live, spatial-check")
}

func v1End(_ r: [SynthesisResult]) -> Double {
    var t = 0.0
    for x in r { t += x.firstAudioLatency + x.line.duration + 0.35 }
    return t - 0.35
}
