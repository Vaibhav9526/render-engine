import AppKit
import Foundation
import OREAgent
import OREApp
import ORERender
import OREScene
import OREVoice

// `ore eval --providers fake,codex,opencode/<model>,gemini/<model> --suite builtin|<file> --runs N --out <dir> [--voice] [--learn]`
// Asks every provider every object of the held-out suite, scores each answer with EvalMetrics, renders a 3-angle contact sheet per
// run for the visual judge, writes metrics.json and report.md, and (with --learn) turns recurring failures into profile rules.

// MARK: providers

/// Replays authored answers from Samples/eval/fake/<object>.<variant>.jsonl. No network. `fake` = the good answers.
@MainActor
final class FakeEvalProvider: AgentProvider {
    let variant: String
    let directory: URL
    let suite: EvalSuite
    init(variant: String, directory: URL, suite: EvalSuite) { self.variant = variant; self.directory = directory; self.suite = suite }

    func ask(instructions: String, prompt: String, attachments: [URL], effort: String?, onText: @escaping (String) -> Void) async throws {
        guard let object = suite.objects.first(where: { prompt.contains($0.question) }) else { throw EvalError("fake provider: the prompt matches no suite question") }
        let file = directory.appendingPathComponent("fake/\(object.id).\(variant).jsonl")
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { throw EvalError("fake provider: no \(variant) answer for \(object.id)") }
        var index = text.startIndex
        while index < text.endIndex {   // chunks, like a streaming model
            let end = text.index(index, offsetBy: 90, limitedBy: text.endIndex) ?? text.endIndex
            onText(String(text[index..<end]))
            index = end
        }
    }
}

enum EvalProviders {
    /// One line per provider: add the next backend here. `argument` is whatever follows the slash in `--providers`.
    @MainActor
    static func make(_ spec: String, directory: URL?, suite: EvalSuite) -> (any AgentProvider)? {
        let parts = spec.split(separator: "/", maxSplits: 1).map(String.init)
        let argument = parts.count > 1 ? parts[1] : nil
        let env = ProcessInfo.processInfo.environment
        switch parts.first?.lowercased() ?? "" {
        case "fake": return directory.map { FakeEvalProvider(variant: argument ?? "good", directory: $0, suite: suite) }
        case "codex": return CodexAppServer(config: .fromEnvironment())
        case "sarvam":
            var config = SarvamConfig.fromEnvironment()
            if let argument { config.model = argument }
            return SarvamProvider(config: config)
        case "opencode": return OpenCodeProvider(config: OpenCodeConfig(executable: env["ORE_OPENCODE_EXECUTABLE"] ?? "opencode", model: argument ?? OpenCodeConfig.fromEnvironment().model))
        case "gemini": return Bakeoff.geminiModel(spec).map { model in
            var config = GeminiConfig.fromEnvironment()
            config.model = model
            return GeminiProvider(config: config)
        }
        default: return nil
        }
    }

    /// The profile key of a spec: "opencode/some-model" shares the "opencode" profile.
    static func profileName(_ spec: String) -> String { spec.split(separator: "/").first.map { String($0).lowercased() } ?? spec }
}

// MARK: rows

struct EvalRow: Codable {
    var provider: String
    var objectID: String
    var run: Int
    var result: EvalResult
    var repaired: EvalResult?
    var rawFile: String?
    var sheetFile: String?
}

struct EvalJudge: Codable {
    var realism: Double?
    var notes: String?
}

enum Eval {
    // MARK: collecting

    struct Raw {
        var text: String?
        var error: String?
        var wall: Double
        var firstBeat: Double?
        var firstMark: Double?
    }

