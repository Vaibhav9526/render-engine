import AppKit
import Foundation
import OREAgent
import ORERender
import OREScene

/// Real-shaped bad model output: labels that name parts that are not drawn, or that point at the wrong one, and renders that arrive
/// blank (no narration, an empty card, a label without text, a mark with nowhere to go, a reply cut off mid-stream).
@MainActor
func latencyAndRepairTests() {
    labelRepairTests()
    blankRenderTests()
    turnLatencyTests()
}

private let canvas = CGSize(width: 1440, height: 900)

private func beats(_ jsonl: String, finish: Bool = true) -> [Beat] {
    var parser = BeatStreamParser(canvas: canvas)
    var out: [Int: Beat] = [:]
    var events = parser.feed(jsonl + "\n")
    if finish { events += parser.finish() }
    for case let .beatDone(id, beat) in events { out[id] = beat }
    return (0..<((out.keys.max() ?? -1) + 1)).map { out[$0] ?? Beat(say: "", marks: []) }
}

private func scene(_ jsonl: String, finish: Bool = true) -> InkScene {
    let list = beats(jsonl, finish: finish)
    return StageBuilder.inkScene(width: 1440, height: 900, beats: list, lineDurations: list.map { _ in 3 })
}

private func labels(_ scene: InkScene) -> [Mark] { scene.beats.flatMap(\.marks).filter { $0.kind == "label3d" } }

private let engineParts = ##"[{"kind":"cyl","name":"piston","pos":[0,1,0],"r":0.5,"h":0.5},{"kind":"cyl","name":"crankshaft","pos":[0,-1,0],"axis":"z","r":0.14,"h":1.8},{"kind":"cyl","name":"rod","from":[0,1,0],"to":[0.2,-0.8,0],"r":0.08},{"kind":"cyl","name":"intake_valve","pos":[-0.3,2,0],"r":0.1,"h":0.4},{"kind":"cyl","name":"exhaust_valve","pos":[0.3,2,0],"r":0.1,"h":0.4},{"kind":"sphere","name":"sparkPlug","pos":[0,2.5,0],"r":0.1},{"kind":"gear","name":"flywheel","pos":[0,-1,0.8],"axis":"z","teeth":24,"r":0.9,"w":0.2}]"##

private func engine(_ label: String..., say: String = "Here is the engine.", prefix: String = "") -> String {
    let stage = ##"{"say":"\##(say)","marks":[{"do":"card","style":"window","rect":[300,90,840,620],"text":"engine"},{"do":"stage3d","stageID":"s1","rect":[320,130,800,540],"parts":\##(engineParts)}]}"##
    let labelBeat = ##"{"say":"Look at the parts.","marks":[\##(label.joined(separator: ","))]}"##
    return prefix + stage + "\n" + labelBeat
}

