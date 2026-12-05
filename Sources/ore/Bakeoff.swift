import AppKit
import Foundation
import OREAgent
import ORERender
import OREScene

// `ore bakeoff --models codex,opencode/deepseek-v4.1-flash-free --prompts builtin|<file> --runs N --out <dir> [--limit K]`
// Runs every model on every prompt, parses the raw text with the real BeatStreamParser, builds the stage, renders one PNG
// on a light backdrop and writes report.md plus contact-sheet.png.

struct BakeoffPrompt: Equatable {
    var id: String
    var text: String
    /// Talk-only prompts must produce no marks at all.
    var talkOnly = false
}

enum Bakeoff {
    static let canvas = CGSize(width: 1440, height: 900)
    static let renderTime = 12.0
    static let backdrop = "#f4f1ea"

    static let builtinPrompts: [BakeoffPrompt] = [
        BakeoffPrompt(id: "jet-engine", text: "Show me how a jet engine works, in 3D."),
        BakeoffPrompt(id: "piston-engine", text: "Show me how a piston engine works, in 3D."),
        BakeoffPrompt(id: "seesaw-lever", text: "Explain a seesaw lever with a 3D model."),
        BakeoffPrompt(id: "gear-train", text: "Show a gear train in 3D and how the gears turn each other."),
        BakeoffPrompt(id: "wind-turbine", text: "Show how a wind turbine works, in 3D."),
        BakeoffPrompt(id: "solar-system", text: "Show me the solar system in 3D."),
        BakeoffPrompt(id: "heart", text: "How does a heart pump blood? Use a 3D model or a card."),
        BakeoffPrompt(id: "talk-1", text: "In two sentences, why is the sky blue? Just talk, no drawing.", talkOnly: true),
        BakeoffPrompt(id: "talk-2", text: "What is the difference between weather and climate? Just talk, no drawing.", talkOnly: true),
    ]