    @MainActor
    static func collect(provider: any AgentProvider, instructions: String, object: EvalObject) async -> Raw {
        let start = ProcessInfo.processInfo.systemUptime
        var text = "", firstBeat: Double?, firstMark: Double?
        var parser = BeatStreamParser(canvas: EvalMetrics.canvas)
        func note(_ events: [BeatStreamEvent]) {
            let now = ProcessInfo.processInfo.systemUptime - start
            for event in events {
                switch event {
                case .sayReady: if firstBeat == nil { firstBeat = now }
                case .markReady: if firstMark == nil { firstMark = now }
                default: break
                }
            }
        }
        do {
            try await provider.ask(instructions: instructions, prompt: AgentPrompt.user(question: object.question, displays: []),
                                   attachments: [], effort: nil) { delta in
                text += delta
                note(parser.feed(delta))
            }
            note(parser.finish())
            return Raw(text: text, error: nil, wall: ProcessInfo.processInfo.systemUptime - start, firstBeat: firstBeat, firstMark: firstMark)
        } catch {
            return Raw(text: text.isEmpty ? nil : text, error: String(describing: error), wall: ProcessInfo.processInfo.systemUptime - start,
                       firstBeat: firstBeat, firstMark: firstMark)
        }
    }

    /// Real audio durations with the app's own TTS and credentials. Lead-only: this spends credits.
    @MainActor
    static func realDurations(_ beats: [Beat]) async throws -> [Double] {
        guard let config = CredentialCache.shared.config() else { throw EvalError("--voice needs ELEVENLABS_API_KEY or a saved ElevenLabs key") }
        var out: [Double] = []
        for beat in beats {
            guard !beat.say.isEmpty else { out.append(0); continue }
            let result = try await ElevenLabsClient.synthesize(beat.say, config: config)
            out.append(result.line.duration > 0 ? result.line.duration : Double(result.pcm.count) / 24_000)
        }
        return out
    }

    // MARK: contact sheet