private func label(_ part: String?, _ text: String?, stage: String? = "s1") -> String {
    var fields = ##""do":"label3d""##
    if let stage { fields += ##","stageID":"\##(stage)""## }
    if let part { fields += part.allSatisfy(\.isNumber) ? ##","partID":\##(part)"## : ##","partID":"\##(part)""## }
    if let text { fields += ##","text":"\##(text)""## }
    return "{" + fields + "}"
}

/// The name of the part a label points at (1-based `partID` in the built scene).
private func target(_ scene: InkScene, _ index: Int = 0) -> String? {
    guard let id = labels(scene)[safe: index]?.partID, let mark = scene.beats.flatMap(\.marks).first(where: { $0.kind == "card" || $0.kind == "stage3d" }) else { return nil }
    _ = mark
    let names = ["piston", "crankshaft", "rod", "intake_valve", "exhaust_valve", "sparkplug", "flywheel"]
    return names[safe: id - 1]
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

@MainActor
private func labelRepairTests() {
    // 1. A part that does not exist is dropped, with the reason in the log.
    var built = InkScene(width: 1, height: 1, beats: [])
    var log = ORELog.capture { built = scene(engine(label("flux capacitor", "Flux capacitor"), label("rod", "Connecting rod"))) }
    check("a label for a part that is not in the stage is dropped, the real one stays", labels(built).count == 1 && target(built) == "rod")
    check("the drop is logged with the word the model used", log.contains { $0.contains("dropped label") && $0.contains("flux capacitor") })

    // 2. Plural, singular, spacing and misspellings find the part.
    built = scene(engine(label("valves", "Valve"), label("spark plug", "Spark plug"), label("crankshft", "Crankshaft"), label("Pistons", "Piston")))
    check("a plural, a spaced name and a typo each find their part",
          labels(built).count == 4 && [target(built, 0) == "intake_valve" || target(built, 0) == "exhaust_valve", target(built, 1) == "sparkplug",
                                       target(built, 2) == "crankshaft", target(built, 3) == "piston"].allSatisfy { $0 })
    // 3. Two parts fit the word: the label's own text decides.
    built = scene(engine(label("valve", "Exhaust valve"), label("valve", "Intake valve")))
    check("'valve' with the text 'Exhaust valve' points at the exhaust valve, 'Intake valve' at the intake valve",
          target(built, 0) == "exhaust_valve" && target(built, 1) == "intake_valve")
    // 4. A number the model gave to a part it also named.
    built = scene(engine(label("3", "Connecting rod"), label("9", "Nothing")))
    check("a label numbered 3 points at the third part, and part 9 of 7 is dropped", labels(built).count == 1 && target(built) == "rod")
    // 5. The words say one thing and the reference another.
    built = scene(engine(label("piston", "Crankshaft"), label("rod", "Combustion")))
    check("a label whose text names another part follows its text; a text naming no part keeps its reference",
          target(built, 0) == "crankshaft" && target(built, 1) == "rod")
    // 6. Duplicate parts and duplicate labels.
    built = scene(engine(label("rod", "Rod"), label("rod", "Rod")))
    check("the same label twice is drawn once", labels(built).count == 1)
    let twins = ##"{"say":"Two wheels.","marks":[{"do":"stage3d","stageID":"s1","parts":[{"kind":"cyl","name":"wheel","pos":[-1,0,0],"r":0.4,"h":0.2},{"kind":"cyl","name":"wheel","pos":[1,0,0],"r":0.4,"h":0.2}]},{"do":"label3d","stageID":"s1","partID":"wheel","text":"Wheel"}]}"##
    built = scene(twins)
    check("a name two parts share resolves to the first of them, not to nothing", labels(built).first?.partID == 1)
    // 7. A label before its part: held until the stage exists, then resolved.
    let early = beats(label("rod", "Rod").replacingOccurrences(of: "{", with: ##"{"say":"Look.","marks":[{"## ) + "]}")
    let noStage = StageBuilder.inkScene(width: 1440, height: 900, beats: early, lineDurations: early.map { _ in 3 })
    check("with no stage yet, a label is held back, never drawn at nothing", labels(noStage).isEmpty && noStage.stage == nil)
    built = scene(##"{"say":"Look at the rod.","marks":[\##(label("rod", "Rod"))]}"## + "\n" + engine(label("piston", "Piston")))
    check("a label that arrives before its stage is resolved once the stage is there", labels(built).count == 2 && target(built, 0) == "rod")
    // 8. A label for another stage id.
    built = scene(engine(label("rod", "Rod", stage: "s9")))
    check("a label naming a stage that does not exist is dropped", labels(built).isEmpty)
    // 9. No text: written from the part; no text and no part: not decoded.
    log = ORELog.capture { built = scene(engine(label("rod", nil))) }
    check("a label with no text gets the part's name as its text", labels(built).first?.text == "Rod")
    check("a label with neither text nor part is rejected by the validator",
          beats(##"{"say":"x.","marks":[{"do":"label3d","stageID":"s1"}]}"##).first?.marks.isEmpty == true)
    // 10. Narration naming a part no label covers.
    let spoken = engine(label("rod", "Rod"), say: "A piston and a crankshaft.", prefix: "")
    log = ORELog.capture { built = scene(spoken.replacingOccurrences(of: "Look at the parts.", with: "The piston pushes the crankshaft and the rod.")) }
    check("narration that names parts without labels is logged", log.contains { $0.contains("piston") && $0.contains("no label") })
    let listed = beats(spoken.replacingOccurrences(of: "Look at the parts.", with: "The piston pushes the crankshaft and the rod."))
    let full = StageBuilder.resolvedFull(from: listed[0].marks.first { $0.kind == "stage3d" }!)
    let filled = LabelResolver.repair(beats: listed, identities: full.identities, stageID: "s1", hasStage: true, addNamedFromNarration: true)
    check("with supplementing on, the beat gets labels for the parts it names", filled[1].marks.filter { $0.kind == "label3d" }.count == 3)
    // 11. Every part name the prompt advertises for an assembly resolves in the built stage.
    var unresolved: [String] = []
    for entry in AssemblyCatalog.all {
        var m = Mark(kind: "stage3d", duration: 0.3, advance: 0.1)
        m.assembly = entry.name
        let identities = StageBuilder.resolvedFull(from: m).identities
        for name in entry.partNames {
            if case .drop = LabelResolver.resolve(ref: name, number: nil, text: name, identities: identities) { unresolved.append("\(entry.name).\(name)") }
        }
    }
    check("every part name listed in the prompt's assembly catalogue resolves to a part of that assembly (\(unresolved.prefix(3)))", unresolved.isEmpty)

    // 12. A label for a part still growing in waits for it; one for a hidden part fades (existing renderer behaviour, pinned).
    check("a label never starts before its part has grown in", StageEntry.labelStart(requested: 0, stageOrigin: 1, partID: 5) >= 1 + StageEntry.partGrown(index: 4))

    // 13. The leader ends on the part: a ring seen face-on has an empty centre.
    do {
        func ringScene(marker: Bool) throws -> InkScene {
            let shape = try JSONDecoder().decode(StageShape.self, from: Data(##"{"r":1.4,"tube":0.12}"##.utf8))
            var parts = [StagePart(kind: "torus", pos: .zero, rot: SIMD3(90, 0, 0), shape: shape),
                         StagePart(kind: "box", pos: SIMD3(-2.2, 0, 0), scale: SIMD3(0.1, 0.1, 0.1)),
                         StagePart(kind: "box", pos: SIMD3(2.2, 0, 0), scale: SIMD3(0.1, 0.1, 0.1))]
            // A speck exactly at the ring's centre shows where the centre is on the screen (same camera, same sheet).
            if marker { parts.append(StagePart(kind: "box", pos: .zero, scale: SIMD3(0.02, 0.02, 0.02))) }
            var mark = Mark(kind: "label3d", text: "Ring", duration: 0.2, advance: 0.1)
            mark.partID = marker ? 4 : 1
            return InkScene(width: 800, height: 500, beats: [Beat(say: "", marks: [mark])], stage: StageScene(orbit: 0, parts: parts))
        }
        let ring = try InkRenderer(scene: try ringScene(marker: false)), centre = try InkRenderer(scene: try ringScene(marker: true))
        let a = ring.labelDebug(at: 6).first, b = centre.labelDebug(at: 6).first
        let moved = a.flatMap { x in b.map { hypot(x.anchor.x - $0.anchor.x, x.anchor.y - $0.anchor.y) } } ?? 0
        check("a label on a ring ends on the ring's surface, not in its empty centre (moved \(Int(moved)) pt from the centre)", moved > 12 && a?.occluded == false)
    } catch {
        check("ring anchor fixture: \(error)", false)
    }
}

@MainActor
private func blankRenderTests() {
    let say = "Here is the engine."
    // 1. A 3D model with no narration waits for a sentence.
    let silent = ##"{"say":"","marks":[{"do":"card","style":"window","rect":[300,90,840,620],"text":"engine"},{"do":"stage3d","stageID":"s1","parts":\##(engineParts)}]}"##
    var built = scene(silent.replacingOccurrences(of: ##""say":"""##, with: ##""say":"[POINT:none]""##))
    check("a 3D model with no narration and no later beat is not drawn at all", built.stage == nil && built.beats.flatMap(\.marks).isEmpty)
    built = scene(silent.replacingOccurrences(of: ##""say":"""##, with: ##""say":"[POINT:none]""##) + "\n" + ##"{"say":"Now it speaks.","marks":[]}"##)
    check("it is held until a beat with a sentence, and then the stage starts there (beat 1, not 0)",
          built.stage != nil && built.stageStart == 3 && built.beats[0].marks.isEmpty && built.beats[1].marks.contains { $0.kind == "stage3d" })
    // 2. A card with nothing in it.
    built = scene(##"{"say":"Look at this.","marks":[{"do":"card","style":"window","rect":[100,100,400,300],"text":"empty"}]}"##)
    check("a window card with nothing on it and no stage is dropped", built.beats.flatMap(\.marks).isEmpty)
    built = scene(##"{"say":"Look.","marks":[{"do":"card","style":"window","rect":[100,100,400,300],"text":"note"},{"do":"text","at":[140,160],"text":"hello"}]}"##)
    check("a card with something drawn on it stays", built.beats.flatMap(\.marks).contains { $0.kind == "card" })
    built = scene(##"{"say":"Summary.","marks":[{"do":"card","rect":[100,100,400,300],"text":"Summary"}]}"##)
    check("a titled heading card stays", built.beats.flatMap(\.marks).contains { $0.kind == "card" })
    // 3. A stream cut off in the middle of the stage: the card must not stay behind alone.
    let whole = ##"{"say":"Here is the engine.","marks":[{"do":"card","style":"window","rect":[300,90,840,620],"text":"engine"},{"do":"stage3d","stageID":"s1","parts":\##(engineParts)}]}"##
    let cut = String(whole.prefix(whole.count - 260))
    let truncated = scene(cut, finish: true)
    check("a reply truncated inside the stage keeps its sentence but no blank card, no stage and no labels",
          beats(cut).count == 1 && beats(cut)[0].say == say && truncated.stage == nil && truncated.beats.flatMap(\.marks).isEmpty)
    let cutLabel = String(whole.prefix(whole.count - 1)) + "\n" + ##"{"say":"Parts.","marks":[{"do":"label3d","stageID":"s1","partID":"ro"##
    let afterCut = scene(cutLabel)
    check("a label whose JSON was cut off is never drawn, and the complete stage before it is", labels(afterCut).isEmpty && afterCut.stage != nil)
    // 4. A mark with nowhere to go.
    func decode(_ json: String) -> Mark? { beats(##"{"say":"x.","marks":[\##(json)]}"##).first?.marks.first }
    check("a text mark far off the canvas is dropped", decode(##"{"do":"text","at":[9000,40],"text":"lost"}"##) == nil)
    check("a text mark a little past the edge is clamped onto it", decode(##"{"do":"text","at":[1500,40],"text":"edge"}"##)?.at == CGPoint(x: 1440, y: 40))
    check("a card with a zero-size or off-canvas rect is dropped", decode(##"{"do":"card","rect":[10,10,0,200]}"##) == nil && decode(##"{"do":"card","rect":[3000,10,200,200]}"##) == nil)
    check("a line with all its points in one place is dropped", decode(##"{"do":"line","pts":[[50,50],[50,50]]}"##) == nil)
    check("a ring with radius 0 uses the default size instead of vanishing", decode(##"{"do":"ring","at":[100,100],"r":0}"##)?.radius == nil)
    check("a text mark with no text and a label with nothing to say are dropped",
          decode(##"{"do":"text","at":[10,10],"text":"  "}"##) == nil && decode(##"{"do":"label3d","text":""}"##) == nil)
}
