import CoreGraphics
import Foundation

/// One thing the pen draws. Kept minimal on purpose; the renderer interprets `kind`.
public struct Mark: Codable, Equatable {
    public var kind: String
    public var text: String?
    public var at: CGPoint?
    public var points: [CGPoint]?
    public var rect: CGRect?
    public var width: Double?
    public var height: Double?
    public var radius: Double?
    public var radiusX: Double?
    public var radiusY: Double?
    public var size: Double?
    public var color: String?
    public var tint: String?
    public var board: String?
    public var style: String?
    public var cardID: String?
    public var tool: String?
    public var dash: Bool?
    /// A capsule is drawn around its rect grown by this many points on every side (default 0).
    public var pad: Double?
    /// Move the dash pattern after the stroke appears. Rings and marquees animate by default.
    public var animate: Bool?
    public var font: String?
    public var alpha: Double?
    public var halo: Bool?
    public var number: Int?
    /// A fallback part anchor for snapshots with a pre-rendered 3D backdrop.
    public var anchor: CGPoint?
    public var stageID: String?
    public var partID: Int?
    /// When the model names a part ("rod") instead of numbering it, the name; resolved to a part number when the scene is built.
    public var partName: String?
    /// Optional sound hint for this mark: a general cue name, or "none" to silence (on a stage3d mark: its whole stage).
    public var sfx: String?
    public var parts: [StagePartMotion]?
    public var camera: StageCamera?
    public var motion: StageMotion?
    /// Particle emitters of a stage3d mark.
    public var emitters: [StageEmitter]?
    public var side: String?
    /// For screen cues, `at` stays empty and the original screenshot coordinate is kept here.
    public var screenPoint: ScreenshotPoint?
    /// Global bottom-left display coordinates, when the capture geometry is available.
    public var screenLocation: CGPoint?
    /// Natural drawing time at pace 1.0, and the pause before the next mark starts, in seconds.
    public var duration: Double
    public var advance: Double
    public init(kind: String, text: String? = nil, duration: Double, advance: Double) {
        self.kind = kind; self.text = text; self.duration = duration; self.advance = advance
    }
}

public struct StagePartMotion: Codable, Equatable {
    public var kind: String
    public var id: Int?
    /// The model's name for the part when it used a string id.
    public var name: String?
    public var pos: [Double]?
    public var attach: String?
    public var scale: [Double]?
    public var rot: [Double]?
    public var mat: String?
    public var color: String?
    public var pose: [StagePose]?
    public var parent: Int?
    /// The parent given by name ("parent":"crankshaft"); resolved when the stage is built. The prompt asks for names.
    public var parentName: String?
    public var spin: [Double]?
    public var delay: Double?
    /// Which beat after the stage's first beat builds this part: 0 (or none) with the stage, 1 in the next beat, and so on.
    public var step: Int?
    public var bob: Double?
    /// Physical parameters (r, h, size, profile, around, copies, cut ...), read from the same flat JSON object.
    public var shape: StageShape?
    /// Looping motions (spin, bob, pulse, flow, ripple) that run once the part has grown in.
    public var loop: [StagePartLoop]?
    /// Optional sound hint: a general cue name, or "none" to keep this part silent. Overrides the sound heuristics.
    public var sfx: String?
    /// "x", "z" or ["x","z"]: the part is also built mirrored across the model's centre plane (x = 0, z = 0), the other side of a pair.
    public var mirror: [String]?
    /// "from"/"to" given as an earlier part instead of coordinates: "crankPin", "hub:top" (a face's centre) or
    /// ["rearHub", 0, 0, 0.34] (plus an offset). The builder turns them into points, so a rod, strut or tube meets its joint exactly.
    public var fromRef: PartPointRef?
    public var toRef: PartPointRef?
    /// "slide":"y" (or "x", "-z", [x,y,z]): the part is a slider that the rods linked to it push along that axis.
    public var slide: [Double]?
    /// "meshWith":"gearA": this gear is turned by gearA's teeth. "beltFrom":"pulleyA": turned by a belt or chain from pulleyA.
    public var meshWith: String?
    public var beltFrom: String?

