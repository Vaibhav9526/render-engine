import CoreGraphics
import Foundation
import OREAgent
import OREScene

// `ore eval --policy [--providers sarvam] [--runs N] [--ids a,b] --out <dir> [--learn]`
// The MEDIUM-CHOICE eval: a held-out list of questions (Samples/eval/policy.json), each with the medium the real product would use
// (talk, point, sketch, render3d, infocard), the screen it is asked on (dark or light) and, for "dissect" questions, the step-by-step
// build the owner asked for. Scored from the raw model text only (which mark kinds it wrote, how the stage is built), so it is
// cheap, deterministic and needs no renderer. See docs/evaluation.md, section "Medium choice".

struct PolicyItem: Codable, Equatable {
    var id: String
    var question: String
    /// "dark" or "light": the screen the question is asked on. Decides the expected backing of a 3D model.
    var screen: String
    /// Text the app would know about the screen (visible elements with their positions), sent as spatial context.
    var context: String?
    /// talk | point | sketch | render3d | infocard
    var expect: String
    /// Other media that may appear next to `expect` without penalty (for example an info card after a 3D model).
    var also: [String]?
    /// Ask for the step-by-step cutaway build (dissect mode).
    var dissect: Bool?
    /// The subject word(s) that must never appear in a gold exemplar (the list is held out).
    var subject: String
    /// 1 (or nil): the original 32; 2: the 12 added in the retraining round (kinds that failed before), reported separately.
    var batch: Int?
}

struct PolicySuite: Codable, Equatable {
    var version: Int
    var items: [PolicyItem]
}

/// What one answer did, read from its JSON Lines.
struct PolicyReading: Codable, Equatable {
    var media: [String] = []
    var badLines = 0
    var beats = 0
    var labels = 0
    var unresolvedLabels = 0
    var stageBeat: Int?
    var steps: [Int] = []
    var hasCut = false
    var moving = false
    var cardAroundStage = false
    var emptyBoxes = 0
    var labelsBeforePart = 0
    var beatsAfterStage = 0
    var backing: String?
    var emptyStages = 0
}

struct PolicyResult: Codable, Equatable {
    var id: String
    var run: Int
    var expect: String
    var media: [String]
    var medium: Double
    var discipline: Double
    var dissect: Double?
    var score: Double
    var failures: [String]
    var error: String?
    var rawFile: String?
    /// The item's batch (1 = the original 32, 2 = the 12 added later).
    var batch: Int?
    /// A talk question the model drew for, whose drawing the live app's MediumGuard would drop (the score stays on the raw answer).
    var guardRescues: Bool?
}

enum PolicyEval {
    static let media = ["talk", "point", "sketch", "render3d", "infocard"]
    static let pointKinds: Set<String> = ["ring", "marquee", "capsule", "underline", "tag", "point"]
    static let sketchKinds: Set<String> = ["line", "curve", "arrow", "rect", "box", "circle", "ellipse", "text", "dot", "fill", "highlight",
                                           "path", "card", "chip", "polyline", "polygon", "scribble"]
    static let luminance: [String: Double] = ["dark": 0.07, "light": 0.9]

    // MARK: reading an answer