    /// One non-empty line per prompt; `#` starts a comment.
    static func loadPrompts(_ spec: String) throws -> [BakeoffPrompt] {
        if spec == "builtin" { return builtinPrompts }
        let text = try String(contentsOfFile: spec, encoding: .utf8)
        let lines = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && !$0.hasPrefix("#") }
        return lines.enumerated().map { BakeoffPrompt(id: "p\($0.offset + 1)", text: $0.element) }
    }

    struct Raw {
        var text: String?
        var error: String?
        var wall: Double
        var firstText: Double?
    }

    struct Metrics: Equatable {
        var error: String?
        var wall: Double = 0
        var firstText: Double?
        var beats = 0
        var jsonLines = 0
        var nonEmptyLines = 0
        var stageParts = 0
        var labels = 0
        var marks = 0
        var kinds: [String] = []
        var hasStage = false
        var renderedNonBlank = false
        var talkClean: Bool?
    }

    static func safe(_ name: String) -> String {
        String(name.map { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "." ? $0 : "_" })
    }

    /// Parse raw model text, build the scene and (optionally) render it. Pure with respect to the network.
    static func analyze(raw: Raw, prompt: BakeoffPrompt, render: Bool, pngPath: URL? = nil) -> Metrics {
        var m = Metrics(error: raw.error, wall: raw.wall, firstText: raw.firstText)
        guard let text = raw.text, !text.isEmpty else {
            if m.error == nil { m.error = "empty answer" }
            return m
        }
        let lines = text.split(whereSeparator: \.isNewline).map(String.init).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        m.nonEmptyLines = lines.count
        m.jsonLines = lines.filter { (try? JSONSerialization.jsonObject(with: Data($0.utf8))) is [String: Any] }.count
        var parser = BeatStreamParser(canvas: canvas)
        var beats: [Int: Beat] = [:]
        for event in parser.feed(text + "\n") + parser.finish() {
            if case let .beatDone(id, beat) = event { beats[id] = beat }
        }
        let list = (0..<((beats.keys.max() ?? -1) + 1)).map { beats[$0] ?? Beat(say: "", marks: []) }
        m.beats = beats.count
        let marks = list.flatMap(\.marks)
        m.marks = marks.count
        m.labels = marks.filter { $0.kind.hasPrefix("label") }.count
        m.kinds = Array(Set(marks.map(\.kind))).sorted()
        if prompt.talkOnly { m.talkClean = marks.isEmpty }
        guard !list.isEmpty else { return m }
        let scene = StageBuilder.inkScene(width: Int(canvas.width), height: Int(canvas.height), beats: list,
                                          lineDurations: list.map { _ in 3 })
        m.hasStage = scene.stage != nil
        m.stageParts = marks.filter { $0.kind == "stage3d" }.reduce(0) { $0 + ($1.parts?.count ?? 0) }
        if render, !marks.isEmpty {
            do {
                let png = try InkRenderer(scene: scene).png(at: renderTime, background: backdrop)
                m.renderedNonBlank = isNonBlank(png)
                if let pngPath { try png.write(to: pngPath) }
            } catch { m.error = (m.error.map { $0 + "; " } ?? "") + "render failed: \(error)" }
        }
        return m
    }

    /// True when the image has pixels that differ clearly from its top-left corner (the backdrop).
    static func isNonBlank(_ png: Data) -> Bool {
        guard let rep = NSBitmapImageRep(data: png), rep.pixelsWide > 0 else { return false }
        let base = rep.colorAt(x: 0, y: 0)
        var different = 0
        let step = max(1, rep.pixelsWide / 160)
        for y in stride(from: 0, to: rep.pixelsHigh, by: step) {
            for x in stride(from: 0, to: rep.pixelsWide, by: step) {
                guard let c = rep.colorAt(x: x, y: y), let b = base else { continue }
                let d = abs(c.redComponent - b.redComponent) + abs(c.greenComponent - b.greenComponent) + abs(c.blueComponent - b.blueComponent)
                if d > 0.12 || abs(c.alphaComponent - b.alphaComponent) > 0.3 { different += 1 }
            }
        }
        return different >= 12
    }

    struct Row {
        var model: String
        var prompt: BakeoffPrompt
        var run: Int
        var metrics: Metrics
        var png: URL?
    }

    // MARK: running

    /// `gemini/<model>` (also `gemini/flash`, `gemini/pro`, or bare `gemini` for the default) names a Gemini model; else nil.
    static func geminiModel(_ spec: String) -> String? {
        if spec.lowercased() == "gemini" { return GeminiConfig.fastModel }
        guard spec.lowercased().hasPrefix("gemini/") else { return nil }
        return GeminiConfig.resolveModel(String(spec.dropFirst("gemini/".count)))
    }

    @MainActor
    static func makeProvider(_ model: String) -> any AgentProvider {
        if model == "codex" { return CodexAppServer(config: .fromEnvironment()) }
        if let geminiModel = geminiModel(model) {
            var config = GeminiConfig.fromEnvironment()
            config.model = geminiModel
            return GeminiProvider(config: config)
        }
        let name = model.hasPrefix("opencode/") ? String(model.dropFirst("opencode/".count)) : model
        return OpenCodeProvider(config: OpenCodeConfig(executable: ProcessInfo.processInfo.environment["ORE_OPENCODE_EXECUTABLE"] ?? "opencode", model: name))
    }

    /// Ask one provider one question, recording the raw text, errors, wall time and time to the first text.
    @MainActor
    static func collect(provider: any AgentProvider, prompt: BakeoffPrompt) async -> Raw {
        let start = ProcessInfo.processInfo.systemUptime
        var text = "", first: Double?
        do {
            try await provider.ask(instructions: AgentPrompt.instructionsWithCatalog(canvas: canvas),
                                   prompt: AgentPrompt.user(question: prompt.text, displays: []),
                                   attachments: [], effort: nil) { delta in
                if first == nil { first = ProcessInfo.processInfo.systemUptime - start }
                text += delta
            }
            return Raw(text: text, error: nil, wall: ProcessInfo.processInfo.systemUptime - start, firstText: first)
        } catch {
            return Raw(text: text.isEmpty ? nil : text, error: error.localizedDescription,
                       wall: ProcessInfo.processInfo.systemUptime - start, firstText: first)
        }
    }

    @MainActor
    static func run(models: [String], prompts: [BakeoffPrompt], runs: Int, out: URL,
                    collector: ((String, BakeoffPrompt) async -> Raw)? = nil) async throws -> [Row] {
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        var rows: [Row] = []
        for model in models {
            let provider = collector == nil ? makeProvider(model) : nil
            for prompt in prompts {
                for run in 1...max(1, runs) {
                    let stem = "\(safe(model))__\(prompt.id)__\(run)"
                    let raw: Raw
                    if let collector { raw = await collector(model, prompt) }
                    else if let provider { raw = await collect(provider: provider, prompt: prompt) }
                    else { continue }
                    if let text = raw.text { try? text.write(to: out.appendingPathComponent(stem + ".txt"), atomically: true, encoding: .utf8) }
                    let png = out.appendingPathComponent(stem + ".png")
                    var metrics = analyze(raw: raw, prompt: prompt, render: true, pngPath: png)
                    if !FileManager.default.fileExists(atPath: png.path) { metrics.renderedNonBlank = false }
                    rows.append(Row(model: model, prompt: prompt, run: run, metrics: metrics,
                                    png: FileManager.default.fileExists(atPath: png.path) ? png : nil))
                    print("\(model) / \(prompt.id) / run \(run): " + summary(metrics))
                }
            }
            provider?.stop()
        }
        try report(rows: rows, models: models, prompts: prompts, out: out)
        return rows
    }

    static func summary(_ m: Metrics) -> String {
        "wall \(String(format: "%.1f", m.wall))s beats \(m.beats) json \(m.jsonLines)/\(m.nonEmptyLines) parts \(m.stageParts) labels \(m.labels) stage \(m.hasStage) render \(m.renderedNonBlank ? "ok" : "blank/none")"
            + (m.error.map { " ERROR: \($0)" } ?? "")
    }

    // MARK: report

    static func markdown(rows: [Row]) -> String {
        func fmt(_ v: Double?) -> String { v.map { String(format: "%.1f", $0) } ?? "-" }
        var md = "# ORE model bake-off\n\n"
        md += "Canvas \(Int(canvas.width))x\(Int(canvas.height)), render at t=\(Int(renderTime)) s on \(backdrop). "
        md += "`first text` is the time to the first text delta; non-streaming routes deliver everything at once, so it equals the wall time.\n\n"
        md += "| model | prompt | run | wall s | first text s | beats | json lines | stage parts | labels | kinds | stage | render | talk clean | error |\n"
        md += "|---|---|---|---|---|---|---|---|---|---|---|---|---|---|\n"
        for r in rows {
            let m = r.metrics
            let err = (m.error ?? "").replacingOccurrences(of: "|", with: "/").replacingOccurrences(of: "\n", with: " ")
            md += "| \(r.model) | \(r.prompt.id) | \(r.run) | \(fmt(m.wall)) | \(fmt(m.firstText)) | \(m.beats) | \(m.jsonLines)/\(m.nonEmptyLines) | \(m.stageParts) | \(m.labels) | \(m.kinds.joined(separator: ", ")) | \(m.hasStage ? "yes" : "no") | \(m.renderedNonBlank ? "ok" : "no") | \(m.talkClean.map { $0 ? "yes" : "NO" } ?? "n/a") | \(err.prefix(80)) |\n"
        }
        md += "\n## Per model\n\n| model | runs | errors | avg wall s | avg parts | avg labels | stages | non-blank renders |\n|---|---|---|---|---|---|---|---|\n"
        for model in Array(NSOrderedSet(array: rows.map(\.model))) as? [String] ?? [] {
            let rs = rows.filter { $0.model == model }.map(\.metrics)
            let ok = rs.filter { $0.error == nil }
            func avg(_ f: (Metrics) -> Double) -> String { ok.isEmpty ? "-" : String(format: "%.1f", ok.map(f).reduce(0, +) / Double(ok.count)) }
            md += "| \(model) | \(rs.count) | \(rs.count - ok.count) | \(avg { $0.wall }) | \(avg { Double($0.stageParts) }) | \(avg { Double($0.labels) }) | \(rs.filter(\.hasStage).count) | \(rs.filter(\.renderedNonBlank).count) |\n"
        }
        md += "\nContact sheet: `contact-sheet.png` (rows are prompts, columns are models, first run of each).\n"
        return md
    }

    /// Tiles the first run of every (prompt, model) with captions.
    static func contactSheet(rows: [Row], models: [String], prompts: [BakeoffPrompt]) -> Data? {
        let tile = CGSize(width: 360, height: 225), caption: CGFloat = 22, gap: CGFloat = 8
        guard !models.isEmpty, !prompts.isEmpty else { return nil }
        let width = Int(CGFloat(models.count) * (tile.width + gap) + gap)
        let height = Int(CGFloat(prompts.count) * (tile.height + caption + gap) + gap)
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        NSColor(white: 0.93, alpha: 1).setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor.black]
        for (pi, prompt) in prompts.enumerated() {
            for (mi, model) in models.enumerated() {
                let x = gap + CGFloat(mi) * (tile.width + gap)
                let top = gap + CGFloat(pi) * (tile.height + caption + gap)
                let y = CGFloat(height) - top - caption - tile.height
                let box = NSRect(x: x, y: y, width: tile.width, height: tile.height)
                let row = rows.first { $0.model == model && $0.prompt.id == prompt.id }
                if let url = row?.png, let image = NSImage(contentsOf: url) {
                    image.draw(in: box, from: .zero, operation: .sourceOver, fraction: 1)
                } else {
                    NSColor(white: 0.8, alpha: 1).setFill(); box.fill()
                    let note = row == nil ? "not run" : (row?.metrics.error ?? "no marks, nothing to render")
                    NSAttributedString(string: String(note.prefix(60)), attributes: attrs).draw(in: box.insetBy(dx: 8, dy: 8))
                }
                NSAttributedString(string: "\(model) | \(prompt.id)", attributes: attrs)
                    .draw(at: NSPoint(x: x, y: y + tile.height + 4))
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }

    static func report(rows: [Row], models: [String], prompts: [BakeoffPrompt], out: URL) throws {
        try markdown(rows: rows).write(to: out.appendingPathComponent("report.md"), atomically: true, encoding: .utf8)
        if let sheet = contactSheet(rows: rows, models: models, prompts: prompts) {
            try sheet.write(to: out.appendingPathComponent("contact-sheet.png"))
        }
    }

    // MARK: command line

    @MainActor
    static func main(_ args: [String]) async -> Int32 {
        func value(_ flag: String) -> String? { args.firstIndex(of: flag).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } }
        let models = (value("--models") ?? "opencode/deepseek-v4.1-flash-free").split(separator: ",").map(String.init)
        let runs = Int(value("--runs") ?? "1") ?? 1
        let out = URL(fileURLWithPath: value("--out") ?? "bakeoff-out")
        do {
            var prompts = try loadPrompts(value("--prompts") ?? "builtin")
            if let limit = value("--limit").flatMap(Int.init), limit > 0 { prompts = Array(prompts.prefix(limit)) }
            let rows = try await run(models: models, prompts: prompts, runs: runs, out: out)
            print("wrote \(out.path)/report.md and contact-sheet.png (\(rows.count) runs)")
            return 0
        } catch { print("bakeoff failed:", error); return 1 }
    }
}
