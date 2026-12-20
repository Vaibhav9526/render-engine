import CoreGraphics
import Foundation
import OREScene

struct SceneValidator {
    let canvas: CGSize
    let displays: [ScreenshotDisplay]
    static let maxBeats = 12

    private static let paths: Set<String> = ["line", "underline", "curve", "arrow"]
    private static let anchored: Set<String> = ["text", "circle", "ellipse", "rect", "highlight", "point", "dot", "ring", "tag"]
    private static let stageActions: Set<String> = ["label3d", "pose", "move", "spin", "bob", "orbit", "path", "pulse", "camera"]
    private static let partKinds: Set<String> = ["box", "sphere", "cyl", "cylinder", "cone", "torus", "gear", "roundedbox",
                                                 "capsule", "hemisphere", "frustum", "tube", "spring", "pipe", "piston", "valve", "vase", "wedge",
                                                 "lathe", "arrow", "glowring", "ring", "extrude", "prism", "loft", "blob", "ovoid", "blade", "cushion", "sweep"]

    /// Next-step pills: at most this many per answer, and this many characters each.
    static let maxSuggestions = 4
    static let maxSuggestionLength = 40

    func decodeMark(_ data: Data) -> Mark? {
        var data = data
        if (try? JSONSerialization.jsonObject(with: data)) == nil {
            let fixed = MarkShorthand.repair(String(decoding: data, as: UTF8.self))
            data = Data(fixed.utf8)
        }
        guard let wire = try? JSONDecoder().decode(WireMark.self, from: data) else { return nil }
        let kind = wire.kind
        if kind == "suggest" {
            // Not drawn: a follow-up the person can tap. Kept as a mark so it travels with its beat.
            let words = (wire.text ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ")
            guard !words.isEmpty else { return nil }
            let text = String(words.prefix(Self.maxSuggestionLength)).trimmingCharacters(in: .whitespaces)
            return Mark(kind: "suggest", text: text, duration: 0, advance: 0)
        }
        let text = wire.text?.trimmingCharacters(in: .whitespacesAndNewlines)
        let at = wire.at.flatMap(clampedPoint)
        let path = wire.points?.compactMap(clampedPoint)
        let rect = wire.rect.flatMap(clampedRect)
        var hintsLeft = SoundScore.maxHintsPerStage
        // Compact lines are solved into positioned parts (relations, not coordinates), then checked like any other part.
        let lines: [String] = wire.parts?.compactMap { entry -> String? in if case let .line(text) = entry { return text }; return nil } ?? []
        var entries: [StagePartMotion]? = wire.parts?.compactMap { entry -> StagePartMotion? in if case let .object(part) = entry { return part }; return nil }
        if !lines.isEmpty {
            let compact = CompactScene.parts(from: lines)
            for warning in compact.warnings { FileHandle.standardError.write(Data("compact scene: \(warning)\n".utf8)) }
            entries = (entries ?? []) + compact.parts
        }
        let parts = entries?.filter { Self.partKinds.contains($0.kind) }.map { part in
            var part = part
            // Sound hint: an unknown name is dropped, and a stage keeps at most 8 hints (the first ones).
            part.sfx = SfxCue.canonical(part.sfx)
            if part.sfx != nil { if hintsLeft > 0 { hintsLeft -= 1 } else { part.sfx = nil } }
            // Looping motions: keep the valid ones (at most 4 per part); a bad range drops that loop, never the part.
            if let loops = part.loop { part.loop = Array(loops.filter { $0.problem == nil }.prefix(StagePartLoop.maxPerPart)) }
            if part.loop?.isEmpty == true { part.loop = nil }
            if part.color != nil || part.mat == nil { part.color = Self.materialColor(part.color) }
            return part
        }
        if Self.paths.contains(kind) {
            guard (path?.count ?? 0) >= (kind == "curve" ? 3 : 2) else { return nil }
            // A line or arrow whose points all coincide draws nothing.
            if let path, let first = path.first, path.allSatisfy({ hypot($0.x - first.x, $0.y - first.y) < 2 }) { return nil }
        } else if Self.anchored.contains(kind) {
            guard at != nil || (rect != nil && ["rect", "highlight"].contains(kind)) else { return nil }
            if ["text", "tag"].contains(kind), text?.isEmpty != false { return nil }
        } else if ["card", "fill", "stage3d", "marquee", "capsule"].contains(kind) {
            // A 3D stage needs its parts but not a rectangle: the sheet is sized from the model (StageBuilder).
            if kind == "stage3d" { if parts?.isEmpty != false { return nil } }
            else { guard rect != nil else { return nil } }
        } else if !Self.stageActions.contains(kind) {
            return nil
        }
        // A 3D label needs something to say or a part to name: an empty chip is never drawn.
        if kind == "label3d", text?.isEmpty != false, wire.partID?.name == nil { return nil }

        let timing = Self.timing(kind: kind, text: text, path: path)
        var mark = Mark(kind: kind, text: text, duration: timing.duration, advance: timing.advance)
        mark.at = at
        mark.points = path
        mark.rect = rect
        if let at {
            mark.width = wire.width.map { min(max($0, 0), max(0, Double(canvas.width - at.x))) }
            mark.height = wire.height.map { min(max($0, 0), max(0, Double(canvas.height - at.y))) }
        }
        mark.pad = wire.pad.map { min(max($0, 0), 40) }
        // A zero or tiny radius would draw nothing; leave it unset so the renderer's default size is used.
        mark.radius = wire.radius.flatMap { $0 >= 1 ? $0 : nil }
        mark.radiusX = wire.radiusX.flatMap { $0 >= 1 ? $0 : nil }
        mark.radiusY = wire.radiusY.flatMap { $0 >= 1 ? $0 : nil }
        mark.size = wire.size.map { min(max($0, 1), 80) }
        mark.color = wire.color
        mark.tint = wire.tint ?? wire.fill?.value
        mark.board = wire.board
        mark.style = wire.style
        mark.tool = wire.tool
        mark.dash = wire.dash
        mark.animate = wire.animate
        mark.cardID = wire.cardID
        mark.stageID = wire.stageID
        mark.partID = wire.partID?.number
        mark.partName = wire.partID?.name
        mark.parts = parts
        mark.camera = wire.camera
        mark.motion = wire.motion
        // Particle emitters: at most 3 per stage, bad ranges dropped, at most 300 particles each.
        let emitters = wire.emitters?.filter { $0.problem == nil }.prefix(StageEmitter.maxPerStage).map { emitter -> StageEmitter in
            var e = emitter
            e.max = min(e.max ?? StageEmitter.maxParticles, StageEmitter.maxParticles)
            return e
        }
        mark.emitters = (emitters?.isEmpty ?? true) ? nil : emitters
        mark.side = wire.side
        mark.sfx = SfxCue.canonical(wire.sfx)
        return mark
    }

    private func clampedPoint(_ raw: [Double]) -> CGPoint? {
        guard raw.count == 2, raw.allSatisfy(\.isFinite) else { return nil }
        // Overshoot is clamped to the edge; a point more than a whole canvas outside it is a wrong placement and is dropped.
        let slackX = Double(canvas.width), slackY = Double(canvas.height)
        guard raw[0] >= -slackX, raw[0] <= Double(canvas.width) + slackX,
              raw[1] >= -slackY, raw[1] <= Double(canvas.height) + slackY else { return nil }
        return CGPoint(x: min(max(raw[0], 0), max(0, Double(canvas.width))),
                       y: min(max(raw[1], 0), max(0, Double(canvas.height))))
    }

    private func clampedRect(_ raw: [Double]) -> CGRect? {
        guard raw.count == 4, raw[2] > 0, raw[3] > 0,
              let origin = clampedPoint(Array(raw.prefix(2))) else { return nil }
        let width = min(raw[2], Double(canvas.width - origin.x))
        let height = min(raw[3], Double(canvas.height - origin.y))
        guard width > 0, height > 0 else { return nil }
        return CGRect(x: origin.x, y: origin.y, width: width, height: height)
    }

    private static func timing(kind: String, text: String?, path: [CGPoint]?) -> (duration: Double, advance: Double) {
        let letters = Double(min(text?.count ?? 0, 120))
        switch kind {
        case "text": return (0.4 + 0.015 * letters, 0.7 * (0.35 + 0.012 * letters))
        case "point", "dot": return (0.25, 0.06)
        case "card": return (0.45, 0.3)
        // Draw-on durations from MarkDrawOn; the advance leaves a short gap so the guide cursor can arrive before the next
        // mark starts (PenPath.arrivalLead).
        case "ring", "marquee", "capsule", "tag":
            let duration = MarkDrawOn.nominalDuration(forKind: kind) ?? 0.4
            return (duration, duration + 0.22)
        case "underline":
            return (MarkDrawOn.underlineDuration, MarkDrawOn.underlineDuration + 0.22)
        case "stage3d": return (0.35, 0.12)
        case "fill", "highlight": return (0.35, 0.245)
        default:
            guard let path else { return (0.3, 0.21) }
            let length = zip(path, path.dropFirst()).reduce(CGFloat(0)) { sum, pair in
                sum + hypot(pair.1.x - pair.0.x, pair.1.y - pair.0.y)
            }
            let pen = min(max(0.25 + Double(length) / 1400, 0.3), 1.4)
            return kind == "arrow" ? (pen + 0.16, pen + 0.10) : (pen, pen * 0.7)
        }
    }

    private static func materialColor(_ source: String?) -> String {
        let hex = source?.trimmingCharacters(in: .whitespacesAndNewlines).drop(while: { $0 == "#" }) ?? ""
        let tones: Set = ["ink", "black", "white", "grey", "gray", "butter", "sun", "yellow", "orange", "coral",
                          "red", "sky", "blue", "mint", "leaf", "green", "brown", "tan", "cream", "purple", "pink"]
        if tones.contains(hex.lowercased()) { return hex.lowercased() }
        var expanded = String(hex)
        if hex.count == 3 { expanded = hex.map { "\($0)\($0)" }.joined() }
        guard expanded.count == 6 || expanded.count == 8,
              let rgb = UInt32(expanded.prefix(6), radix: 16),
              UInt64(expanded, radix: 16) != nil else { return "#9aa3b2" }
        let red = Double((rgb >> 16) & 255)
        let green = Double((rgb >> 8) & 255)
        let blue = Double(rgb & 255)
        return (0.2126 * red + 0.7152 * green + 0.0722 * blue) / 255 < 0.2 ? "#9aa3b2" : "#" + expanded
    }

    private static let pointTags = try? NSRegularExpression(pattern: #"\[POINT:([^\]\r\n]*)\]"#)

    func narration(_ text: String) -> (say: String, cues: [Mark]) {
        var say = ""
        var cues: [Mark] = []
        var last = text.startIndex
        let matches = Self.pointTags?.matches(in: text, range: NSRange(text.startIndex..., in: text)) ?? []
        for match in matches {
            guard let range = Range(match.range, in: text), let content = Range(match.range(at: 1), in: text) else { continue }
            say += text[last..<range.lowerBound]
            if range.upperBound != text.endIndex, let previous = say.last,
               (previous.isLetter || previous.isNumber),
               (text[range.upperBound].isLetter || text[range.upperBound].isNumber) {
                say += " "
            }
            last = range.upperBound
            if let cue = pointCue(text[content]) { cues.append(cue) }
        }
        say += text[last...]
        // Sentence length is a generation preference. The player and captions need every word.
        let compact = say.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let narration = matches.isEmpty ? compact :
            compact.replacingOccurrences(of: #" +([,.!?;:])"#, with: "$1", options: .regularExpression)
        return (narration, cues)
    }

    private func pointCue(_ content: Substring) -> Mark? {
        let fields = content.split(separator: ":", omittingEmptySubsequences: false)
        guard fields.count == 2 || fields.count == 3 else { return nil }
        let coordinates = fields[0].split(separator: ",", omittingEmptySubsequences: false)
        guard coordinates.count == 2,
              let x = Double(coordinates[0].trimmingCharacters(in: .whitespaces)), x.isFinite,
              let y = Double(coordinates[1].trimmingCharacters(in: .whitespaces)), y.isFinite else { return nil }
        let label = fields[1].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty else { return nil }
        let numbered = fields.count == 3 ? fields[2] : "screen1"
        guard numbered.hasPrefix("screen"), let screen = Int(numbered.dropFirst(6)), screen > 0 else { return nil }
        let point = ScreenshotPoint(screen: screen, pixel: CGPoint(x: x, y: y))
        var mark = Mark(kind: "point", text: String(label.prefix(28)), duration: 0.25, advance: 0.06)
        mark.screenPoint = point
        mark.screenLocation = displays.first(where: { $0.number == screen }).flatMap { point.location(on: $0) }
        return mark
    }

    static func repairArrows(_ marks: [Mark]) -> [Mark] {
        marks.indices.map { repairArrow(at: $0, in: marks) }
    }

    static func repairArrow(at index: Int, in marks: [Mark]) -> Mark {
        var arrow = marks[index]
        guard arrow.kind == "arrow", var points = arrow.points, let tail = points.first, let tip = points.last else { return arrow }
        let targets = marks.enumerated().compactMap { offset, mark in bounds(of: mark).map { (offset, $0) } }
        // A connector may arrive with just its destination. Never extend it past that box to its text.
        if targets.contains(where: { marks[$0.0].kind == "rect" && distance(tip, $0.1) < 12 }) { return arrow }
        let source = targets.min { distance(tail, $0.1) < distance(tail, $1.1) }
            .flatMap { distance(tail, $0.1) < 80 ? $0.0 : nil }
        let direction = CGPoint(x: tip.x - tail.x, y: tip.y - tail.y)
        let closest = targets.filter { offset, rect in
            offset != source && direction.x * (rect.midX - tip.x) + direction.y * (rect.midY - tip.y) > 0
        }.min { distance(tip, $0.1) < distance(tip, $1.1) }
        guard let rect = closest?.1 else { return arrow }
        let gap = distance(tip, rect)
        guard gap > 24, gap < 60 else { return arrow }
        let edge = nearestPoint(tip, on: rect)
        let dx = edge.x - tail.x
        let dy = edge.y - tail.y
        let length = hypot(dx, dy)
        guard length > 40 else { return arrow }
        points[points.count - 1] = CGPoint(x: edge.x - 8 * dx / length, y: edge.y - 8 * dy / length)
        arrow.points = points
        return arrow
    }

    private static func bounds(of mark: Mark) -> CGRect? {
        guard ["text", "circle", "ellipse", "rect", "dot", "highlight"].contains(mark.kind) else { return nil }
        if let rect = mark.rect { return rect }
        guard let at = mark.at else { return nil }
        switch mark.kind {
        case "circle", "ellipse", "dot":
            let rx = mark.radiusX ?? mark.radius ?? 0
            let ry = mark.radiusY ?? mark.radius ?? 0
            return CGRect(x: at.x - rx, y: at.y - ry, width: rx * 2, height: ry * 2)
        case "text":
            // A headless estimate is enough for the snap window. Exact font metrics belong to the renderer.
            let size = mark.size ?? 28
            return CGRect(x: at.x, y: at.y, width: Double(mark.text?.count ?? 0) * size * 0.55 + 8, height: size * 1.2)
        default:
            return CGRect(x: at.x, y: at.y, width: mark.width ?? 0, height: mark.height ?? 0)
        }
    }

    private static func nearestPoint(_ point: CGPoint, on rect: CGRect) -> CGPoint {
        CGPoint(x: min(max(point.x, rect.minX), rect.maxX), y: min(max(point.y, rect.minY), rect.maxY))
    }

    private static func distance(_ point: CGPoint, _ rect: CGRect) -> CGFloat {
        let edge = nearestPoint(point, on: rect)
        return hypot(edge.x - point.x, edge.y - point.y)
    }
}

// Only the fields understood by OREScene are decoded. Model timing metadata is ignored.
// Some providers also emit boolean fill flags. Ignore them without losing the entire stroke.
private struct FillColor: Decodable {
    let value: String?
    init(from decoder: Decoder) throws { value = try? decoder.singleValueContainer().decode(String.self) }
}

private struct WireMark: Decodable {
    let fill: FillColor?
    let kind: String
    let text: String?
    let at: [Double]?
    let points: [[Double]]?
    let rect: [Double]?
    let width: Double?
    let height: Double?
    let radius: Double?
    let radiusX: Double?
    let radiusY: Double?
    let size: Double?
    let color: String?
    let tint: String?
    let board: String?
    let style: String?
    let tool: String?
    let dash: Bool?
    let pad: Double?
    let animate: Bool?
    let cardID: String?
    let stageID: String?
    let partID: FlexibleID?
    let parts: [PartEntry]?
    let camera: StageCamera?
    let motion: StageMotion?
    let emitters: [StageEmitter]?
    let side: String?
    let sfx: String?

    enum CodingKeys: String, CodingKey {
        case kind = "do", points = "pts", width = "w", height = "h", radius = "r", radiusX = "rx", radiusY = "ry"
        case text, at, rect, size, color, tint, fill, board, style, tool, dash, pad, animate, cardID, stageID, partID, parts, camera, motion, emitters, side, sfx
    }
}

/// A stage part as a JSON object or as a compact line ("arcade facade r=9.5 h=3 n=80 on=ground").
private enum PartEntry: Decodable {
    case object(StagePartMotion), line(String)
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let text = try? c.decode(String.self) { self = .line(text) } else { self = .object(try c.decode(StagePartMotion.self)) }
    }
}

/// A part reference the model wrote as a number (3) or a name ("rod").
private struct FlexibleID: Decodable {
    let number: Int?
    let name: String?
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let n = try? c.decode(Int.self) { number = n; name = nil }
        else if let t = try? c.decode(String.self) { number = Int(t); name = Int(t) == nil ? t : nil }
        else { number = nil; name = nil }
    }
}

/// A JSON object of numbers; anything that is not a finite number (or a numeric string) is dropped instead of failing the mark.
private struct LenientNumbers: Decodable {
    let values: [String: Double]
    private struct Key: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }
    init(from decoder: Decoder) throws {
        var out: [String: Double] = [:]
        if let c = try? decoder.container(keyedBy: Key.self) {
            for key in c.allKeys.prefix(16) {
                if let n = try? c.decode(Double.self, forKey: key), n.isFinite { out[key.stringValue.lowercased()] = n }
                else if let t = try? c.decode(String.self, forKey: key), let n = Double(t), n.isFinite { out[key.stringValue.lowercased()] = n }
            }
        }
        values = out
    }
}

public enum MarkShorthand {
    /// The model sometimes folds the kind and the rect into one key: `{"do":"rect":[x,y,w,h]}` (seen in 2 of 44 policy-eval answers),
    /// which is not JSON. Rewrite it to `{"do":"rect","rect":[x,y,w,h]}` for the kinds that take a rect.
    public static func repair(_ text: String) -> String {
        guard text.contains("\":[") else { return text }
        return text.replacingOccurrences(of: #""do"\s*:\s*"(rect|card|marquee|capsule|fill|highlight)"\s*:\s*\["#,
                                         with: #""do":"$1","rect":["#, options: .regularExpression)
    }
}