    static func objects(_ text: String) -> (beats: [[String: Any]], bad: Int) {
        var beats: [[String: Any]] = [], bad = 0
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("```") { if line.hasPrefix("```") { bad += 1 }; continue }
            if let object = tolerant(line) { beats.append(object) } else { bad += 1 }
        }
        return (beats, bad)
    }

    /// A line as JSON, forgiving up to four stray closing brackets at its end: the live streaming parser closes the beat at its
    /// own `]}` and ignores the rest, so such a line draws fine and is not a failure.
    static func tolerant(_ line: String) -> [String: Any]? {
        var text = Substring(MarkShorthand.repair(line))
        for _ in 0..<5 {
            if let object = (try? JSONSerialization.jsonObject(with: Data(text.utf8))) as? [String: Any] { return object }
            guard let last = text.last, last == "]" || last == "}" else { return nil }
            text = text.dropLast()
        }
        return nil
    }

    static func read(_ text: String, screen: String) -> PolicyReading {
        var r = PolicyReading()
        let (beats, bad) = objects(text)
        r.badLines = bad
        r.beats = beats.count
        var found = Set<String>()
        var partNames: [String] = []
        var partStep: [String: Int] = [:]
        var stageRect: CGRect?
        var rects: [CGRect] = [], texts: [CGPoint] = []
        var cards: [(beat: Int, rect: CGRect?)] = []
        var dashedArrows = 0
        var infoRects: [CGRect] = []
        func cgRect(_ m: [String: Any]) -> CGRect? {
            if let r = m["rect"] as? [Double], r.count == 4 { return CGRect(x: r[0], y: r[1], width: r[2], height: r[3]) }
            if let a = m["at"] as? [Double], a.count == 2, let w = m["w"] as? Double, let h = m["h"] as? Double { return CGRect(x: a[0], y: a[1], width: w, height: h) }
            return nil
        }
        for (index, beat) in beats.enumerated() {
            let say = beat["say"] as? String ?? ""
            if say.contains("[POINT:"), !say.contains("[POINT:none]") { found.insert("point") }
            for mark in beat["marks"] as? [[String: Any]] ?? [] {
                let kind = (mark["do"] as? String ?? mark["kind"] as? String ?? "").lowercased()
                switch kind {
                case "stage3d" where (mark["parts"] as? [Any] ?? []).isEmpty && mark["assembly"] == nil:
                    r.emptyStages += 1   // draws nothing; the repair pass drops it
                case "stage3d":
                    found.insert("render3d")
                    if r.stageBeat == nil { r.stageBeat = index }
                    stageRect = cgRect(mark)
                    if mark["emitters"] != nil || mark["motion"] != nil { r.moving = true }
                    for part in mark["parts"] as? [[String: Any]] ?? [] {
                        let name = (part["name"] as? String ?? "").lowercased()
                        if !name.isEmpty { partNames.append(name) }
                        let step = (part["step"] as? Int) ?? (part["step"] as? Double).map { Int($0) } ?? 0
                        r.steps.append(step)
                        if !name.isEmpty { partStep[name] = step }
                        if part["cut"] != nil { r.hasCut = true }
                        if part["loop"] != nil || part["pose"] != nil || part["spin"] != nil { r.moving = true }
                    }
                    if mark["assembly"] != nil { partNames.append("*assembly*") }
                case "label3d":
                    r.labels += 1
                    let key = (mark["partID"] as? String ?? mark["part"] as? String ?? "").lowercased()
                    let hit = partNames.contains("*assembly*") ? key : (partNames.first(where: { $0 == key })
                        ?? partNames.first(where: { !key.isEmpty && ($0.hasPrefix(key) || $0.contains(key)) }))
                    if hit == nil || key.isEmpty { r.unresolvedLabels += 1 }
                    else if let stage = r.stageBeat, let name = hit, let step = partStep[name], step > index - stage { r.labelsBeforePart += 1 }
                case "motion": r.moving = true
                case "suggest", "": break
                case "card":
                    if (mark["style"] as? String)?.lowercased() == "info" { found.insert("infocard"); if let rect = cgRect(mark) { infoRects.append(rect) } }
                    else {
                        found.insert("sketch")
                        if let rect = cgRect(mark) { rects.append(rect) }
                        cards.append((index, cgRect(mark)))
                    }
                case "arrow" where mark["dash"] as? Bool == true: dashedArrows += 1
                case "text" where infoRects.contains(where: { rect in (mark["at"] as? [Double]).map { $0.count == 2 && rect.contains(CGPoint(x: $0[0], y: $0[1])) } ?? false }):
                    break   // a line of an info card, not a sketch
                default:
                    if pointKinds.contains(kind) { found.insert("point") }
                    else if sketchKinds.contains(kind) || kind.hasPrefix("draw") {
                        found.insert("sketch")
                        if kind == "rect" || kind == "box", let rect = cgRect(mark) { rects.append(rect) }
                        if kind == "text", let a = mark["at"] as? [Double], a.count == 2 { texts.append(CGPoint(x: a[0], y: a[1])) }
                    }
                }
            }
        }
        // A dashed arrow points at the screen only when nothing else is drawn; inside a diagram it is part of the sketch.
        if dashedArrows > 0 { found.insert(found.contains("sketch") ? "sketch" : "point") }
        if let stage = r.stageBeat {
            r.cardAroundStage = cards.contains { $0.beat == stage || ($0.rect.flatMap { c in stageRect.map { c.intersects($0) } } ?? false) }
        }
        // A 3D answer's own window card is not a sketch: it only frames the model (and is itself a failure, see cardAroundStage).
        if found.contains("render3d"), r.cardAroundStage, rects.count <= 1, !beats.contains(where: { b in
            (b["marks"] as? [[String: Any]] ?? []).contains { m in let k = (m["do"] as? String ?? "").lowercased(); return k != "card" && sketchKinds.contains(k) }
        }) { found.remove("sketch") }
        // Boxes with nothing written inside them (the "empty boxes with labels on the edges" failure).
        if found.contains("sketch") { r.emptyBoxes = rects.filter { box in !texts.contains { box.insetBy(dx: -4, dy: -4).contains($0) } && box.width < 700 }.count }
        if let stage = r.stageBeat { r.beatsAfterStage = beats.count - stage }
        // Opened also counts when the live app opens it: a closed box casing drawn as glass (CasingRepair) or a box with cut
        // (StageBuilder.openCutBoxes). The real product also opens by pulling a cover aside (docs/clicky-standard.md).
        if r.stageBeat != nil, !r.hasCut, let mark = EvalMetrics.parse(text).beats.flatMap(\.marks).first(where: { $0.kind == "stage3d" }) {
            let parts = StageBuilder.resolved(from: mark).parts
            r.hasCut = zip(parts, CasingRepair.apply(parts)).contains { $0.opacity != $1.opacity }
        }
        r.media = found.isEmpty ? ["talk"] : media.filter(found.contains)
        if found.contains("render3d") { r.backing = backing(text: text, screen: screen) }
        return r
    }

    /// The backing the live app would put behind this answer's model on this screen.
    static func backing(text: String, screen: String) -> String? {
        let saved = (StageBuilder.frameless, StageBuilder.backdropLuminance)
        StageBuilder.frameless = true
        StageBuilder.backdropLuminance = luminance[screen] ?? 0.07
        defer { StageBuilder.frameless = saved.0; StageBuilder.backdropLuminance = saved.1 }
        let parsed = EvalMetrics.parse(text)
        return StageBuilder.inkScene(width: 1440, height: 900, beats: parsed.beats, lineDurations: parsed.beats.map { _ in 3 }).stage?.backing
    }

    // MARK: scoring

    /// Expected backing: none on a dark screen, the light card on a light one (OBSERVED in every Clicky recording, docs/clicky-standard.md).
    static func expectedBacking(_ screen: String) -> String? { screen == "light" ? "light" : nil }

    static func score(_ text: String, item: PolicyItem, run: Int = 1) -> PolicyResult {
        let r = read(text, screen: item.screen)
        var failures: [String] = []
        let present = Set(r.media).subtracting(["talk"])
        let allowed = Set([item.expect] + (item.also ?? []))
        var medium: Double
        if item.expect == "talk" {
            medium = present.isEmpty ? 1 : 0
            if !present.isEmpty { failures.append("medium-drew-for-talk") }
        } else if present.contains(item.expect) {
            medium = present.isSubset(of: allowed) ? 1 : 0.5
            if !present.isSubset(of: allowed) {
                if item.expect == "point" && present.contains("render3d") { failures.append("medium-3d-for-screen") }
                else if item.expect == "sketch" && present.contains("render3d") { failures.append("medium-3d-for-abstract") }
                else { failures.append("medium-extra") }
            }
        } else {
            medium = present.isEmpty ? 0 : (present.isSubset(of: allowed) ? 0.25 : 0)
            switch (item.expect, present.isEmpty) {
            case (_, true): failures.append("medium-talk-only")
            case ("point", _): failures.append(present.contains("render3d") ? "medium-3d-for-screen" : "medium-no-point")
            case ("sketch", _): failures.append(present.contains("render3d") ? "medium-3d-for-abstract" : "medium-wrong")
            case ("render3d", _): failures.append(present.contains("sketch") ? "medium-sketch-for-physical" : "medium-wrong")
            case ("infocard", _): failures.append("medium-no-infocard")
            default: failures.append("medium-wrong")
            }
        }
        var discipline: [String] = []
        if r.badLines > 0 { discipline.append("json-invalid-line") }
        if r.labels > 4 { discipline.append("labels-over-4") }
        if r.unresolvedLabels > 0 { discipline.append("label-unresolved") }
        if r.cardAroundStage { discipline.append("card-around-3d") }
        if r.emptyBoxes > 0 { discipline.append("empty-box") }
        if r.emptyStages > 0 { discipline.append("empty-stage") }
        if present.contains("render3d"), r.backing != expectedBacking(item.screen) { discipline.append("backing-wrong") }
        failures += discipline
        let disciplineScore = max(0, 1 - 0.25 * Double(discipline.count))
        var dissect: Double?
        if item.dissect == true {
            let distinct = Set(r.steps).count
            let checks: [(Bool, String)] = [
                (r.stageBeat != nil, "dissect-no-stage"),
                (r.hasCut, "dissect-no-cutaway"),
                (distinct >= 3, "dissect-few-steps"),
                (r.stageBeat != nil && r.beatsAfterStage >= distinct + 1 && r.beatsAfterStage <= distinct + 3, "dissect-beats-not-steps"),
                (r.labels <= 4, "labels-over-4"),
                (r.stageBeat != nil && r.labelsBeforePart == 0 && r.unresolvedLabels == 0, "dissect-label-before-part"),
                (r.moving, "dissect-nothing-moves"),
            ]
            dissect = Double(checks.filter(\.0).count) / Double(checks.count)
            for (ok, tag) in checks where !ok && !failures.contains(tag) { failures.append(tag) }
        }
        let total = dissect.map { 100 * (0.5 * medium + 0.2 * disciplineScore + 0.3 * $0) } ?? 100 * (0.7 * medium + 0.3 * disciplineScore)
        return PolicyResult(id: item.id, run: run, expect: item.expect, media: r.media, medium: medium, discipline: disciplineScore,
                            dissect: dissect, score: total, failures: failures)
    }

    // MARK: learning ("punish and boost")

    static let rules: [String: String] = [
        "medium-drew-for-talk": "Greetings, thanks, opinions, advice, word meanings and plain facts get speech only: every \"marks\" list stays empty except the closing suggest marks.",
        "medium-talk-only": "A question about a physical thing, a process, a comparison or numbers needs a picture: build the 3D model or the 2D diagram; do not just talk.",
        "medium-3d-for-screen": "A question about something on the screen (where is, how do I, which button) is answered by pointing at it with [POINT] plus a ring or capsule and a tag; never build a 3D model for it.",
        "medium-no-point": "For how-do-I and where-is questions about the screen, point: [POINT:x,y:label] in the say plus a ring, capsule or underline and a 2-4 word tag at the real spot.",
        "medium-3d-for-abstract": "Abstract ideas (software, maths, networks, money, algorithms, ML) are a flat 2D diagram: rounded boxes with the words INSIDE them and arrows between; never a 3D model of cubes.",
        "medium-sketch-for-physical": "Physical things with parts (devices, boards, circuits, machines, organs, organisms, buildings) are a 3D stage3d model, never flat boxes with labels.",
        "medium-no-infocard": "Specs, lists, pinouts and key facts go on one light info card: {\"do\":\"card\",\"style\":\"info\",\"rect\":[..],\"text\":\"title\"} with 3-5 short text lines inside it.",
        "medium-extra": "Use one medium for the answer (plus an info card at the end when a short list helps); do not mix in other drawings.",
        "medium-wrong": "Pick the medium from the MEDIUM POLICY table before writing anything.",
        "labels-over-4": "Never write more than 4 label3d marks in one answer.",
        "label-unresolved": "Label only parts you built, using each part's exact name.",
        "card-around-3d": "Never put a card around a 3D model: the stage3d floats on the screen by itself.",
        "empty-stage": "Never write a stage3d without parts; a 2D answer has no stage3d at all.",
        "empty-box": "In a 2D diagram write each box's words INSIDE the box; never leave a box empty with its label outside.",
        "json-invalid-line": "Output only JSON Lines, one beat per line; no prose, no code fences.",
        "backing-wrong": "On a dark screen use bright metallic or coloured materials so the model stands out without any backing.",
        "dissect-no-cutaway": "Dissect and how-it-works-inside questions open the object: \"cut\":180,\"cutAt\":90 on a round shell, or a cover, lid or dial that moves aside in its own step.",
        "dissect-few-steps": "Dissect mode: give the parts 3 to 5 different \"step\" values, big shell first, working parts next, moving and flowing things last.",
        "dissect-beats-not-steps": "Dissect mode: write exactly one narrated beat per step after the stage beat, then one closing summary beat.",
        "dissect-label-before-part": "Label a part only in the beat whose step brings it in, never earlier.",
        "dissect-nothing-moves": "Dissect mode: make the working parts move (spin, bob, swing) and show the material or force flowing (flow loop or emitter).",
        "dissect-no-stage": "Dissect, take apart, step by step and how-does-it-work-inside questions about physical things are a 3D cutaway stage3d.",
    ]

    /// Ranked rules from the failures of the results: evidence = number of answers that showed the failure.
    static func learn(_ results: [PolicyResult]) -> [LearnedRule] {
        var evidence: [String: Int] = [:]
        for result in results where result.error == nil {
            for tag in Set(result.failures) where rules[tag] != nil { evidence[tag, default: 0] += 1 }
        }
        return evidence.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .map { LearnedRule(tag: "policy:" + $0.key, rule: rules[$0.key] ?? $0.key, evidence: $0.value) }
    }

    /// Merges policy rules into the profile: policy rules replace the old policy rules, other learned rules are kept, the strongest
    /// evidence wins the `maxLearned` slots.
    static func merge(_ policy: [LearnedRule], into profile: ProviderProfile) -> ProviderProfile {
        var p = profile
        p.learned = Array((profile.learned.filter { !$0.tag.hasPrefix("policy:") } + policy)
            .sorted { $0.evidence > $1.evidence }.prefix(ProviderProfile.maxLearned))
        return p
    }

    // MARK: running

    static func load(directory: URL?) throws -> PolicySuite {
        guard let directory else { throw EvalError("Samples/eval not found (run from the repo root or set ORE_EVAL_DIR)") }
        return try JSONDecoder().decode(PolicySuite.self, from: Data(contentsOf: directory.appendingPathComponent("policy.json")))
    }

    static func prompt(_ item: PolicyItem) -> String {
        var context = "The screen is \(item.screen == "light" ? "light (a white page)" : "dark (a dark app canvas)")."
        if let more = item.context, !more.isEmpty { context += " " + more }
        return AgentPrompt.user(question: item.question, displays: [], spatialContext: context)
    }

    static func report(_ results: [PolicyResult], suite: PolicySuite, label: String) -> String {
        let ok = results.filter { $0.error == nil }
        func mean(_ v: [Double]) -> Double { v.isEmpty ? 0 : v.reduce(0, +) / Double(v.count) }
        var lines = ["# Medium-choice eval: \(label)", "",
                     "answers \(ok.count) of \(results.count), score \(String(format: "%.1f", mean(ok.map(\.score)))), medium exact \(ok.filter { $0.medium == 1 }.count)/\(ok.count), "
                     + "discipline \(String(format: "%.2f", mean(ok.map(\.discipline)))), dissect \(String(format: "%.2f", mean(ok.compactMap(\.dissect))))", "",
                     "| id | expect | got | medium | discipline | dissect | score | failures |", "|---|---|---|---|---|---|---|---|"]
        for r in results {
            lines.append("| \(r.id) | \(r.expect) | \(r.media.joined(separator: "+")) | \(r.medium) | \(r.discipline) | \(r.dissect.map { String(format: "%.2f", $0) } ?? "-") | "
                         + "\(String(format: "%.0f", r.score)) | \(r.error ?? r.failures.joined(separator: ", ")) |")
        }
        for b in Set(ok.map { $0.batch ?? 1 }).sorted() {
            let rows = ok.filter { ($0.batch ?? 1) == b }
            lines.append("")
            lines.append("Batch \(b): answers \(rows.count), score \(String(format: "%.1f", mean(rows.map(\.score)))), medium exact \(rows.filter { $0.medium == 1 }.count)/\(rows.count)")
        }
        let rescued = ok.filter { $0.guardRescues == true }.map(\.id)
        lines.append("")
        lines.append("Raw answers are scored. Talk answers the live MediumGuard would turn back into speech only: \(rescued.count)\(rescued.isEmpty ? "" : " (" + rescued.joined(separator: ", ") + ")")")
        var byExpect: [String: [Double]] = [:]
        for r in ok { byExpect[r.expect, default: []].append(r.score) }
        lines += ["", "By expected medium: " + byExpect.keys.sorted().map { "\($0) \(String(format: "%.1f", mean(byExpect[$0]!))) (n=\(byExpect[$0]!.count))" }.joined(separator: ", ")]
        return lines.joined(separator: "\n") + "\n"
    }

    @MainActor
    static func main(_ args: [String]) async -> Int32 {
        func value(_ flag: String) -> String? { args.firstIndex(of: flag).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
        let out = URL(fileURLWithPath: value("--out") ?? "policy-out")
        do {
            let directory = EvalFiles.directory()
            var suite = try load(directory: directory)
            if let only = value("--ids")?.split(separator: ",").map(String.init), !only.isEmpty { suite.items = suite.items.filter { only.contains($0.id) } }
            try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            // --rescore: score the answers already in <out> again (no model calls).
            let rescore = args.contains("--rescore")
            let spec = value("--providers") ?? "sarvam"
            let key = EvalProviders.profileName(spec)
            let profile = args.contains("--no-profile") ? ProviderProfile(provider: key) : ProviderProfile.load(provider: key, directory: directory)
            let store = ExemplarStore.load(directory: directory)
            let provider = rescore ? nil : EvalProviders.make(spec, directory: directory, suite: EvalSuite(version: 1, objects: []))
            if !rescore && provider == nil { throw EvalError("unknown provider \(spec)") }
            var results: [PolicyResult] = []
            var calls = 0
            for item in suite.items {
                for run in 1...max(1, Int(value("--runs") ?? "1") ?? 1) {
                    let file = out.appendingPathComponent("\(EvalFiles.safe(spec))__\(item.id)__\(run).txt")
                    var text = "", error: String?
                    if rescore {
                        guard let saved = try? String(contentsOf: file, encoding: .utf8) else { continue }
                        text = saved
                        if let marker = saved.range(of: "\n# ERROR: ") { error = String(saved[marker.upperBound...]); text = String(saved[..<marker.lowerBound]) }
                    } else if let provider {
                        let instructions = AgentPrompt.instructionsWithCatalog(canvas: EvalMetrics.canvas, profile: profile, question: item.question, exemplars: store)
                        calls += 1
                        do {
                            try await provider.ask(instructions: instructions, prompt: prompt(item), attachments: [], effort: profile.effort) { text += $0 }
                        } catch let e { error = String(describing: e) }
                        try? text.write(to: file, atomically: true, encoding: .utf8)
                    }
                    var result = score(text, item: item, run: run)
                    result.rawFile = file.lastPathComponent
                    result.batch = item.batch ?? 1
                    if item.expect == "talk", result.medium < 1, MediumGuard.isTalkOnly(item.question) { result.guardRescues = true }
                    // A stream that broke off (timeout, lost network) is an error, not an answer, even when part of it arrived.
                    if text.isEmpty || error != nil { result.error = error ?? "empty answer"; result.score = 0 }
                    if let error, !text.isEmpty { try? (text + "\n# ERROR: " + error).write(to: file, atomically: true, encoding: .utf8) }
                    results.append(result)
                    print("\(item.id) run \(run): \(result.media.joined(separator: "+")) score \(String(format: "%.0f", result.score)) \(result.failures.joined(separator: ","))")
                }
            }
            provider?.stop()
            let encoder = JSONEncoder(); encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try encoder.encode(results).write(to: out.appendingPathComponent("policy.json"), options: .atomic)
            let text = report(results, suite: suite, label: "\(spec)\(args.contains("--no-profile") ? " (no profile)" : ""), model calls \(calls)")
            try text.write(to: out.appendingPathComponent("policy-report.md"), atomically: true, encoding: .utf8)
            print(text.split(separator: "\n").prefix(3).joined(separator: "\n"))
            if args.contains("--learn"), let directory {
                let merged = merge(learn(results), into: profile.provider == key ? ProviderProfile.load(provider: key, directory: directory) : profile)
                try merged.save(to: directory)
                print("profile \(key): \(merged.learned.count) learned rules")
                for r in merged.learned { print("  (\(r.evidence)) \(r.rule)") }
            }
            return 0
        } catch { print("policy eval failed:", error); return 1 }
    }
}