    private enum CodingKeys: String, CodingKey { case kind, id, name, pos, attach, scale, rot, mat, color, pose, parent, spin, delay, bob, shape, loop, sfx, step, mirror }
    private enum EndpointKeys: String, CodingKey { case from, to, slide, meshWith, beltFrom }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decode(String.self, forKey: .kind)
        // Models number parts or name them; accept both.
        if let number = try? c.decodeIfPresent(Int.self, forKey: .id) { id = number }
        else if let text = try? c.decodeIfPresent(String.self, forKey: .id) { id = Int(text); name = Int(text) == nil ? text : nil }
        if name == nil { name = try? c.decodeIfPresent(String.self, forKey: .name) }
        attach = try? c.decodeIfPresent(String.self, forKey: .attach)
        pos = try? c.decodeIfPresent([Double].self, forKey: .pos)
        scale = try? c.decodeIfPresent([Double].self, forKey: .scale)
        rot = try? c.decodeIfPresent([Double].self, forKey: .rot)
        mat = try? c.decodeIfPresent(String.self, forKey: .mat)
        color = try? c.decodeIfPresent(String.self, forKey: .color)
        pose = try? c.decodeIfPresent([StagePose].self, forKey: .pose)
        parent = try? c.decodeIfPresent(Int.self, forKey: .parent)
        if parent == nil, let text = try? c.decodeIfPresent(String.self, forKey: .parent) { parent = Int(text); parentName = Int(text) == nil ? text : nil }
        spin = try? c.decodeIfPresent([Double].self, forKey: .spin)
        delay = try? c.decodeIfPresent(Double.self, forKey: .delay)
        step = try? c.decodeIfPresent(Int.self, forKey: .step)
        bob = try? c.decodeIfPresent(Double.self, forKey: .bob)
        loop = try? c.decodeIfPresent([StagePartLoop].self, forKey: .loop)
        sfx = try? c.decodeIfPresent(String.self, forKey: .sfx)
        if let one = try? c.decodeIfPresent(String.self, forKey: .mirror) { mirror = [one] }
        else { mirror = try? c.decodeIfPresent([String].self, forKey: .mirror) }
        if let ends = try? decoder.container(keyedBy: EndpointKeys.self) {
            meshWith = try? ends.decodeIfPresent(String.self, forKey: .meshWith)
            beltFrom = try? ends.decodeIfPresent(String.self, forKey: .beltFrom)
            fromRef = try? ends.decodeIfPresent(PartPointRef.self, forKey: .from)
            toRef = try? ends.decodeIfPresent(PartPointRef.self, forKey: .to)
            if let v = try? ends.decodeIfPresent([Double].self, forKey: .slide), v.count == 3, v.allSatisfy(\.isFinite) { slide = v }
            else if let s = try? ends.decodeIfPresent(String.self, forKey: .slide) {
                let t = s.lowercased().trimmingCharacters(in: .whitespaces)
                let sign: Double = t.hasPrefix("-") ? -1 : 1
                slide = ["x": [sign, 0, 0], "y": [0, sign, 0], "z": [0, 0, sign]][t.trimmingCharacters(in: CharacterSet(charactersIn: "+-"))]
            }
        }
        let flat = try? StageShape(from: decoder)
        shape = ((try? c.decodeIfPresent(StageShape.self, forKey: .shape)) ?? nil) ?? (flat.flatMap { $0.isEmpty ? nil : $0 })
        if shape == nil, ["ovoid", "blade", "cushion"].contains(kind) {
            shape = StageShape()
            shape?.size = [1, 1, kind == "blade" ? 0.15 : 1]
        }
    }
}

/// A point on an earlier part: its name with an optional face ("hub" or "hub:top") and an optional offset in world units.
/// Decodes from "hub:top" or ["hub:top", dx, dy, dz]; plain coordinates ([x, y, z]) are not a reference and fail to decode here.
public struct PartPointRef: Codable, Equatable {
    public var name: String
    public var offset: [Double]

    public init(name: String, offset: [Double] = [0, 0, 0]) { self.name = name; self.offset = offset }

    public init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(), let text = try? single.decode(String.self) {
            name = text; offset = [0, 0, 0]; return
        }
        var list = try decoder.unkeyedContainer()
        name = try list.decode(String.self)
        var values: [Double] = []
        while !list.isAtEnd, values.count < 3, let v = try? list.decode(Double.self), v.isFinite { values.append(v) }
        offset = values + Array(repeating: 0, count: 3 - values.count)
    }

    public func encode(to encoder: Encoder) throws {
        var list = encoder.unkeyedContainer()
        try list.encode(name)
        for v in offset { try list.encode(v) }
    }
}

public struct StageCamera: Codable, Equatable {
    public var distance: Double?
    public var height: Double?
    public var orbit: Double?
    /// Fit the sheet to the model, with the particle plume allowed to extend into its margins.
    public var fitModel: Bool?
}

public struct StageMotion: Codable, Equatable {
    public var axis: [Double]?
    public var period: Double?
    public var amplitude: Double?
    public var position: [Double]?
    public var duration: Double?
    public var turn: Double?
    public var tilt: Double?
    public var zoom: Double?
}

/// One spoken sentence and the marks drawn while it is spoken. Marks are never pinned to words.
public struct Beat: Codable, Equatable {
    public var say: String
    public var marks: [Mark]
    public init(say: String, marks: [Mark]) { self.say = say; self.marks = marks }
}

/// Next-step pills. A `suggest` mark ({"do":"suggest","text":"Show both airflow paths"}) is not drawn: it is a follow-up
/// question the person can tap once the answer ends. Beats are split into what the renderer draws and what the pills show.
public enum NextSteps {
    public static let kind = "suggest"
    public static let limit = 4

    public static func split(_ beat: Beat) -> (drawn: Beat, suggestions: [String]) {
        let tips = beat.marks.filter { $0.kind == kind }.compactMap { $0.text }
        guard !tips.isEmpty else { return (beat, []) }
        return (Beat(say: beat.say, marks: beat.marks.filter { $0.kind != kind }), tips)
    }

    /// Generic follow-ups used when the model wrote none, so every answer still offers a next step.
    public static func fallback(for question: String) -> [String] {
        let topic = question.trimmingCharacters(in: .whitespacesAndNewlines)
        var tips = ["Explain it step by step", "Show it from another angle", "Quiz me on this"]
        if topic.lowercased().contains(" vs ") || topic.lowercased().contains("differ") { tips[1] = "Which one should I pick?" }
        return tips
    }

    /// Adds `new` to `existing` without duplicates (ignoring case) and never beyond `limit`.
    public static func merged(_ existing: [String], _ new: [String]) -> [String] {
        var result = existing
        for tip in new where result.count < limit {
            let trimmed = tip.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, !result.contains(where: { $0.caseInsensitiveCompare(trimmed) == .orderedSame }) { result.append(trimmed) }
        }
        return result
    }
}

extension StagePartMotion {
    /// A part written in code (the decoder-based init is for the model's JSON).
    public init(kind: String, name: String?, pos: [Double]? = nil, rot: [Double]? = nil, mat: String? = nil, color: String? = nil, shape: StageShape? = nil) {
        self.kind = kind
        self.name = name
        self.pos = pos
        self.rot = rot
        self.mat = mat
        self.color = color
        self.shape = shape
    }
}
