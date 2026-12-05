import AppKit
import Foundation
import OREAgent
import ORERender
import OREScene

/// A headless replay of one turn with a fake model and fake voice: the delays that belong to services (speech to text, the model's
/// first token, the voice's first chunk) are fixed numbers, so everything measured on top of them is OUR work: building the prompt,
/// parsing the stream, validating and building the scene, and compiling the live drawing. `ore turn-latency` prints the timeline and
/// the stage costs; the selftest asserts them against `TurnTimeline.Budget`.
enum TurnLatency {
    struct Fake {
        var sttDelay = 0.030
        var modelFirstDelta = 0.050
        var chunkBytes = 48
        var chunkGap = 0.0005
        var ttsFirstChunk = 0.040
    }

    struct Report {
        var timeline: TurnTimeline
        /// Our own cost, in seconds, of each step.
        var promptBuild: Double
        var parseTotal: Double
        var sceneBuild: Double
        var inkBuild: Double
        var lines: [String]
    }

    /// A reply that draws a 2D mark in its first beat (the quick path to first ink).
    static let flat = """
    {"say":"The ring marks the volume button.","marks":[{"do":"ring","at":[400,300],"r":30},{"do":"text","at":[440,330],"text":"volume","size":26}]}
    {"say":"Press it to turn the sound up.","marks":[{"do":"arrow","pts":[[440,360],[420,320]]}]}
    {"say":"Hold it to go faster.","marks":[]}
    """

    /// A 3D reply: three spoken beats, the model, then labelled parts.
    static let stage = """
    {"say":"A lever turns a push into a bigger push.","marks":[]}
    {"say":"It rocks on a pivot called the fulcrum.","marks":[]}
    {"say":"Here is a lever you can turn.","marks":[{"do":"card","style":"window","rect":[300,90,840,620],"text":"lever"},{"do":"stage3d","stageID":"s1","rect":[320,130,800,540],"parts":[{"kind":"box","name":"beam","pos":[0,1,0],"scale":[4,0.2,0.5],"mat":"wood"},{"kind":"cone","name":"fulcrum","pos":[0,0.4,0],"scale":[0.8,0.8,0.8],"mat":"steel"},{"kind":"sphere","name":"weight","pos":[-1.8,1.4,0],"scale":[0.5,0.5,0.5],"mat":"iron"},{"kind":"box","name":"base","pos":[0,-0.05,0],"scale":[2.5,0.1,1],"mat":"steel"}]}]}
    {"say":"The weight sits on the long side of the beam.","marks":[{"do":"label3d","stageID":"s1","partID":"weight","text":"Weight"},{"do":"label3d","stageID":"s1","partID":"fulcrum","text":"Fulcrum"}]}
    """

    @MainActor
    static func replay(_ fixture: String, fake: Fake = Fake()) -> Report {
        let clock = TurnClock()
        func pause(_ seconds: Double) { Thread.sleep(forTimeInterval: seconds) }
        let canvas = CGSize(width: 1440, height: 900)
        var lines: [String] = []
        clock.mark(.keyUp)
        pause(fake.sttDelay)
        clock.mark(.sttCommit)

        // What CodexAgent does before the model call: the instructions (cached after the first build).
        var t = ProcessInfo.processInfo.systemUptime
        _ = AgentPrompt.instructionsWithCatalog(canvas: canvas)
        let cold = ProcessInfo.processInfo.systemUptime - t
        t = ProcessInfo.processInfo.systemUptime
        _ = AgentPrompt.instructionsWithCatalog(canvas: canvas)
        let promptBuild = ProcessInfo.processInfo.systemUptime - t
        lines.append(String(format: "prompt: first build %.2f ms, every later turn %.3f ms (%d bytes)", cold * 1000, promptBuild * 1000,
                            AgentPrompt.instructionsWithCatalog(canvas: canvas).utf8.count))
        clock.mark(.modelStart)
        pause(fake.modelFirstDelta)

        var parser = BeatStreamParser(canvas: canvas)
        let queue = SayQueue()
        var beats: [Int: Beat] = [:]
        var lineLengths: [Double] = []
        var parseTotal = 0.0, sceneTotal = 0.0, inkTotal = 0.0
        let startedAt = ProcessInfo.processInfo.systemUptime
        let bytes = Array(fixture.utf8)
        var offset = 0
        while offset < bytes.count {
            let piece = String(decoding: bytes[offset..<min(offset + fake.chunkBytes, bytes.count)], as: UTF8.self)
            offset += fake.chunkBytes
            clock.mark(.firstDelta)
            let before = ProcessInfo.processInfo.systemUptime
            let events = parser.feed(piece)
            parseTotal += ProcessInfo.processInfo.systemUptime - before
            queue.ingest(events, at: before - startedAt)
            for event in events {
                switch event {
                case .sayReady:
                    if clock.snapshot[.firstBeat] == nil {
                        clock.mark(.firstBeat)
                        // The voice's first chunk arrives a fixed time after the sentence is handed over.
                        let delay = fake.ttsFirstChunk
                        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { clock.mark(.firstAudio) }
                    }
                case .beatDone(let id, let beat):
                    beats[id] = beat
                    guard beats.values.contains(where: { !$0.marks.isEmpty }) else { continue }
                    // What LiveInk.rebuild does for each finished beat: validate and build the scene, then the live drawing.
                    let list = (0...(beats.keys.max() ?? 0)).map { beats[$0] ?? Beat(say: "", marks: []) }
                    lineLengths = list.map { _ in 3.0 }
                    let s0 = ProcessInfo.processInfo.systemUptime
                    let scene = StageBuilder.inkScene(width: Int(canvas.width), height: Int(canvas.height), beats: list, lineDurations: lineLengths)
                    let s1 = ProcessInfo.processInfo.systemUptime
                    sceneTotal += s1 - s0
                    if (try? InkLiveCompositor(scene: scene)) != nil {
                        let s2 = ProcessInfo.processInfo.systemUptime
                        inkTotal += s2 - s1
                        lines.append(String(format: "beat %d: scene build %.1f ms, live drawing build %.1f ms (%d marks%@)", id,
                                            (s1 - s0) * 1000, (s2 - s1) * 1000, list.reduce(0) { $0 + $1.marks.count },
                                            scene.stage == nil ? "" : ", 3D stage"))
                    }
                    clock.mark(.firstInk)
                default: break
                }
            }
            pause(fake.chunkGap)
        }
        for event in parser.finish() { if case .beatDone(let id, let beat) = event { beats[id] = beat } }
        RunLoop.main.run(until: Date().addingTimeInterval(fake.ttsFirstChunk + 0.05))
        return Report(timeline: clock.snapshot, promptBuild: promptBuild, parseTotal: parseTotal, sceneBuild: sceneTotal,
                      inkBuild: inkTotal, lines: lines)
    }

