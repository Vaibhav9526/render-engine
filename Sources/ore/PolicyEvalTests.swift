import CoreGraphics
import Foundation
import OREAgent
import OREScene

/// The medium-choice eval (EvalPolicy.swift), the measured backing rule and the info card. No model or network is used.
func policyTests() {
    guard let dir = EvalFiles.directory(), let suite = try? PolicyEval.load(directory: dir) else {
        check("policy eval: Samples/eval/policy.json loads", false); return
    }
    let items = suite.items
    func item(_ id: String) -> PolicyItem { items.first { $0.id == id }! }
    check("policy eval: at least 30 held-out questions with unique ids, every medium and both screens, at least 6 dissect questions",
          items.count >= 30 && Set(items.map(\.id)).count == items.count && Set(items.map(\.expect)) == Set(["talk", "point", "sketch", "render3d", "infocard"])
          && Set(items.map(\.screen)) == ["dark", "light"] && items.filter { $0.dissect == true }.count >= 6
          && items.allSatisfy { PolicyEval.media.contains($0.expect) && ($0.also ?? []).allSatisfy(PolicyEval.media.contains) })

    // Held out: no question's subject appears (as a whole word) in any gold answer or its question.
    let store = ExemplarStore.load(directory: dir)
    func mentions(_ text: String, _ subject: String) -> Bool {
        let pattern = "\\b" + NSRegularExpression.escapedPattern(for: subject.lowercased()) + "\\b"
        return text.lowercased().range(of: pattern, options: .regularExpression) != nil
    }
    let leaks = items.filter { i in store.contains { mentions($0.question + " " + $0.answer, i.subject) || $0.question == i.question } }
    check("policy eval: the questions are held out (no subject appears in a gold exemplar)\(leaks.isEmpty ? "" : ": " + leaks.map(\.id).joined(separator: ","))", leaks.isEmpty)

    func gold(_ id: String) -> String { store.first { $0.id == id }?.answer ?? "" }
    let talk = #"{"say":"Hey there, all good here!","marks":[]}"# + "\n" + #"{"say":"What are we working on?","marks":[]}"#
    let talkScore = PolicyEval.score(talk, item: item("talk-greeting"))
    let drewForTalk = PolicyEval.score(gold("gold-diffusion-diagram"), item: item("talk-greeting"))
    check("policy score: speech only for a greeting scores 100; a drawing for it scores 0 on medium and is tagged",
          talkScore.score == 100 && talkScore.media == ["talk"] && drewForTalk.medium == 0 && drewForTalk.failures.contains("medium-drew-for-talk"))

    let circuit = PolicyEval.score(gold("gold-arduino-motor-driver"), item: item("render-esp32-servo"))
    check("policy score: a 3D circuit with a wiring-key card answers a physical wiring question in full (render3d + info card, 4 labels)",
          circuit.media == ["render3d", "infocard"] && circuit.medium == 1 && circuit.discipline == 1)
    let diagram = PolicyEval.score(gold("gold-diffusion-diagram"), item: item("sketch-attention"))
    let asModel = PolicyEval.score(gold("gold-pump-dissect"), item: item("sketch-attention"))
    check("policy score: a 2D box flow with words inside its boxes is a clean sketch; a 3D model for an abstract idea is penalised",
          diagram.media == ["sketch"] && diagram.score == 100 && asModel.medium == 0 && asModel.failures.contains("medium-3d-for-abstract"))
    let flatBoxes = """
    {"say":"Here is the wiring.","marks":[{"do":"rect","rect":[200,200,180,100]},{"do":"rect","rect":[600,200,180,100]},{"do":"text","at":[200,320],"text":"ESP32","size":24}]}
    """
    let flat = PolicyEval.score(flatBoxes, item: item("render-esp32-servo"))
    check("policy score: empty boxes with labels outside them for a physical question are the sketch-for-physical and empty-box failures",
          flat.failures.contains("medium-sketch-for-physical") && flat.failures.contains("empty-box") && flat.score < 30)
    let pointed = PolicyEval.score(gold("gold-point-crop"), item: item("point-export"))
    check("policy score: [POINT] tags with rings, capsules and tags are the point medium", pointed.media == ["point"] && pointed.score == 100)

    let pump = PolicyEval.score(gold("gold-pump-dissect"), item: item("dissect-microwave"))
    let crusher = PolicyEval.score(gold("gold-gyratory-crusher"), item: item("dissect-fridge"))
    check("policy dissect: the pump and crusher golds pass every dissect check (cutaway, 3+ steps, one beat per step, labels after their part, motion)",
          pump.dissect == 1 && crusher.dissect == 1 && pump.score == 100 && crusher.score == 100)
    let staticModel = """
    {"say":"Here is a microwave.","marks":[{"do":"card","style":"window","rect":[300,90,840,620],"text":"microwave"},{"do":"stage3d","stageID":"s1","parts":[{"kind":"cyl","name":"body","pos":[0,0.5,0],"r":1,"h":1,"mat":"steel"},{"kind":"box","name":"door","pos":[0,0.5,0.72],"size":[1.4,0.8,0.05],"mat":"glass"},{"kind":"cyl","name":"plate","pos":[0,0.1,0],"r":0.5,"h":0.04,"mat":"glass"}]}]}
    {"say":"It has a door, a plate, a body, a magnetron and a fan.","marks":[{"do":"label3d","stageID":"s1","partID":"body","text":"Body"},{"do":"label3d","stageID":"s1","partID":"door","text":"Door"},{"do":"label3d","stageID":"s1","partID":"plate","text":"Plate"},{"do":"label3d","stageID":"s1","partID":"magnetron","text":"Magnetron"},{"do":"label3d","stageID":"s1","partID":"fan","text":"Fan"}]}
    """
    let lazy = PolicyEval.score(staticModel, item: item("dissect-microwave"))
    check("policy dissect: a static model dumped in a card with 5 labels fails cutaway, steps, motion, label cap and card checks",
          (lazy.dissect ?? 1) < 0.5 && ["dissect-no-cutaway", "dissect-few-steps", "dissect-nothing-moves", "labels-over-4", "card-around-3d", "label-unresolved"].allSatisfy(lazy.failures.contains))
    let stray = gold("gold-point-crop").replacingOccurrences(of: #"{"do":"tag","at":[1040,72],"text":"Markup toolbar"}]}"#, with: #"{"do":"tag","at":[1040,72],"text":"Markup toolbar"}]}]}"#)
    check("policy read: a line with stray closing brackets (which the live parser draws fine) is not counted as invalid",
          stray != gold("gold-point-crop") && PolicyEval.read(stray, screen: "dark").badLines == 0 && PolicyEval.read("not json\n" + stray, screen: "dark").badLines == 1)

    let black = [StagePart(kind: "sphere", mat: "black")], silver = [StagePart(kind: "box", mat: "steel")]
    let red = [StagePart(kind: "sphere", mat: "paint:red")]
    check("model tone: transparent unless a plain model would melt into the screen behind it, then a white card",
          ModelTone.backing(parts: black, backdrop: 0.07) == "light" && ModelTone.backing(parts: silver, backdrop: 0.9) == "light"
          && ModelTone.backing(parts: black, backdrop: 0.9) == nil && ModelTone.backing(parts: silver, backdrop: 0.07) == nil
          && ModelTone.backing(parts: silver, backdrop: 0.45) == nil && ModelTone.backing(parts: red, backdrop: 0.07) == nil
          && ModelTone.backing(parts: red, backdrop: 0.9) == nil && ModelTone.backing(parts: silver, backdrop: nil) == nil)

    // A frameless model slides off busy screen areas: text-like stripes over the left 60% push it right; a calm screen keeps it put.
    let busyImage: CGImage? = {
        guard let ctx = CGContext(data: nil, width: 480, height: 300, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(gray: 0.95, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: 480, height: 300))
        ctx.setFillColor(gray: 0.1, alpha: 1)
        for y in stride(from: 0, to: 300, by: 6) { ctx.fill(CGRect(x: 0, y: y, width: 288, height: 2)) }
        return ctx.makeImage()
    }()
    let middle = CGRect(x: 450, y: 153, width: 540, height: 594), wide = CGSize(width: 1440, height: 900)
    let calmSpot = busyImage.flatMap(BackdropTiles.init(image:)).map { StageBuilder.calmest(middle, tiles: $0, canvas: wide) }
    check("placement: a frameless model moves to the calm side of a busy screen and stays put on a calm one",
          (calmSpot?.midX ?? 0) > middle.midX + 100 && StageBuilder.calmest(middle, tiles: BackdropTiles(uniform: 0.9, busy: false), canvas: wide) == middle)

    // Info cards survive the frameless strip (as light window cards) and never host or lose the model.
    let saved = StageBuilder.frameless
    StageBuilder.frameless = true
    let parsed = EvalMetrics.parse(gold("gold-arduino-motor-driver"))
    let scene = StageBuilder.inkScene(width: 1440, height: 900, beats: parsed.beats, lineDurations: parsed.beats.map { _ in 3 })
    StageBuilder.frameless = saved
    let cards = scene.beats.flatMap(\.marks).filter { $0.kind == "card" }
    check("info card: kept in frameless mode as a window card with its title, the model stays frameless and unhosted",
          cards.count == 1 && cards[0].style == "window" && cards[0].text == "Power and control" && scene.stage?.frameless == true && scene.stage?.cardID == nil)

    let results = [lazy, flat, drewForTalk, PolicyEval.score(staticModel, item: item("dissect-brake"))]
    let rules = PolicyEval.learn(results)
    check("policy learn: failures become ranked rules tagged policy:, strongest evidence first",
          !rules.isEmpty && rules.allSatisfy { $0.tag.hasPrefix("policy:") && !$0.rule.isEmpty } && rules.first!.evidence >= rules.last!.evidence
          && rules.contains { $0.tag == "policy:dissect-no-cutaway" && $0.evidence == 2 })
    let old = ProviderProfile(provider: "sarvam", learned: [LearnedRule(tag: "label-unresolved", rule: "old", evidence: 9), LearnedRule(tag: "policy:x", rule: "stale", evidence: 50)])
    let merged = PolicyEval.merge(rules, into: old)
    check("policy learn: merging replaces old policy rules, keeps other rules and caps at 6",
          merged.learned.count <= ProviderProfile.maxLearned && !merged.learned.contains { $0.tag == "policy:x" } && merged.learned.contains { $0.tag == "label-unresolved" })
    let emptyStage = """
    {"say":"Attention weighs every word.","marks":[{"do":"stage3d","stageID":"s1","parts":[]},{"do":"rect","rect":[100,100,200,80]},{"do":"text","at":[120,130],"text":"Query","size":24}]}
    """
    let emptyRead = PolicyEval.score(emptyStage, item: item("sketch-attention"))
    check("empty stage: a stage3d with no parts is not a 3D answer and is penalised; the live parser already drops it",
          emptyRead.media == ["sketch"] && emptyRead.failures.contains("empty-stage")
          && !EvalMetrics.parse(emptyStage).beats.flatMap(\.marks).contains { $0.kind == "stage3d" })
    let box = """
    {"say":"Here is the casing, opened.","marks":[{"do":"stage3d","stageID":"s1","parts":[{"kind":"box","name":"casing","pos":[0,1,0],"size":[2,1,1],"cut":180,"mat":"steel"},{"kind":"cyl","name":"plate","pos":[0,0.6,0],"r":0.4,"h":0.05,"mat":"glass"}]}]}
    """
    let opened = StageBuilder.resolved(from: EvalMetrics.parse(box).beats[0].marks[0])
    let walls = opened.parts.filter { ($0.name ?? "").hasPrefix("casing") }
    check("open box: a box with cut becomes five walls with no front, the back keeps the name, other parts untouched",
          walls.count == 5 && opened.keys.first == "casing" && walls.allSatisfy { ($0.pos?.z ?? 1) <= 0.001 } && opened.keys.contains("plate"))
    let shorthand = #"{"say":"Two squares.","marks":[{"do":"rect":[100,100,80,80],"color":"sky"},{"do":"text","at":[110,130],"text":"a²","size":24}]}"#
    check("shorthand: {\"do\":\"rect\":[..]} is repaired in the live parser and the scorer, so the rect is drawn and the line counts",
          EvalMetrics.parse(shorthand).beats.first?.marks.contains { $0.kind == "rect" } == true && PolicyEval.read(shorthand, screen: "dark").badLines == 0
          && MarkShorthand.repair(#"{"do":"card":[1,2,3,4]}"#) == #"{"do":"card","rect":[1,2,3,4]}"#)
    let early = """
    {"say":"Here is the pump body.","marks":[{"do":"stage3d","stageID":"s1","parts":[{"kind":"cyl","name":"body","pos":[0,0,0],"r":1,"h":1,"mat":"steel"},{"kind":"cyl","name":"rotor","step":2,"pos":[0,0,0],"r":0.5,"h":0.2,"mat":"brass"}]}]}
    {"say":"The body holds everything.","marks":[{"do":"label3d","stageID":"s1","partID":"body","text":"Body"},{"do":"label3d","stageID":"s1","partID":"rotor","text":"Rotor"}]}
    {"say":"The rotor spins inside.","marks":[]}
    """
    let moved = LabelStepRepair.apply(EvalMetrics.parse(early).beats, stageBeat: 0, parts: EvalMetrics.parse(early).beats[0].marks[0].parts ?? [])
    check("label step: a label written before its part's step moves to the beat that brings the part in; others stay",
          moved[1].marks.map(\.text) == ["Body"] && moved[2].marks.map(\.text) == ["Rotor"])
    let casing = """
    {"say":"Open it up.","marks":[{"do":"stage3d","stageID":"s1","parts":[{"kind":"box","name":"shell","pos":[0,1,0],"size":[2,2,2],"mat":"steel"},{"kind":"cyl","name":"core","step":1,"pos":[0,1,0],"r":0.3,"h":0.5,"mat":"brass","loop":[{"type":"spin","axis":"y","period":2}]},{"kind":"cyl","name":"pin","step":2,"pos":[0.5,1,0],"r":0.05,"h":0.5,"mat":"steel"}]}]}
    {"say":"The core turns.","marks":[{"do":"label3d","stageID":"s1","partID":"core","text":"Core"}]}
    {"say":"The pins lock it.","marks":[{"do":"label3d","stageID":"s1","partID":"pin","text":"Pin"}]}
    {"say":"That is the whole lock.","marks":[]}
    """
    check("policy dissect: a closed box the app draws as glass counts as opened", PolicyEval.score(casing, item: item("dissect-padlock")).dissect == 1)
    check("policy prompt: each question is sent with the screen tone and its visible elements as spatial context",
          PolicyEval.prompt(item("point-undo")).contains("dark") && PolicyEval.prompt(item("point-undo")).contains("Undo arrow"))
}
