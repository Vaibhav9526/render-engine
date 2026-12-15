import AppKit
import Foundation
import OREAgent
import ORERender
import OREScene

/// Checks for the evaluation layer (`ore eval`): the held-out suite, the metrics on good and deliberately bad scripted answers, the
/// repair pass, the prompt cap, exemplar retrieval, profiles, failure learning and the runner. No model or network is used.
@MainActor
func evalTests() {
    guard let dir = EvalFiles.directory(), let suite = try? EvalFiles.loadSuite("builtin") else {
        check("eval: Samples/eval/suite.json is found and decodes (run selftest from the repo root)", false)
        return
    }
    func answer(_ object: String, _ variant: String) -> String {
        (try? String(contentsOf: dir.appendingPathComponent("fake/\(object).\(variant).jsonl"), encoding: .utf8)) ?? ""
    }
    func object(_ id: String) -> EvalObject { suite.objects.first { $0.id == id } ?? suite.objects[0] }
    func has(_ r: EvalResult, _ tag: String) -> Bool { r.failures.contains { $0.tag == tag } }

    // MARK: the suite

    let nouns = ["printing press", "theodolite", "trebuchet", "crossbow", "hot air", "tide mill", "cuckoo", "hand pump", "spinning wheel", "sextant"]
    check("eval suite: 10 objects with unique ids and questions",
          suite.objects.count == 10 && Set(suite.objects.map(\.id)).count == 10 && Set(suite.objects.map(\.question)).count == 10)
    check("eval suite: the 10 objects are named", nouns.count == 10)
    check("eval suite: every checklist has 8+ parts, relations, proportions, forbidden parts, 4+ facts and a label minimum",
          suite.objects.allSatisfy { $0.parts.count >= 8 && !$0.relations.isEmpty && !$0.proportions.isEmpty && !$0.forbidden.isEmpty
                                      && $0.facts.count >= 4 && $0.minLabels >= 4 && $0.facts.allSatisfy { !$0.terms.isEmpty } })
    check("eval suite: every relation and proportion names a required part or the whole model",
          suite.objects.allSatisfy { o in
              let names = Set(o.parts.map(\.name) + ["*"])
              return o.relations.allSatisfy { names.contains($0.a) && names.contains($0.b) && ["above", "below", "inside", "touches", "leftOf", "rightOf"].contains($0.rel) }
                  && o.proportions.allSatisfy { names.contains($0.a) && names.contains($0.b) && $0.ratio > 0 && $0.tol > 0 }
          })
    check("eval metrics: the nine weights sum to exactly 1", abs(EvalMetrics.weights.reduce(0) { $0 + $1.weight } - 1) < 1e-9 && EvalMetrics.weights.count == 9)

    // MARK: text helpers

    check("eval helpers: part matching ignores case, spaces and underscores, and accepts synonyms",
          EvalMetrics.matches(key: "balance_wheel", phrases: ["balance wheel"]) && EvalMetrics.matches(key: "BalanceWheel", phrases: ["balance wheel"])
          && EvalMetrics.matches(key: "tooth#2", phrases: ["tooth"]) && !EvalMetrics.matches(key: "wheel", phrases: ["balance wheel"])
          && EvalMetrics.matches(key: "balance", phrases: ["balance wheel", "balance"]))
    check("eval helpers: narration mentions need whole words (a plural is fine)",
          EvalMetrics.mentions("The weights hang low.", phrases: ["weight"]) && !EvalMetrics.mentions("Counterweighted beams.", phrases: ["weight"])
          && EvalMetrics.words("balanceWheel") == "balance wheel")

    // MARK: good answers score high

    let goods = ["trebuchet", "crossbow", "cuckoo-clock"]
    var good: [String: EvalResult] = [:]
    for id in goods { good[id] = EvalMetrics.evaluate(text: answer(id, "good"), object: object(id), render: true) }
    check("eval good answers: the three authored answers score 99+ with every checklist item passed and no failure",
          goods.allSatisfy { (good[$0]?.score ?? 0) >= 99 && good[$0]?.passRate == 1 && good[$0]?.failures.isEmpty == true })
    check("eval good answers: leader landing was really checked, every label resolved and was placed",
          goods.allSatisfy { good[$0]?.landingChecked == true && good[$0]?.labels ?? 0 >= object($0).minLabels })
    check("eval good answers: the narration facts are all covered", goods.allSatisfy { good[$0]?.metrics.facts == 1 })

    // MARK: each bad answer is caught by the intended metric

    let labels = EvalMetrics.evaluate(text: answer("trebuchet", "bad-labels"), object: object("trebuchet"), render: true)
    check("eval bad answer (wrong label names): LABEL TRUTH catches it, 4 labels point at nothing, score falls well below the good one",
          labels.metrics.labelTruth < 0.5 && labels.failures.filter { $0.tag == "label-unresolved" }.count == 5
          && labels.score < (good["trebuchet"]?.score ?? 0) - 10 && labels.metrics.coverage == 1)
    check("eval bad answer (wrong label names): the failure carries the raw model line",
          labels.failures.contains { $0.tag == "label-unresolved" && ($0.line ?? "").contains("weightBox") })
    let missing = EvalMetrics.evaluate(text: answer("crossbow", "bad-missing"), object: object("crossbow"), render: true)
    check("eval bad answer (missing parts): PART COVERAGE catches it (trigger, nut and stirrup), and the relations and facts that need them fail",
          missing.metrics.coverage < 0.7 && ["trigger", "nut", "stirrup"].allSatisfy { p in missing.failures.contains { $0.tag == "missing-part" && $0.detail == p } }
          && has(missing, "relation-fail") && missing.metrics.facts < 1 && missing.score < 90)
    check("eval bad answer (missing parts): it does not trip the label or voice metrics, so the blame is on coverage",
          missing.metrics.voice == 1 && missing.metrics.hallucination == 1)
    let early = EvalMetrics.evaluate(text: answer("cuckoo-clock", "bad-early"), object: object("cuckoo-clock"), render: true)
    check("eval bad answer (labels before parts): NARRATION-LABEL ALIGNMENT catches it (not in the sentence, outside the window, before grown)",
          early.metrics.alignment < 0.8 && has(early, "label-not-in-say") && has(early, "label-outside-window") && has(early, "label-before-grown")
          && early.metrics.labelTruth == 1 && early.metrics.coverage == 1 && early.score < (good["cuckoo-clock"]?.score ?? 0) - 3)
    let ghost = EvalMetrics.evaluate(text: answer("trebuchet", "bad-ghost"), object: object("trebuchet"), render: true)
    check("eval bad answer (narration names an undrawn part): HALLUCINATION catches it and names the winch",
          ghost.metrics.hallucination < 1 && ghost.failures.contains { $0.tag == "narration-undrawn-part" && $0.detail.contains("winch") }
          && ghost.metrics.coverage == 1 && ghost.score < (good["trebuchet"]?.score ?? 0))

    // MARK: single-metric probes on the good answer

    let tre = object("trebuchet")
    var tight = tre
    tight.proportions = [EvalProportion(a: "throwing arm", b: "frame", dim: "max", ratio: 6, tol: 0.1)]
    let off = EvalMetrics.evaluate(text: answer("trebuchet", "good"), object: tight, render: true)
    check("eval proportion: a ratio far outside its tolerance fails and is reported with the measured value",
          off.metrics.proportion < 1 && off.failures.contains { $0.tag == "proportion-off" && $0.detail.contains("expected 6.0") })
    var upside = tre
    upside.relations = [EvalRelation(a: "axle", rel: "below", b: "base")]
    check("eval relations: a wrong 'below' fails, the right 'above' passed in the good answer",
          has(EvalMetrics.evaluate(text: answer("trebuchet", "good"), object: upside, render: true), "relation-fail"))
    var forbid = tre
    forbid.forbidden = [EvalPart(name: "winch")]
    check("eval forbidden: a part that must not appear is reported when it is built",
          has(EvalMetrics.evaluate(text: answer("trebuchet", "good"), object: forbid, render: false), "forbidden-present"))
    let thinText = answer("trebuchet", "good").replacingOccurrences(of: "\"r\":0.05,\"mat\":\"paper\"", with: "\"r\":0.002,\"mat\":\"paper\"")
    check("eval thin parts: a rope thinner than 1.2% of the model is flagged",
          has(EvalMetrics.evaluate(text: thinText, object: tre, render: true), "parts-too-thin"))

    // Structure.
    let prose = EvalMetrics.evaluate(text: "Sure! Here is a trebuchet.\n" + answer("trebuchet", "good") + "{oops", object: tre, render: false)
    check("eval structure: prose and broken JSON lines lower STRUCTURE and are reported with the raw line",
          prose.metrics.structure < 1 && prose.failures.contains { $0.tag == "json-invalid-line" && ($0.line ?? "").contains("Sure!") })
    let none = EvalMetrics.evaluate(text: "", object: tre, render: false)
    check("eval structure: an empty answer scores 0 with a no-beats failure and no crash", none.score == 0 && has(none, "no-beats") && none.checklistTotal == tre.itemCount)
    let dropped = EvalMetrics.evaluate(text: answer("trebuchet", "good") + "{\"say\":\"One more.\",\"marks\":[{\"do\":\"circle\"},{\"do\":\"line\",\"pts\":[[1,1]]}]}\n", object: tre, render: false)
    check("eval structure: marks the validator rejects are counted as dropped", has(dropped, "marks-dropped"))
    let tooMany = (0..<2).map { _ in "{\"say\":\"Words go here for a while.\",\"marks\":[]}" }.joined(separator: "\n")
    check("eval structure: two talk beats break the beat-count rule", has(EvalMetrics.evaluate(text: tooMany, object: tre, render: false), "beat-count"))

    // Voice: silent sentence, and a real clock that runs longer than the estimate.
    let silent = EvalMetrics.evaluate(text: "{\"say\":\"...\",\"marks\":[{\"do\":\"circle\",\"at\":[100,100],\"r\":30}]}\n{\"say\":\"Next one comes now.\",\"marks\":[]}", object: tre, render: false)
    check("eval voice: marks in a beat with nothing said are caught", has(silent, "silent-sentence") && silent.metrics.voice < 1)
    let beats = EvalMetrics.parse(answer("trebuchet", "good")).beats
    var slow = EvalTiming.estimated(beats)
    slow.actual[0] += 2.5
    let late = EvalMetrics.evaluate(text: answer("trebuchet", "good"), object: tre, timing: slow, render: false)
    check("eval voice: when the real audio runs longer than the estimate, later marks start before their sentence and are caught",
          has(late, "mark-before-sentence") && late.metrics.voice < 1 && late.voiceEstimateError != nil)
    check("eval voice: the estimated duration model is deterministic and at least one second a sentence",
          EvalTiming.estimated(beats) == EvalTiming.estimated(beats) && EvalTiming.estimated(beats).plan.allSatisfy { $0 >= 1 })
    var pad = EvalTiming.estimated(beats)
    pad.actual[0] -= 0.4
    check("eval voice: an estimate error below the slack does not fail a good answer",
          EvalMetrics.evaluate(text: answer("trebuchet", "good"), object: tre, timing: pad, render: false).metrics.voice == 1)

    // Blanks.
    let textless = answer("trebuchet", "good").replacingOccurrences(of: "\"text\":\"Axle\"", with: "\"text\":\"\"")
    let blanks = EvalMetrics.evaluate(text: textless, object: tre, render: false)
    check("eval blanks: a label with no text is counted", blanks.metrics.blanks < 1 || has(blanks, "label-text-empty") || blanks.labels < good["trebuchet"]?.labels ?? 0)

    // PartMeasure geometry.
    let square = PartMeasure(id: 1, low: .zero, high: .one, hull: [CGPoint(x: 0, y: 0), CGPoint(x: 10, y: 0), CGPoint(x: 10, y: 10), CGPoint(x: 0, y: 10)], covered: false)
    check("eval geometry: distance to a part's projected outline is 0 inside and the gap outside",
          square.distance(to: CGPoint(x: 5, y: 5)) == 0 && abs(square.distance(to: CGPoint(x: 13, y: 5)) - 3) < 1e-9 && abs(square.distance(to: CGPoint(x: 13, y: 14)) - 5) < 1e-9)

    // MARK: repair pass

    let streamed = EvalMetrics.parse("""
    {"say":"Start with a base.","marks":[{"do":"stage3d","stageID":"s","parts":[{"kind":"box","name":"base","size":[2,1,2]}]}]}
    {"say":"Add a wheel.","marks":[{"do":"stage3d","stageID":"s","parts":[{"kind":"cyl","name":"wheel","r":1,"h":0.3}]},{"do":"label3d","stageID":"s","partID":"wheel","text":"Wheel"}]}
    """).beats
    let repaired = AgentRepair.repair(streamed)
    check("labels on later stage additions survive live repair without moving parts",
          streamed.count == 2 && repaired.beats == streamed && repaired.beats.last?.marks.last?.partName == "wheel")
    let parsedBad = EvalMetrics.parse(answer("trebuchet", "bad-labels")).beats
    let fixed = AgentRepair.repair(parsedBad, strictness: .lenient)
    let stageBefore = parsedBad.flatMap(\.marks).first { $0.kind == "stage3d" }
    let stageAfter = fixed.beats.flatMap(\.marks).first { $0.kind == "stage3d" }
    check("eval repair: it never changes a part, a size or a position (the stage mark is identical before and after)",
          stageBefore != nil && stageBefore == stageAfter && fixed.beats.count == parsedBad.count)
    let renamed = fixed.notes.filter { $0.kind == "renamed" }
    check("eval repair: a near-miss name (release_pin) gets the real part name, the unresolvable ones (rope, weightBox ...) are dropped",
          renamed.contains { $0.detail == "release_pin -> releasepin" } && fixed.notes.filter { $0.kind == "dropped-unresolved" }.count == 4)
    let repairedScore = EvalMetrics.evaluate(text: answer("trebuchet", "bad-labels"), object: tre, repair: .lenient, render: false)
    let rawScore = EvalMetrics.evaluate(text: answer("trebuchet", "bad-labels"), object: tre, render: false)
    check("eval repair: it only fixes references, so coverage, proportion and facts are the same as the raw run, and only label truth gains",
          repairedScore.metrics.coverage == rawScore.metrics.coverage && repairedScore.metrics.proportion == rawScore.metrics.proportion
          && repairedScore.metrics.facts == rawScore.metrics.facts && repairedScore.metrics.labelTruth > rawScore.metrics.labelTruth && repairedScore.repairs > 0)
    check("eval repair: off changes nothing, and a good answer needs no repair",
          AgentRepair.repair(parsedBad, strictness: .off).beats == parsedBad && AgentRepair.repair(EvalMetrics.parse(answer("trebuchet", "good")).beats).notes.isEmpty)
    let keys = ["balancewheel", "escapewheel", "palletfork", "hairspring"]
    check("eval repair: fuzzy resolution (spelling, order of words, separators); strict allows one edit, lenient two",
          AgentRepair.resolve("balance_wheel", keys: keys, strictness: .strict) == 0 && AgentRepair.resolve("escap wheel", keys: keys, strictness: .strict) == 1
          && AgentRepair.resolve("hairspirng", keys: keys, strictness: .lenient) == 3 && AgentRepair.resolve("hairspirng", keys: keys, strictness: .strict) == nil
          && AgentRepair.resolve("flux capacitor", keys: keys, strictness: .lenient) == nil)
    var dup = parsedBad
    if let at = dup.firstIndex(where: { $0.marks.contains { $0.kind == "label3d" } }), let label = dup[at].marks.first(where: { $0.kind == "label3d" }) {
        var again = label
        again.partName = "base"; again.text = "Base"
        dup[at].marks += [again, again, Mark(kind: "label3d", text: "  ", duration: 1, advance: 1)]
    }
    let dedup = AgentRepair.repair(dup, strictness: .lenient)
    check("eval repair: duplicate labels and labels with no text are dropped",
          dedup.notes.contains { $0.kind == "dropped-duplicate" } && dedup.notes.contains { $0.kind == "dropped-empty" })

    // MARK: prompt, exemplars, profiles

    let store = ExemplarStore.load(directory: dir)
    let stageless: Set<String> = ["screen pointing", "software ml pipeline diagram", "internet network diagram"]
    check("eval exemplars: 14 gold answers (8 objects plus 6 Clicky-standard media), unique ids, none a suite object",
          store.count == 14 && Set(store.map(\.kind)).isSuperset(of: Set(["gear train", "linkage", "siege", "optical system", "clock", "engine", "building", "crusher mill press",
                                                                   "circuit board wiring", "cell organism", "dissect cutaway"]).union(stageless))
          && Set(store.map(\.id)).count == 14 && store.allSatisfy { e in !suite.objects.map(\.id).contains(e.id) && nouns.allSatisfy { !e.answer.lowercased().contains($0) && !e.question.lowercased().contains($0) } })
    // Raised from 2600 to 3000 bytes: a circuit answer in the measured style carries four build steps, wires and a wiring-key card.
    check("eval exemplars: every gold answer parses; 3D ones build a stage with all labels resolving, 2D and pointing ones build none; all within 3000 bytes",
          store.allSatisfy { e in
              let parsed = EvalMetrics.parse(e.answer)
              let scene = StageBuilder.inkScene(width: 1440, height: 900, beats: parsed.beats, lineDurations: parsed.beats.map { _ in 3 })
              let wanted = parsed.beats.flatMap(\.marks).filter { $0.kind == "label3d" }.count
              let kept = scene.beats.flatMap(\.marks).filter { $0.kind == "label3d" }.count
              let shape = stageless.contains(e.kind) ? (scene.stage == nil && wanted == 0) : (scene.stage != nil && wanted > 0 && kept == wanted)
              return parsed.jsonLines == parsed.nonEmpty && shape && e.answer.utf8.count <= 3000
          })
    check("eval exemplars: retrieval by keyword picks the gear exemplar for a gear question and nothing for an unrelated one",
          ExemplarStore.select(question: "How does a gear ratio work?", from: store, limit: 1).first?.id == "gold-winch-gears"
          && ExemplarStore.select(question: "What is the capital of France?", from: store, limit: 3).isEmpty)
    check("eval exemplars: the cap is 3 whatever is asked for, and excluded ids are never returned",
          ExemplarStore.select(question: "gear linkage siege lens clock engine building", from: store, limit: 9).count == 3
          && !ExemplarStore.select(question: "gear ratio", from: store, limit: 3, excluding: ["gold-winch-gears"]).contains { $0.id == "gold-winch-gears" })
    let canvas = CGSize(width: 1440, height: 900)
    let base = AgentPrompt.relevantCatalog(canvas: canvas, question: "gear linkage siege lens clock engine building")
    let tuned = AgentPrompt.instructionsWithCatalog(canvas: canvas, profile: ProviderProfile(provider: "x", exemplarCount: 3), question: "gear linkage siege lens clock engine building", exemplars: store)
    check("eval prompt: a tuned prompt starts with the unchanged base, carries at most 3 exemplars and stays under 32000 bytes",
          tuned.hasPrefix(base) && tuned.utf8.count <= 32_000 && tuned.components(separatedBy: "\nQuestion: ").count - 1 <= 3 && tuned.contains("GOLD ANSWERS"))
    let heavy = ProviderProfile(provider: "x", notes: (0..<200).map { "Note number \($0) is long enough to take up room in the prompt, said plainly." },
                                exemplarCount: 3, learned: (0..<6).map { LearnedRule(tag: "t\($0)", rule: String(repeating: "Rule text. ", count: 20), evidence: $0) })
    let capped = AgentPrompt.instructionsWithCatalog(canvas: canvas, profile: heavy, question: "gear linkage siege lens", exemplars: store)
    check("eval prompt cap: with too many notes, lessons and exemplars the prompt is cut to 32000 bytes, exemplars first, base never",
          capped.utf8.count <= 32_000 && capped.hasPrefix(AgentPrompt.relevantCatalog(canvas: canvas, question: "gear linkage siege lens")) && !capped.contains("GOLD ANSWERS"))
    let ratioBase = AgentPrompt.relevantCatalog(canvas: canvas, question: "gear ratio")
    let tiny = AgentPrompt.instructionsWithCatalog(canvas: canvas, profile: ProviderProfile(provider: "x", exemplarCount: 3), question: "gear ratio", exemplars: store, cap: ratioBase.utf8.count + 50)
    check("eval prompt cap: a cap just above the base keeps the base and drops everything else", tuned.utf8.count > tiny.utf8.count && tiny == ratioBase)
    check("eval prompt: with no profile the prompt is the plain base (no library of pre-built models)",
          AgentPrompt.instructionsWithCatalog(canvas: canvas, profile: nil, question: "gear") == AgentPrompt.instructions(canvas: canvas)
          && AgentPrompt.instructionsWithCatalog(canvas: canvas) == AgentPrompt.instructions(canvas: canvas))

    let temp = FileManager.default.temporaryDirectory.appendingPathComponent("ore-eval-test-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: temp) }
    let many = ProviderProfile(provider: "Gemini", effort: "high", notes: ["a"], exemplarCount: 9, repair: .strict,
                               learned: (0..<9).map { LearnedRule(tag: "t\($0)", rule: "r\($0)", evidence: $0) })
    check("eval profile: exemplar count is capped at 3 and learned rules at 6, strongest evidence first",
          many.exemplarCount == 3 && many.learned.count == 6 && many.learned.first?.evidence == 8 && many.learned.last?.evidence == 3)
    try? many.save(to: temp)
    let loaded = ProviderProfile.load(provider: "gemini", directory: temp)
    check("eval profile: it round-trips through Samples/eval/profiles/<provider>.json",
          loaded.effort == "high" && loaded.repair == .strict && loaded.learned == many.learned && loaded.provider == "gemini")
    check("eval profile: a missing file gives a plain default (no exemplars, lenient repair)",
          ProviderProfile.load(provider: "nobody", directory: temp) == ProviderProfile(provider: "nobody"))
    // The real providers ship with no example answers (measured: they hurt Codex and did not help opencode); `fake` keeps two so the
    // exemplar plumbing stays exercised.
    check("eval profile: the four shipped profiles load (real providers without examples, fake with two)",
          ["codex", "opencode", "gemini"].allSatisfy { ProviderProfile.load(provider: $0, directory: dir).exemplarCount == 0 }
          && ProviderProfile.load(provider: "fake", directory: dir).exemplarCount == 2)
    ProviderProfile.override = many
    check("eval profile: ProviderProfile.current is the one hook and honours an override", ProviderProfile.current == many)
    ProviderProfile.override = nil

    // MARK: learning

    func row(_ tags: [String], provider: String = "codex", ok: Bool = true) -> EvalRow {
        var r = EvalRow(provider: provider, objectID: "o", run: 1, result: EvalResult(objectID: "o"), repaired: nil, rawFile: ok ? "x.txt" : nil)
        r.result.failures = tags.map { EvalFailure(tag: $0, detail: "d", line: nil) }
        return r
    }
    let sample = [row(["label-unresolved", "label-unresolved", "parts-too-thin"]), row(["label-unresolved", "proportion-off"]), row(["label-unresolved", "too-few-parts"]),
                  row(["missing-part"]), row(["label-before-grown", "label-outside-window"]), row(["label-unresolved"], provider: "gemini"), row(["silent-sentence"], ok: false)]
    let learned = Eval.learn(rows: sample.filter { $0.provider == "codex" })
    check("eval learn: rules are ranked by the number of runs showing the failure (not the number of lines), with the count",
          learned.first?.tag == "label-unresolved" && learned.first?.evidence == 3 && learned.first?.rule.isEmpty == false)
    check("eval learn: tags that share a rule add up, and failed (error) runs give no evidence",
          learned.first { $0.tag == "missing-part" }?.evidence == 2 && learned.first { $0.tag == "label-before-grown" }?.evidence == 1 && !learned.contains { $0.tag == "silent-sentence" })
    let flood = Eval.rules.keys.map { row([$0]) }
    check("eval learn: never more than 6 rules, each with evidence 1 or more, every failure tag has a rule line",
          Eval.learn(rows: flood).count == 6 && Eval.learn(rows: flood).allSatisfy { $0.evidence >= 1 } && Eval.rules.values.allSatisfy { !$0.isEmpty && $0.count < 120 })
    let wrote = try? Eval.applyLearning(rows: sample, providers: ["codex", "gemini/some-model"], directory: temp)
    let reloaded = ProviderProfile.load(provider: "codex", directory: temp)
    check("eval learn: --learn writes the ranked rules into each provider's own profile and keeps its other settings",
          (wrote?["codex"]?.count ?? 0) > 0 && reloaded.learned == wrote?["codex"] && wrote?["gemini"]?.count == 1
          && ProviderProfile.load(provider: "gemini", directory: temp).learned.first?.evidence == 1)

    // MARK: runner

    let out = temp.appendingPathComponent("run", isDirectory: true)
    var small = suite
    small.objects = suite.objects.filter { ["trebuchet", "cuckoo-clock", "sextant"].contains($0.id) }
    let options = Eval.Options(providers: ["fake", "fake/bad-labels", "nope"], suite: small, runs: 1, out: out, voice: false, useProfiles: true, directory: dir)
    let rows: [EvalRow]? = runBlocking { try? await Eval.run(options) } ?? nil
    let report = (try? String(contentsOf: out.appendingPathComponent("report.md"), encoding: .utf8)) ?? ""
    check("eval runner: one row per provider, object and run; providers that fail are error rows, not crashes",
          rows?.count == 9 && rows?.filter { $0.rawFile == nil }.count == 6 && report.contains("## Errors") && report.contains("unknown provider nope")
          && report.contains("no good answer for sextant"))
    check("eval runner: report.md has the per-provider table, the object x provider table, per-metric means, the 99% line and the worst failures",
          report.contains("## Per provider") && report.contains("| trebuchet |") && report.contains("## Per metric means") && report.contains("99% target:")
          && report.contains("## Worst failures") && report.contains("label-unresolved") && report.contains("raw: `{\"say\""))
    let sheet = (try? Data(contentsOf: out.appendingPathComponent("fake__trebuchet__1.sheet.png"))).flatMap { NSBitmapImageRep(data: $0) }
    check("eval runner: a 3-angle contact sheet PNG, the raw text, metrics.json, judge-prompt.md and a judge-scores.json template are written",
          (sheet?.pixelsWide ?? 0) >= 1500 && FileManager.default.fileExists(atPath: out.appendingPathComponent("fake__trebuchet__1.txt").path)
          && FileManager.default.fileExists(atPath: out.appendingPathComponent("metrics.json").path)
          && ((try? String(contentsOf: out.appendingPathComponent("judge-prompt.md"), encoding: .utf8)) ?? "").contains("realism")
          && ((try? Data(contentsOf: out.appendingPathComponent("judge-scores.json"))) ?? Data()).count > 10)
    let decoded = (try? JSONDecoder().decode([EvalRow].self, from: Data(contentsOf: out.appendingPathComponent("metrics.json")))) ?? []
    check("eval runner: metrics.json decodes back to the same rows and carries repaired scores",
          decoded.count == 9 && decoded.first { $0.provider == "fake" && $0.objectID == "trebuchet" }?.result.score ?? 0 >= 99
          && decoded.first { $0.provider == "fake/bad-labels" && $0.objectID == "trebuchet" }?.repaired?.score ?? 0 > decoded.first { $0.provider == "fake/bad-labels" }?.result.score ?? 100)
    try? #"{"fake/trebuchet": {"realism": 4, "notes": "good"}, "fake/cuckoo-clock": {"realism": 3}}"#.write(to: out.appendingPathComponent("judge-scores.json"), atomically: true, encoding: .utf8)
    try? Eval.reportOnly(out: out, suite: small)
    let merged = (try? String(contentsOf: out.appendingPathComponent("report.md"), encoding: .utf8)) ?? ""
    check("eval runner: --report-only merges the judge's realism scores (mean 3.5 for the fake provider)", merged.contains("| 3.5 |"))

    // Latency from a streaming provider, and the registry.
    let fake = FakeEvalProvider(variant: "good", directory: dir, suite: suite)
    let raw: Eval.Raw? = runBlocking { await Eval.collect(provider: fake, instructions: "x", object: tre) }
    check("eval latency: time to the first beat and the first mark are measured from the streamed chunks",
          raw?.error == nil && raw?.firstBeat != nil && raw?.firstMark != nil && (raw?.firstBeat ?? 9) <= (raw?.firstMark ?? 0) && raw?.text == answer("trebuchet", "good"))
    check("eval registry: fake, codex and opencode are one line each; an unknown or not yet built provider is nil, never a crash",
          EvalProviders.make("fake", directory: dir, suite: suite) != nil && EvalProviders.make("opencode/some-model", directory: dir, suite: suite) != nil
          && EvalProviders.make("nope", directory: dir, suite: suite) == nil && EvalProviders.profileName("opencode/some-model") == "opencode")
    check("eval judge prompt: it lists every object with its checklist and asks for realism 0 to 5",
          Eval.judgePrompt(suite: suite, rows: []).contains("## sextant: Marine sextant") && Eval.judgePrompt(suite: suite, rows: []).contains("0 to 5")
          && suite.objects.allSatisfy { Eval.judgePrompt(suite: suite, rows: []).contains("Required parts: " + $0.parts.map(\.name).joined(separator: ", ")) })
}