    /// `ore turn-latency`: prints the timeline of both fixtures. Exit 1 when a budget is broken.
    @MainActor
    static func main() -> Int32 {
        var failed = false
        for (name, fixture) in [("flat 2D answer", flat), ("3D answer", stage)] {
            let report = replay(fixture)
            print("== \(name) (fake: stt 30 ms, model first token 50 ms, voice first chunk 40 ms)")
            print(report.timeline.summary)
            report.lines.forEach { print("  " + $0) }
            print(String(format: "  parse total %.2f ms, scene builds %.1f ms, live drawing builds %.1f ms",
                         report.parseTotal * 1000, report.sceneBuild * 1000, report.inkBuild * 1000))
            if let gap = report.timeline.gap(from: .firstDelta, to: .firstBeat) {
                print(String(format: "  firstDelta -> firstBeat %.1f ms (budget %.0f)", gap * 1000, TurnTimeline.Budget.firstDeltaToFirstBeat * 1000))
                if gap > TurnTimeline.Budget.firstDeltaToFirstBeat { failed = true }
            }
        }
        return failed ? 1 : 0
    }
}

@MainActor
func turnLatencyTests() {
    let flat = TurnLatency.replay(TurnLatency.flat)
    let t = flat.timeline
    let marks: [TurnTimeline.Mark] = [.keyUp, .sttCommit, .modelStart, .firstDelta, .firstBeat, .firstInk]
    check("the replay records keyUp, sttCommit, modelStart, firstDelta, firstBeat and firstInk in order",
          marks.allSatisfy { t[$0] != nil } && zip(marks, marks.dropFirst()).allSatisfy { (t[$0] ?? 0) <= (t[$1] ?? 0) })
    check("the first sound is recorded (fake voice) after the first beat", (t[.firstAudio] ?? 0) >= (t[.firstBeat] ?? 1))
    check("model start follows the end of speech by our overhead only (< \(Int(TurnTimeline.Budget.keyUpToModelStartOverhead * 1000)) ms beyond the fake STT)",
          ((t[.modelStart] ?? 9) - (t[.sttCommit] ?? 0)) < TurnTimeline.Budget.keyUpToModelStartOverhead)
    check("the 19 KB prompt is built once per canvas: later turns cost under 0.5 ms", flat.promptBuild < 0.0005)
    check("first delta to first beat is within \(Int(TurnTimeline.Budget.firstDeltaToFirstBeat * 1000)) ms of parsing",
          (t.gap(from: .firstDelta, to: .firstBeat) ?? 9) < TurnTimeline.Budget.firstDeltaToFirstBeat)
    // The ink must not wait for anything but our own scene work: the first beat with a mark is drawn within the budget.
    check("first ink follows the first beat by under \(Int(TurnTimeline.Budget.firstBeatToFirstInk * 1000)) ms with the model and voice faked away",
          (t.gap(from: .firstBeat, to: .firstInk) ?? 9) < TurnTimeline.Budget.firstBeatToFirstInk)
    check("the clock keeps only the first time of a mark", { var line = TurnTimeline(); line.mark(.firstInk, at: 1); line.mark(.firstInk, at: 2); return line[.firstInk] == 1 }())
}
