import Foundation
import OREScene
import OREVoice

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

let command = CommandLine.arguments.dropFirst().first ?? ""
switch command {
case "selftest":
    sceneTests()
    voiceTests()
    print(failures == 0 ? "all passed" : "\(failures) FAILED")
    exit(failures == 0 ? 0 : 1)
default:
    print("ore v2. commands: selftest")
}