    /// Three angles of the stage on one PNG (front, side, three-quarter rear) for the visual judge.
    static func contactSheet(text: String, object: EvalObject) -> Data? {
        let parsed = EvalMetrics.parse(text)
        let timing = EvalTiming.estimated(parsed.beats)
        let scene = StageBuilder.inkScene(width: Int(EvalMetrics.canvas.width), height: Int(EvalMetrics.canvas.height), beats: parsed.beats, lineDurations: timing.plan)
        guard var stage = scene.stage else { return nil }
        stage.width = 520; stage.height = 400
        guard let renderer = try? StageRenderer(scene: stage) else { return nil }
        let views: [(String, Float)] = [("front", 0), ("side", .pi / 2), ("rear 3/4", -2.4)]
        let tiles = views.compactMap { name, yaw in (try? renderer.png(yaw: yaw, background: "#f4f1ea")).flatMap(NSImage.init(data:)).map { (name, $0) } }
        guard tiles.count == views.count else { return nil }
        let w = 520, h = 400, caption = 24
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w * 3, pixelsHigh: h + caption, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: w * 3, height: h + caption).fill()
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor.black]
        for (i, tile) in tiles.enumerated() {
            tile.1.draw(in: NSRect(x: i * w, y: 0, width: w, height: h), from: .zero, operation: .sourceOver, fraction: 1)
            NSAttributedString(string: "\(object.title) | \(tile.0)", attributes: attrs).draw(at: NSPoint(x: i * w + 8, y: h + 4))
        }
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }

    // MARK: running

    struct Options {
        var providers: [String]
        var suite: EvalSuite
        var runs = 1
        var out: URL
        var voice = false
        var useProfiles = true
        var directory: URL?
    }

    @MainActor
    static func run(_ o: Options, collector: ((String, EvalObject) async -> Raw)? = nil) async throws -> [EvalRow] {
        try FileManager.default.createDirectory(at: o.out, withIntermediateDirectories: true)
        let store = ExemplarStore.load(directory: o.directory)
        let heldOut = Set(o.suite.objects.map(\.id))
        var rows: [EvalRow] = []
        for spec in o.providers {
            let key = EvalProviders.profileName(spec)
            let profile = o.useProfiles ? ProviderProfile.load(provider: key, directory: o.directory) : ProviderProfile(provider: key)
            let provider = collector == nil ? EvalProviders.make(spec, directory: o.directory, suite: o.suite) : nil
            for object in o.suite.objects {
                for run in 1...max(1, o.runs) {
                    let stem = "\(EvalFiles.safe(spec))__\(object.id)__\(run)"
                    let instructions = AgentPrompt.instructionsWithCatalog(canvas: EvalMetrics.canvas, profile: profile, question: object.question,
                                                                           exemplars: store, excluding: heldOut)
                    let raw: Raw
                    if let collector { raw = await collector(spec, object) }
                    else if let provider { raw = await collect(provider: provider, instructions: instructions, object: object) }
                    else { raw = Raw(text: nil, error: "unknown provider \(spec)", wall: 0) }
                    var row = EvalRow(provider: spec, objectID: object.id, run: run, result: EvalResult(objectID: object.id), repaired: nil)
                    if let text = raw.text, !text.isEmpty {
                        let rawURL = o.out.appendingPathComponent(stem + ".txt")
                        try? text.write(to: rawURL, atomically: true, encoding: .utf8)
                        row.rawFile = rawURL.lastPathComponent
                        var timing: EvalTiming?
                        if o.voice {
                            let beats = EvalMetrics.parse(text).beats
                            if let real = try? await realDurations(beats) { timing = EvalTiming(plan: EvalTiming.estimated(beats).plan, actual: real) }
                        }
                        var result = EvalMetrics.evaluate(text: text, object: object, timing: timing, render: true,
                                                          pngPath: o.out.appendingPathComponent(stem + ".png"))
                        result.error = raw.error
                        result.firstBeatSeconds = raw.firstBeat; result.firstMarkSeconds = raw.firstMark; result.wallSeconds = raw.wall
                        row.result = result
                        if profile.repair != .off { row.repaired = EvalMetrics.evaluate(text: text, object: object, timing: timing, repair: profile.repair, render: true) }
                        if let sheet = contactSheet(text: text, object: object) {
                            let url = o.out.appendingPathComponent(stem + ".sheet.png")
                            try? sheet.write(to: url)
                            row.sheetFile = url.lastPathComponent
                        }
                    } else {
                        row.result.error = raw.error ?? "empty answer"
                        row.result.checklistTotal = object.itemCount
                        row.result.wallSeconds = raw.wall
                    }
                    rows.append(row)
                    print("\(spec) / \(object.id) / run \(run): " + (row.result.error != nil && row.rawFile == nil ? "ERROR \(row.result.error ?? "")" :
                          "score \(String(format: "%.1f", row.result.score)) checklist \(row.result.checklistPassed)/\(row.result.checklistTotal) labels \(row.result.labels) parts \(row.result.parts)"))
                }
            }
            provider?.stop()
        }
        try writeOutputs(rows: rows, options: o)
        return rows
    }

    // MARK: outputs

    static func writeOutputs(rows: [EvalRow], options o: Options) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(rows).write(to: o.out.appendingPathComponent("metrics.json"), options: .atomic)
        try judgePrompt(suite: o.suite, rows: rows).write(to: o.out.appendingPathComponent("judge-prompt.md"), atomically: true, encoding: .utf8)
        let judgeFile = o.out.appendingPathComponent("judge-scores.json")
        if !FileManager.default.fileExists(atPath: judgeFile.path) {
            var template: [String: EvalJudge] = [:]
            for r in rows where r.rawFile != nil && r.run == 1 { template["\(r.provider)/\(r.objectID)"] = EvalJudge(realism: nil, notes: "") }
            try encoder.encode(template).write(to: judgeFile, options: .atomic)
        }
        let judge = (try? JSONDecoder().decode([String: EvalJudge].self, from: Data(contentsOf: judgeFile))) ?? [:]
        try markdown(rows: rows, suite: o.suite, judge: judge, voice: o.voice, profiles: o.useProfiles)
            .write(to: o.out.appendingPathComponent("report.md"), atomically: true, encoding: .utf8)
    }

    /// `ore eval --report-only --out <dir>`: rebuild report.md from metrics.json and the (edited) judge-scores.json.
    static func reportOnly(out: URL, suite: EvalSuite) throws {
        let rows = try JSONDecoder().decode([EvalRow].self, from: Data(contentsOf: out.appendingPathComponent("metrics.json")))
        let judge = (try? JSONDecoder().decode([String: EvalJudge].self, from: Data(contentsOf: out.appendingPathComponent("judge-scores.json")))) ?? [:]
        try markdown(rows: rows, suite: suite, judge: judge, voice: false, profiles: true).write(to: out.appendingPathComponent("report.md"), atomically: true, encoding: .utf8)
    }

    static func judgePrompt(suite: EvalSuite, rows: [EvalRow]) -> String {
        var md = """
        # Visual judge: realism 0 to 5 per object

        You are judging by eye what the metrics cannot see. For each contact sheet (three angles of the 3D model: front, side, rear 3/4),
        give a REALISM score from 0 to 5 against the checklist of the real object:

        - 0: not recognisable, or blank.
        - 1: a few unrelated shapes.
        - 2: a vague likeness; the main parts are missing or wrongly placed.
        - 3: recognisable; most parts present but crude, floating, or clearly the wrong proportions.
        - 4: convincing; parts connect and the proportions look right; small details missing.
        - 5: could pass as a textbook illustration of this object.

        Judge only what you can see. Do not give credit for labels or narration. Write the score into `judge-scores.json`
        (key `provider/object-id`, field `realism`, optional `notes`), then run `ore eval --report-only --out <this folder>`.

        """
        let sheets = Dictionary(grouping: rows.filter { $0.sheetFile != nil && $0.run == 1 }, by: \.objectID)
        for object in suite.objects {
            md += "\n## \(object.id): \(object.title)\n\nQuestion: \(object.question)\n\n"
            md += "Required parts: " + object.parts.map(\.name).joined(separator: ", ") + "\n\n"
            if !object.relations.isEmpty { md += "Relationships: " + object.relations.map { "\($0.a) \($0.rel) \($0.b)" }.joined(separator: "; ") + "\n\n" }
            if !object.proportions.isEmpty { md += "Proportions: " + object.proportions.map { "\($0.a) / \($0.b) \($0.dim) about \($0.ratio) (+-\(Int($0.tol * 100))%)" }.joined(separator: "; ") + "\n\n" }
            if !object.forbidden.isEmpty { md += "Must not appear: " + object.forbidden.map(\.name).joined(separator: ", ") + "\n\n" }
            for row in sheets[object.id] ?? [] { md += "- `\(row.provider)/\(object.id)`: \(row.sheetFile ?? "")\n" }
        }
        return md
    }

    // MARK: report

    static func mean(_ values: [Double]) -> Double? { values.isEmpty ? nil : values.reduce(0, +) / Double(values.count) }
    static func f1(_ v: Double?) -> String { v.map { String(format: "%.1f", $0) } ?? "-" }
    static func pct(_ v: Double?) -> String { v.map { String(format: "%.1f%%", $0 * 100) } ?? "-" }

    static func markdown(rows: [EvalRow], suite: EvalSuite, judge: [String: EvalJudge], voice: Bool, profiles: Bool) -> String {
        let providers = Array(NSOrderedSet(array: rows.map(\.provider))) as? [String] ?? []
        var md = "# ORE eval report\n\n"
        md += "Suite: \(suite.objects.count) held-out objects. Duration model: \(voice ? "real TTS durations (--voice)" : "estimated, 14 characters per second"). "
        md += "Profiles: \(profiles ? "applied" : "off (baseline)"). Score weights: " + EvalMetrics.weights.map { "\($0.name) \(Int($0.weight * 100))" }.joined(separator: ", ") + ".\n\n"
        md += "**Accuracy** is the mean checklist pass rate (parts present, relations, proportions inside tolerance, forbidden parts absent, facts covered, label minimum). "
        md += "It does not measure visual realism: that is the judge column. See docs/evaluation.md.\n\n"

        md += "## Per provider\n\n| provider | runs | errors | accuracy (checklist) | perfect runs | mean score | mean score after repair | realism (judge) | wall s | first beat s | first mark s |\n|---|---|---|---|---|---|---|---|---|---|---|\n"
        for p in providers {
            let rs = rows.filter { $0.provider == p }
            let ok = rs.filter { $0.rawFile != nil }
            let realism = judge.filter { $0.key.hasPrefix(p + "/") }.compactMap { $0.value.realism }
            md += "| \(p) | \(rs.count) | \(rs.count - ok.count) | \(pct(mean(ok.map { $0.result.passRate }))) | \(ok.filter { $0.result.checklistPassed == $0.result.checklistTotal }.count)/\(ok.count) "
            md += "| \(f1(mean(ok.map { $0.result.score }))) | \(f1(mean(ok.compactMap { $0.repaired?.score }))) | \(f1(mean(realism))) "
            md += "| \(f1(mean(ok.compactMap { $0.result.wallSeconds }))) | \(f1(mean(ok.compactMap { $0.result.firstBeatSeconds }))) | \(f1(mean(ok.compactMap { $0.result.firstMarkSeconds }))) |\n"
        }
        md += "\n99% target: " + providers.map { p -> String in
            let ok = rows.filter { $0.provider == p && $0.rawFile != nil }
            let acc = mean(ok.map { $0.result.passRate }) ?? 0
            return "\(p) \(acc >= 0.99 && ok.count >= suite.objects.count ? "MET" : "not met") (\(pct(acc)) over \(ok.count) runs)"
        }.joined(separator: "; ") + ". It is met only when accuracy is at least 99% over at least one run of every object; it says nothing about realism.\n"

        md += "\n## Per object x provider (mean score / checklist pass rate)\n\n| object | " + providers.joined(separator: " | ") + " |\n|---|" + providers.map { _ in "---" }.joined(separator: "|") + "|\n"
        for object in suite.objects {
            md += "| \(object.id) |"
            for p in providers {
                let rs = rows.filter { $0.provider == p && $0.objectID == object.id }
                if rs.isEmpty { md += " - |"; continue }
                let ok = rs.filter { $0.rawFile != nil }
                md += ok.isEmpty ? " ERROR |" : " \(f1(mean(ok.map { $0.result.score }))) / \(pct(mean(ok.map { $0.result.passRate }))) |"
            }
            md += "\n"
        }

        md += "\n## Per metric means (0 to 1)\n\n| provider | " + EvalMetrics.weights.map(\.name).joined(separator: " | ") + " |\n|---|" + EvalMetrics.weights.map { _ in "---" }.joined(separator: "|") + "|\n"
        for p in providers {
            let ok = rows.filter { $0.provider == p && $0.rawFile != nil }
            md += "| \(p) | " + EvalMetrics.weights.map { w in mean(ok.map { $0.result.metrics[keyPath: w.keyPath] }).map { String(format: "%.2f", $0) } ?? "-" }.joined(separator: " | ") + " |\n"
        }

        let errors = rows.filter { $0.rawFile == nil }
        if !errors.isEmpty {
            md += "\n## Errors\n\n"
            for e in errors { md += "- `\(e.provider)` / \(e.objectID) / run \(e.run): \((e.result.error ?? "").replacingOccurrences(of: "\n", with: " ").prefix(200))\n" }
        }

        md += "\n## Worst failures\n\n"
        let worst = rows.filter { $0.rawFile != nil }.sorted { $0.result.score < $1.result.score }.prefix(8)
        for row in worst {
            md += "### `\(row.provider)` / \(row.objectID) / run \(row.run): score \(f1(row.result.score)), checklist \(row.result.checklistPassed)/\(row.result.checklistTotal)\n\n"
            for failure in row.result.failures.prefix(6) {
                md += "- **\(failure.tag)**: \(failure.detail)\n"
                if let line = failure.line { md += "  - raw: `\(line.replacingOccurrences(of: "`", with: "'"))`\n" }
            }
            md += "\n"
        }
        md += "\nContact sheets: `*.sheet.png`; raw answers: `*.txt`; per-run numbers: `metrics.json`; judge input: `judge-prompt.md`, `judge-scores.json`.\n"
        return md
    }

    // MARK: learning

    static let rules: [String: String] = [
        "label-unresolved": "Label only parts you built in this answer's stage3d, using each part's exact name.",
        "missing-part": "Build every major part of the real object by its everyday name before you label anything.",
        "too-few-parts": "Use 12 to 30 parts; a handful of boxes is not a model.",
        "parts-too-thin": "Give every part a visible thickness, at least 2 percent of the model's largest size.",
        "proportion-off": "Check each length and height against the real object's ratios before you write the numbers.",
        "relation-fail": "Place parts where they really sit: what is above, inside or touching what.",
        "label-not-in-say": "In a label beat, say the part's name in that beat's sentence.",
        "label-outside-window": "Put label beats after the stage beat, one label per sentence, in the order the model grows.",
        "label-before-grown": "Never label in or before the stage beat; wait until the part has had time to grow in.",
        "narration-undrawn-part": "Never name a part in speech that is not in the stage.",
        "json-invalid-line": "Output only JSON Lines, one beat per line, say first; no prose or code fences.",
        "marks-dropped": "Double-check every mark has its required fields (rect, pts, at, text) so none is dropped.",
        "beat-count": "Use 8 to 12 beats.",
        "too-few-labels": "Label at least 4 parts, one label beat per part.",
        "silent-sentence": "Never put marks in a beat whose sentence is empty.",
        "mark-before-sentence": "Each beat's marks belong to its own sentence; keep them in that beat.",
        "render-blank": "Make sure the stage3d has parts with real sizes; an empty stage draws nothing.",
        "fact-missing": "Cover the key facts of the question in the narration, in the order the model shows them.",
        "forbidden-present": "Do not add parts that the real object does not have.",
        "label-off-mesh": "Label parts that are visible from the front view.",
    ]
    /// Several tags share a rule; their evidence adds up.
    static let ruleTag: [String: String] = ["too-few-parts": "missing-part", "label-outside-window": "label-before-grown", "mark-after-sentence": "silent-sentence"]

    /// Ranked rules from the failures of one provider's rows: the evidence of a rule is the number of runs that show it.
    static func learn(rows: [EvalRow]) -> [LearnedRule] {
        var evidence: [String: Int] = [:]
        for row in rows where row.rawFile != nil {
            let tags = Set(row.result.failures.map { ruleTag[$0.tag] ?? $0.tag })
            for tag in tags where rules[tag] != nil { evidence[tag, default: 0] += 1 }
        }
        return evidence.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .prefix(ProviderProfile.maxLearned).map { LearnedRule(tag: $0.key, rule: rules[$0.key] ?? $0.key, evidence: $0.value) }
    }

    /// Writes the learned rules into each provider's profile (one profile per provider name, shared by its models).
    static func applyLearning(rows: [EvalRow], providers: [String], directory: URL) throws -> [String: [LearnedRule]] {
        var out: [String: [LearnedRule]] = [:]
        for key in Set(providers.map(EvalProviders.profileName)).sorted() {
            let learned = learn(rows: rows.filter { EvalProviders.profileName($0.provider) == key })
            var profile = ProviderProfile.load(provider: key, directory: directory)
            profile.learned = Array(learned.prefix(ProviderProfile.maxLearned))
            try profile.save(to: directory)
            out[key] = profile.learned
        }
        return out
    }

    // MARK: command line

    @MainActor
    static func main(_ args: [String]) async -> Int32 {
        func value(_ flag: String) -> String? { args.firstIndex(of: flag).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
        if args.contains("--policy") { return await PolicyEval.main(args) }
        let out = URL(fileURLWithPath: value("--out") ?? "eval-out")
        do {
            var suite = try EvalFiles.loadSuite(value("--suite") ?? "builtin")
            if let only = value("--objects")?.split(separator: ",").map(String.init), !only.isEmpty {
                suite.objects = suite.objects.filter { only.contains($0.id) }
            }
            if args.contains("--report-only") { try reportOnly(out: out, suite: suite); print("rewrote \(out.path)/report.md"); return 0 }
            let providers = (value("--providers") ?? "fake").split(separator: ",").map(String.init)
            let directory = EvalFiles.directory()
            let options = Options(providers: providers, suite: suite, runs: Int(value("--runs") ?? "1") ?? 1, out: out, voice: args.contains("--voice"),
                                  useProfiles: !args.contains("--no-profile"), directory: directory)
            let rows = try await run(options)
            print("wrote \(out.path)/report.md, metrics.json, judge-prompt.md, judge-scores.json (\(rows.count) runs)")
            if args.contains("--learn") {
                guard let directory else { throw EvalError("--learn needs the Samples/eval folder (set ORE_EVAL_DIR)") }
                let learned = try applyLearning(rows: rows, providers: providers, directory: directory)
                for (key, rules) in learned.sorted(by: { $0.key < $1.key }) {
                    print("profile \(key): \(rules.count) learned rules")
                    for r in rules { print("  (\(r.evidence) runs) \(r.rule)") }
                }
            }
            return 0
        } catch { print("eval failed:", error); return 1 }
    }
}

extension EvalFiles {
    static func safe(_ name: String) -> String { String(name.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "." ? $0 : "_" }) }
}
