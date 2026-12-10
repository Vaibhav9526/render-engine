import AppKit
import Foundation
import OREAgent
import ORERender
import OREScene
import simd

// Objective metrics for one answer to one suite object. Pure with respect to the network: the same text and durations give the
// same numbers. Formulas and weights are documented in docs/evaluation.md; keep the two in step.

struct EvalFailure: Codable, Equatable {
    var tag: String
    var detail: String
    /// The raw model line the failure points at, when there is one.
    var line: String?
}

/// Per-sentence durations in seconds. `plan` is what marks are scheduled against; `actual` is when the audio really plays.
/// They are the same estimate unless real TTS durations are supplied (`--voice`).
struct EvalTiming: Equatable {
    var plan: [Double]
    var actual: [Double]

    /// The deterministic duration model: characters of speech over 14 characters per second (the app's starting pace), at least 1 s.
    static func estimated(_ beats: [Beat]) -> EvalTiming {
        let d = beats.map { max(1.0, Double($0.say.count) / 14) }
        return EvalTiming(plan: d, actual: d)
    }
}

struct EvalMetricValues: Codable, Equatable {
    var structure = 0.0, coverage = 0.0, proportion = 0.0, labelTruth = 0.0, alignment = 0.0
    var voice = 0.0, hallucination = 0.0, facts = 0.0, blanks = 0.0
}

struct EvalResult: Codable, Equatable {
    var objectID = ""
    var metrics = EvalMetricValues()
    var score = 0.0
    var checklistPassed = 0
    var checklistTotal = 0
    var failures: [EvalFailure] = []
    var beats = 0, parts = 0, labels = 0, jsonLines = 0, nonEmptyLines = 0
    var repairs = 0
    var landingChecked = false
    var firstBeatSeconds: Double?
    var firstMarkSeconds: Double?
    var wallSeconds: Double?
    var voiceEstimateError: Double?
    var error: String?

    var passRate: Double { checklistTotal == 0 ? 0 : Double(checklistPassed) / Double(checklistTotal) }
}

enum EvalMetrics {
    static let canvas = CGSize(width: 1440, height: 900)
    /// score = 100 * sum(weight * metric). The weights sum to 1.
    static let weights: [(name: String, weight: Double, keyPath: KeyPath<EvalMetricValues, Double>)] = [
        ("structure", 0.08, \.structure), ("coverage", 0.18, \.coverage), ("proportion", 0.15, \.proportion),
        ("labelTruth", 0.14, \.labelTruth), ("alignment", 0.13, \.alignment), ("voice", 0.09, \.voice),
        ("hallucination", 0.09, \.hallucination), ("facts", 0.10, \.facts), ("blanks", 0.04, \.blanks),
    ]
    /// The leader of a label may end this many canvas points outside its part's projected outline.
    static let landingTolerance: CGFloat = 10
    /// Marks and labels may start this many seconds after the end of their sentence before they count as late.
    static let slack = 0.3

    static func combine(_ m: EvalMetricValues) -> Double {
        100 * weights.reduce(0) { $0 + $1.weight * min(max(m[keyPath: $1.keyPath], 0), 1) }
    }

    // MARK: text helpers

    static func flat(_ text: String) -> String { String(text.lowercased().filter { $0.isLetter || $0.isNumber }) }

    /// Does a scene part key (the model's name for a part) mean one of these phrases? Letters and digits only, either direction.
    static func matches(key: String, phrases: [String]) -> Bool {
        let k = flat(key)
        return phrases.contains { p in
            let f = flat(p)
            return f.count >= 3 && (k.contains(f) || (k.count >= 6 && f.contains(k)))
        }
    }

    /// Does the sentence name one of the phrases (whole words, a trailing s or es allowed)?
    static func mentions(_ text: String, phrases: [String]) -> Bool {
        let hay = " " + String(text.lowercased().map { $0.isLetter || $0.isNumber ? $0 : " " }).split(separator: " ").joined(separator: " ") + " "
        return phrases.contains { p in
            let words = String(p.lowercased().map { $0.isLetter || $0.isNumber ? $0 : " " }).split(separator: " ").joined(separator: " ")
            guard words.count >= 3 else { return false }
            return hay.contains(" " + words + " ") || hay.contains(" " + words + "s ") || hay.contains(" " + words + "es ")
        }
    }

