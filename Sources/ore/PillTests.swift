import CoreGraphics
import Foundation
import OREScene
import OREAgent
import OREApp

func pillTests() {
    let canvas = CGSize(width: 1440, height: 900)
    func beat(_ marks: String) -> Beat? {
        var parser = BeatStreamParser(canvas: canvas)
        var result: Beat?
        for event in parser.feed("{\"say\":\"Done.\",\"marks\":[\(marks)]}\n") { if case let .beatDone(_, b) = event { result = b } }
        return result
    }
    let four = (1...4).map { "{\"do\":\"suggest\",\"text\":\"Idea \($0)\"}" }.joined(separator: ",")
    check("suggest: at most four per beat", beat(four)?.marks.filter { $0.kind == "suggest" }.count == 4)
    let long = String(repeating: "word ", count: 20)
    let tip = beat("{\"do\":\"suggest\",\"text\":\"  \(long)  \"}")?.marks.first
    check("suggest: capped at 40 characters and trimmed", (tip?.text?.count ?? 99) <= 40 && tip?.text == tip?.text?.trimmingCharacters(in: .whitespaces))
    check("suggest: trims surrounding space", beat("{\"do\":\"suggest\",\"text\":\"  Quiz me  \"}")?.marks.first?.text == "Quiz me")
    check("suggest: empty or missing text is ignored", beat("{\"do\":\"suggest\",\"text\":\"   \"},{\"do\":\"suggest\"}")?.marks.isEmpty == true)
    let mixed = beat("{\"do\":\"line\",\"pts\":[[10,10],[100,100]]},{\"do\":\"suggest\",\"text\":\"Show more\"}") ?? Beat(say: "", marks: [])
    let split = NextSteps.split(mixed)
    check("suggest: split keeps ink marks and passes suggestions out", split.drawn.marks.map(\.kind) == ["line"] && split.suggestions == ["Show more"])
    check("suggest: merged caps at four and drops duplicates",
          NextSteps.merged(["A b"], ["a B", "C d", "E f", "G h", "I j"]) == ["A b", "C d", "E f", "G h"])
    let flat = (0..<8).map { i in StagePartMotion(kind: "box", name: "p\(i)") }
    var moving = flat; moving[7].spin = [0, 1, 0]
    let ordered = BuildOrderRepair.apply(moving, beatsAfterStage: 4)
    check("build order: parts with no steps get big-to-small steps and the moving part comes last",
          ordered.first?.step == nil && (ordered[7].step ?? 0) == 3 && ordered.compactMap(\.step).max() == 3
          && ordered.compactMap(\.step).contains(1) && BuildOrderRepair.apply(flat, beatsAfterStage: 0) == flat)
    func stageBeat(_ names: [String]) -> Beat {
        var m = Mark(kind: "stage3d", text: nil, duration: 0, advance: 0)
        m.parts = names.map { StagePartMotion(kind: "box", name: $0) }
        return Beat(say: "x", marks: [m])
    }
    let merged = StageMergeRepair.apply([stageBeat(["a"]), stageBeat(["b", "a"]), stageBeat(["c"])])
    let mergedParts = merged[0].marks.first?.parts ?? []
    check("stage merge: later stage marks fold into the first with steps by beat and no duplicates",
          mergedParts.map { $0.name ?? "" } == ["a", "b", "c"] && mergedParts.map { $0.step ?? 0 } == [0, 1, 2]
          && !merged.dropFirst().contains { $0.marks.contains { $0.kind == "stage3d" } })
    check("suggest: a fallback always offers three next steps", NextSteps.fallback(for: "how do gears work").count == 3)
    let prompt = AgentPrompt.instructions(canvas: CGSize(width: 800, height: 600))
    check("the prompt asks every answer to end with suggest marks",
          prompt.contains("\"do\":\"suggest\"") && prompt.contains("EVERY answer") && prompt.contains("3 to 4"))
    for (name, ok) in MainActor.assumeIsolated({ PillPreview.test() }) { check(name, ok) }

    // The tapped-pill path skips the microphone and transcription; the voice path still transcribes.
    final class Box: @unchecked Sendable { var transcribed = 0; var voice = ""; var text = "" }
    let box = Box()
    let semaphore = DispatchSemaphore(value: 0)
    Task.detached {
        box.voice = (try? await QuestionSource.voice(Data([1, 2])).resolve { _ in box.transcribed += 1; return "what is this" }) ?? ""
        box.text = (try? await QuestionSource<Data>.text("  Quiz me on the engine ").resolve { _ in box.transcribed += 100; return "wrong" }) ?? ""
        semaphore.signal()
    }
    semaphore.wait()
    check("ask: the voice path still transcribes the recording", box.voice == "what is this")
    check("ask: a pill question skips transcription and is trimmed", box.text == "Quiz me on the engine" && box.transcribed == 1)
}