    /// camelCase and snake_case part keys as words: "balanceWheel" -> "balance wheel".
    static func words(_ key: String) -> String {
        var out = ""
        for ch in key {
            if ch.isUppercase, !out.isEmpty, out.last?.isLowercase == true { out += " " }
            out.append(ch == "_" || ch == "-" ? " " : ch)
        }
        return out.lowercased()
    }

    // MARK: the analysis

    struct Run {
        var beats: [Beat]
        var scene: InkScene
        var keys: [String]
        var rawMarks: Int
    }

    static func parse(_ text: String) -> (beats: [Beat], jsonLines: Int, nonEmpty: Int, rawMarks: Int, badLines: [String]) {
        let lines = text.split(whereSeparator: \.isNewline).map(String.init).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        var jsonLines = 0, rawMarks = 0
        var bad: [String] = []
        for line in lines {
            if let object = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] {
                jsonLines += 1
                rawMarks += (object["marks"] as? [Any])?.count ?? 0
            } else { bad.append(line) }
        }
        var parser = BeatStreamParser(canvas: canvas)
        var beats: [Int: Beat] = [:]
        for event in parser.feed(text + "\n") + parser.finish() {
            if case let .beatDone(id, beat) = event { beats[id] = beat }
        }
        let list = (0..<((beats.keys.max() ?? -1) + 1)).map { beats[$0] ?? Beat(say: "", marks: []) }
        return (list, jsonLines, lines.count, rawMarks, bad)
    }

    /// Same resolution order as `StageBuilder.inkScene`: exact, prefix, then contains, on the lowercased key; or the one-based part number.
    static func position(of mark: Mark, keys: [String]) -> Int? {
        if let name = mark.partName?.lowercased(), !name.isEmpty {
            return keys.firstIndex(of: name) ?? keys.firstIndex(where: { $0.hasPrefix(name) }) ?? keys.firstIndex(where: { $0.contains(name) })
        }
        if let id = mark.partID, (1...max(keys.count, 1)).contains(id), id <= keys.count { return id - 1 }
        return nil
    }

    /// Score one answer. `render` builds the real renderer for the blank check and for the leader-lands-on-mesh check.
    static func evaluate(text: String, object: EvalObject, timing: EvalTiming? = nil, repair: RepairStrictness? = nil,
                         render: Bool = true, pngPath: URL? = nil) -> EvalResult {
        var result = EvalResult(objectID: object.id)
        let parsed = parse(text)
        var beats = parsed.beats
        result.jsonLines = parsed.jsonLines
        result.nonEmptyLines = parsed.nonEmpty
        var failures: [EvalFailure] = parsed.badLines.prefix(3).map { EvalFailure(tag: "json-invalid-line", detail: "not a JSON object", line: String($0.prefix(160))) }
        if let repair {
            let fixed = AgentRepair.repair(beats, strictness: repair)
            beats = fixed.beats
            result.repairs = fixed.notes.count
        }
        result.beats = beats.count
        guard !beats.isEmpty else {
            result.failures = failures + [EvalFailure(tag: "no-beats", detail: "no beat could be parsed", line: String(text.prefix(160)))]
            result.checklistTotal = object.itemCount
            return result
        }
        let timing = timing ?? .estimated(beats)
        let say = beats.map(\.say).joined(separator: " ")

        // STRUCTURE: four equal parts. Lines that are JSON, JSON lines that became beats, marks the validator kept, a sane beat count.
        let jsonShare = parsed.nonEmpty == 0 ? 0 : Double(parsed.jsonLines) / Double(parsed.nonEmpty)
        let beatShare = parsed.jsonLines == 0 ? 0 : min(1, Double(beats.count) / Double(parsed.jsonLines))
        let keptMarks = beats.flatMap(\.marks).count
        let markShare = parsed.rawMarks == 0 ? 1 : min(1, Double(keptMarks) / Double(parsed.rawMarks))
        if parsed.rawMarks > keptMarks { failures.append(EvalFailure(tag: "marks-dropped", detail: "\(parsed.rawMarks - keptMarks) of \(parsed.rawMarks) marks were rejected by the validator", line: nil)) }
        let countShare: Double = (6...12).contains(beats.count) ? 1 : ((3...14).contains(beats.count) ? 0.5 : 0)
        if countShare < 1 { failures.append(EvalFailure(tag: "beat-count", detail: "\(beats.count) beats (6 to 12 expected)", line: nil)) }
        result.metrics.structure = (jsonShare + beatShare + markShare + countShare) / 4

        // Scene and part geometry.
        let stageBeat = beats.firstIndex { $0.marks.contains { $0.kind == "stage3d" } }
        let stageMark = stageBeat.flatMap { b in beats[b].marks.first { $0.kind == "stage3d" } }
        let resolved = stageMark.map { StageBuilder.resolved(from: $0) }
        let keys = resolved?.keys ?? []
        result.parts = keys.count
        let scene = StageBuilder.inkScene(width: Int(canvas.width), height: Int(canvas.height), beats: beats, lineDurations: timing.plan)
        var measures: [PartMeasure] = []
        var sheet = CGRect.zero
        if let stage = scene.stage {
            sheet = stage.rect ?? scene.stageRect ?? .zero
            var sized = stage
            sized.width = max(1, Int(sheet.width)); sized.height = max(1, Int(sheet.height))
            if render, let renderer = try? StageRenderer(scene: sized) {
                measures = renderer.measureParts(canvas: sheet.size)
            }
        }
        func bounds(_ phrases: [String]) -> (low: SIMD3<Float>, high: SIMD3<Float>)? {
            var lo = SIMD3<Float>(repeating: .infinity), hi = -lo
            var found = false
            for (i, key) in keys.enumerated() where matches(key: key, phrases: phrases) && i < measures.count {
                lo = simd_min(lo, measures[i].low); hi = simd_max(hi, measures[i].high); found = true
            }
            return found ? (lo, hi) : nil
        }
        func wholeBounds() -> (low: SIMD3<Float>, high: SIMD3<Float>)? {
            guard !measures.isEmpty else { return nil }
            return (measures.map(\.low).reduce(SIMD3<Float>(repeating: .infinity)) { simd_min($0, $1) },
                    measures.map(\.high).reduce(SIMD3<Float>(repeating: -.infinity)) { simd_max($0, $1) })
        }
        func present(_ part: EvalPart) -> Bool { keys.contains { matches(key: $0, phrases: part.phrases) } }

        // PART COVERAGE.
        let missing = object.parts.filter { !present($0) }
        result.metrics.coverage = object.parts.isEmpty ? 1 : Double(object.parts.count - missing.count) / Double(object.parts.count)
        for part in missing { failures.append(EvalFailure(tag: "missing-part", detail: part.name, line: nil)) }
        if !keys.isEmpty, keys.count < 10 { failures.append(EvalFailure(tag: "too-few-parts", detail: "\(keys.count) parts (a real object takes 12 to 30)", line: nil)) }
        var passed = object.parts.count - missing.count
        let thinLimit: Float = 0.012
        if let whole = wholeBounds() {
            let big = max((whole.high - whole.low).max(), 1e-6)
            let thin = measures.indices.filter { i in i < keys.count && (measures[i].size.min()) < thinLimit * big }.map { keys[$0] }
            if !thin.isEmpty { failures.append(EvalFailure(tag: "parts-too-thin", detail: thin.prefix(4).joined(separator: ", "), line: nil)) }
        }

        // PROPORTION: relations (pass or fail) and ratios (graded, full inside the tolerance, none beyond three tolerances).
        var geometry: [Double] = []
        func dim(_ b: (low: SIMD3<Float>, high: SIMD3<Float>), _ name: String) -> Float {
            let s = b.high - b.low
            switch name {
            case "width": return s.x
            case "height": return s.y
            case "depth": return s.z
            case "max": return max(s.x, s.y, s.z)
            case "min": return min(s.x, s.y, s.z)
            default: return max(s.x, s.z)   // "length": the longer horizontal extent
            }
        }
        let wholeExtent = wholeBounds()
        for r in object.relations {
            guard let a = bounds(object.parts.first { $0.name == r.a }?.phrases ?? [r.a]) ?? bounds([r.a]),
                  let b = bounds(object.parts.first { $0.name == r.b }?.phrases ?? [r.b]) ?? bounds([r.b]), let whole = wholeExtent else {
                geometry.append(0); failures.append(EvalFailure(tag: "relation-fail", detail: "\(r.a) \(r.rel) \(r.b): a part is missing", line: nil)); continue
            }
            let ca = (a.low + a.high) / 2, cb = (b.low + b.high) / 2
            let w = whole.high - whole.low
            var ok = false
            switch r.rel {
            case "above": ok = ca.y - cb.y > 0.05 * w.y
            case "below": ok = cb.y - ca.y > 0.05 * w.y
            case "leftOf": ok = cb.x - ca.x > 0.05 * w.x
            case "rightOf": ok = ca.x - cb.x > 0.05 * w.x
            case "inside":
                let pad = (b.high - b.low) * 0.1
                ok = all(a.low .>= b.low - pad) && all(a.high .<= b.high + pad)
            case "touches":
                let gap = simd_max(simd_max(a.low - b.high, b.low - a.high), SIMD3<Float>(repeating: 0))
                ok = simd_length(gap) <= 0.08 * max(w.min(), 0.001) + 0.02 * w.max()
            default: ok = false
            }
            geometry.append(ok ? 1 : 0)
            if ok { passed += 1 } else { failures.append(EvalFailure(tag: "relation-fail", detail: "\(r.a) \(r.rel) \(r.b)", line: nil)) }
        }
        for p in object.proportions {
            func side(_ name: String) -> (low: SIMD3<Float>, high: SIMD3<Float>)? {
                name == "*" ? wholeExtent : (bounds(object.parts.first { $0.name == name }?.phrases ?? [name]) ?? bounds([name]))
            }
            // "height/width" on one part (b is ignored): the part's own shape, whatever way it is turned or sized.
            let own = p.dim.split(separator: "/").map(String.init)
            guard let a = side(p.a), let b = own.count == 2 ? a : side(p.b), dim(b, own.count == 2 ? own[1] : p.dim) > 1e-6, p.ratio > 0 else {
                geometry.append(0); failures.append(EvalFailure(tag: "proportion-off", detail: "\(p.a)/\(p.b) \(p.dim): a part is missing", line: nil)); continue
            }
            let actual = own.count == 2 ? Double(dim(a, own[0]) / dim(a, own[1])) : Double(dim(a, p.dim) / dim(b, p.dim))
            let err = abs(actual / p.ratio - 1)
            geometry.append(err <= p.tol ? 1 : max(0, 1 - (err - p.tol) / (2 * p.tol)))
            if err <= p.tol { passed += 1 } else {
                failures.append(EvalFailure(tag: "proportion-off", detail: "\(p.a) / \(p.b) \(p.dim) is \(String(format: "%.2f", actual)), expected \(p.ratio) +-\(Int(p.tol * 100))%", line: nil))
            }
        }
        result.metrics.proportion = geometry.isEmpty ? 1 : geometry.reduce(0, +) / Double(geometry.count)

        // FORBIDDEN parts count in the checklist.
        for f in object.forbidden {
            if keys.contains(where: { matches(key: $0, phrases: f.phrases) }) { failures.append(EvalFailure(tag: "forbidden-present", detail: f.name, line: nil)) } else { passed += 1 }
        }

        // FACTS the narration must cover.
        var factsHit = 0
        for fact in object.facts {
            if fact.terms.allSatisfy({ group in group.contains { mentionsLoose(say, $0) } }) { factsHit += 1; passed += 1 }
            else { failures.append(EvalFailure(tag: "fact-missing", detail: fact.text, line: nil)) }
        }
        result.metrics.facts = object.facts.isEmpty ? 1 : Double(factsHit) / Double(object.facts.count)

        // Timeline from the real LinePlanner.
        func starts(_ durations: [Double]) -> [Double] {
            var t = 0.0
            return (0..<beats.count).map { i in defer { t += i < durations.count ? durations[i] : 0 }; return t }
        }
        let planStart = starts(timing.plan), actualStart = starts(timing.actual)
        func actualEnd(_ i: Int) -> Double { actualStart[i] + (i < timing.actual.count ? timing.actual[i] : 0) }
        var plans: [LinePlan] = []
        for (i, beat) in beats.enumerated() {
            plans.append(LinePlanner.plan(NextSteps.split(beat).drawn.marks, lineDuration: i < timing.plan.count ? timing.plan[i] : 0))
        }
        let stageStart = stageBeat.map { planStart[$0] } ?? 0

        // LABELS: truth, then alignment with the narration and the voice.
        struct LabelInfo { var beat: Int; var mark: Mark; var position: Int?; var requested: Double; var effective: Double }
        var labels: [LabelInfo] = []
        for (b, beat) in beats.enumerated() {
            let drawn = NextSteps.split(beat).drawn.marks
            for (m, mark) in drawn.enumerated() where mark.kind == "label3d" {
                let pos = position(of: mark, keys: keys)
                let requested = planStart[b] + (m < plans[b].marks.count ? plans[b].marks[m].start : 0)
                let effective = StageEntry.labelStart(requested: requested, stageOrigin: stageStart, partID: pos.map { $0 + 1 })
                labels.append(LabelInfo(beat: b, mark: mark, position: pos, requested: requested, effective: effective))
            }
        }
        result.labels = labels.count
        var landing: [Int: CGFloat] = [:]
        var renderedOK = !render
        if render, !beats.flatMap(\.marks).isEmpty, let renderer = try? InkRenderer(scene: scene) {
            let at = (labels.map(\.effective).max() ?? planStart.last ?? 0) + 3
            if let png = try? renderer.png(at: at, background: Bakeoff.backdrop) {
                renderedOK = Bakeoff.isNonBlank(png)
                if let pngPath { try? png.write(to: pngPath) }
            }
            let placed = renderer.labelDebug(at: at)
            result.landingChecked = !measures.isEmpty
            for (i, info) in labels.enumerated() {
                guard let pos = info.position, pos < measures.count,
                      let hit = placed.first(where: { $0.part == pos + 1 && $0.text == info.mark.text }) ?? placed.first(where: { $0.part == pos + 1 }) else { continue }
                landing[i] = measures[pos].distance(to: CGPoint(x: hit.anchor.x - sheet.minX, y: hit.anchor.y - sheet.minY))
            }
        }
        var truthPass = 0, alignSum = 0.0
        for (i, info) in labels.enumerated() {
            let shown = (info.mark.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let rawName = info.mark.partName ?? info.mark.partID.map(String.init) ?? "?"
            var ok = true
            if shown.isEmpty { ok = false; failures.append(EvalFailure(tag: "label-text-empty", detail: "label for \(rawName) has no text", line: nil)) }
            if info.position == nil {
                ok = false
                failures.append(EvalFailure(tag: "label-unresolved", detail: "label \"\(shown)\" points at \(rawName), which is not a part of the stage", line: rawLineContaining(rawName, full: text)))
            } else if result.landingChecked, let d = landing[i], !d.isFinite || d > landingTolerance {
                ok = false
                failures.append(EvalFailure(tag: "label-off-mesh", detail: "leader for \(rawName) ends \(d.isFinite ? String(Int(d)) : "nowhere") pt from the part", line: nil))
            }
            if ok { truthPass += 1 }

            // Alignment: named in the same sentence, starts inside that sentence's audio, and not before its part has grown.
            // A label with no part to land on is already counted in label truth; it earns nothing here and is not reported twice.
            guard let pos = info.position else { continue }
            var phrases = [words(keys[pos]), shown]
            phrases += object.parts.filter { matches(key: keys[pos], phrases: $0.phrases) }.flatMap(\.phrases)
            let named = mentions(beats[info.beat].say, phrases: phrases)
            if !named { failures.append(EvalFailure(tag: "label-not-in-say", detail: "\"\(shown)\" is not named in its beat's sentence: \(beats[info.beat].say)", line: nil)) }
            let inWindow = info.effective >= actualStart[info.beat] - 1e-6 && info.effective <= actualEnd(info.beat) + slack
            if !inWindow { failures.append(EvalFailure(tag: "label-outside-window", detail: "\"\(shown)\" starts at \(String(format: "%.1f", info.effective)) s, its sentence plays \(String(format: "%.1f", actualStart[info.beat]))-\(String(format: "%.1f", actualEnd(info.beat))) s", line: nil)) }
            let early = info.requested < stageStart + StageEmitter.grownAt(index: pos) - 1e-6
            if early { failures.append(EvalFailure(tag: "label-before-grown", detail: "\"\(shown)\" is requested at \(String(format: "%.1f", info.requested)) s, before its part has grown in", line: nil)) }
            alignSum += ((named ? 1 : 0) + (inWindow ? 1 : 0) + (early ? 0 : 1)) / 3
        }
        let labelDenominator = Double(max(labels.count, object.minLabels))
        result.metrics.labelTruth = Double(truthPass) / labelDenominator
        result.metrics.alignment = alignSum / labelDenominator
        if labels.count < object.minLabels { failures.append(EvalFailure(tag: "too-few-labels", detail: "\(labels.count) labels, at least \(object.minLabels) expected", line: nil)) }
        if truthPass >= object.minLabels { passed += 1 }

        // VOICE ALIGNMENT: marks are scheduled on the plan clock; the sentence plays on the actual clock.
        var voiceChecked = 0, voiceOK = 0
        for (b, beat) in beats.enumerated() {
            let drawn = NextSteps.split(beat).drawn.marks
            let silent = beat.say.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).isEmpty
            for (m, _) in drawn.enumerated() where m < plans[b].marks.count {
                voiceChecked += 1
                let start = planStart[b] + plans[b].marks[m].start
                let notEarly = start >= actualStart[b] - 1e-6
                let notLate = start <= actualEnd(b) + slack
                if silent { failures.append(EvalFailure(tag: "silent-sentence", detail: "beat \(b + 1) draws \(drawn.count) marks with nothing said", line: nil)) }
                else if !notEarly { failures.append(EvalFailure(tag: "mark-before-sentence", detail: "beat \(b + 1) mark \(m + 1) starts at \(String(format: "%.1f", start)) s, before its sentence at \(String(format: "%.1f", actualStart[b])) s", line: nil)) }
                else if !notLate { failures.append(EvalFailure(tag: "mark-after-sentence", detail: "beat \(b + 1) mark \(m + 1) starts at \(String(format: "%.1f", start)) s, after its sentence ended at \(String(format: "%.1f", actualEnd(b))) s", line: nil)) }
                if !silent && notEarly && notLate { voiceOK += 1 }
            }
        }
        result.metrics.voice = voiceChecked == 0 ? 1 : Double(voiceOK) / Double(voiceChecked)

        // HALLUCINATION: parts the narration names (from the checklist vocabulary) that the scene does not contain.
        let vocabulary = object.parts + object.optionalParts + object.forbidden
        var mentioned = 0, ghosts = 0
        for part in vocabulary where mentions(say, phrases: part.phrases) {
            mentioned += 1
            if !present(part) {
                ghosts += 1
                failures.append(EvalFailure(tag: "narration-undrawn-part", detail: "the narration names \"\(part.name)\" but the stage has no such part", line: beats.first { mentions($0.say, phrases: part.phrases) }.map { String($0.say.prefix(160)) }))
            }
        }
        // Each part named but not drawn costs a third of the metric (three ghosts and it is zero).
        result.metrics.hallucination = max(0, 1 - Double(ghosts) / 3)

        // BLANKS: the render is empty, or a label has no text.
        let textless = labels.filter { ($0.mark.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
        if !renderedOK { failures.append(EvalFailure(tag: "render-blank", detail: "the rendered frame is empty", line: nil)) }
        result.metrics.blanks = (renderedOK ? 1 : 0) * (1 - (labels.isEmpty ? 0 : Double(textless) / Double(labels.count)))

        result.checklistPassed = passed
        result.checklistTotal = object.itemCount
        result.failures = failures
        result.score = combine(result.metrics)
        if timing.plan != timing.actual, !timing.plan.isEmpty {
            result.voiceEstimateError = zip(timing.plan, timing.actual).map { abs($0 - $1) }.reduce(0, +) / Double(timing.plan.count)
        }
        return result
    }

    /// A looser phrase test for facts: the term as a substring of the lowercased narration.
    static func mentionsLoose(_ text: String, _ term: String) -> Bool { text.lowercased().contains(term.lowercased()) }

    /// The raw model line that mentions a label's part name, for the report.
    static func rawLineContaining(_ name: String, full: String) -> String? {
        let lines = full.split(whereSeparator: \.isNewline).map(String.init)
        return lines.first { $0.contains("label3d") && $0.contains("\"\(name)\"") }.map { String($0.prefix(200)) }
    }
}
