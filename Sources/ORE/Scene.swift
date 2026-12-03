import Foundation
import ORECursor
import simd

/// A scene is a list of narration beats. Each beat owns the marks drawn while it is spoken.
public struct Scene: Codable {
    public var canvas: [Double]?
    public var beats: [Beat]

    public var canvasSize: SIMD2<Float> {
        let c = canvas ?? [1280, 720]
        return SIMD2(Float(c[0]), Float(c[1]))
    }

    public init(canvas: [Double]? = nil, beats: [Beat]) {
        self.canvas = canvas
        self.beats = beats
    }

    public static func load(_ url: URL) throws -> Scene {
        try JSONDecoder().decode(Scene.self, from: Data(contentsOf: url))
    }
}

public struct Beat: Codable {
    public var say: String
    public var marks: [Mark]

    public init(say: String, marks: [Mark]) {
        self.say = say
        self.marks = marks
    }

    public var words: [String] {
        say.split(whereSeparator: { $0.isWhitespace }).map(String.init)
    }
}

/// One drawable thing. `do` selects the kind; the other fields are read by whichever kinds need them.
public struct Mark: Codable {
    public var `do`: String
    public var pts: [[Double]]?
    public var at: [Double]?
    /// For a point in a numbered screenshot. Ordinary marks use canvas coordinates in `at`.
    public var screenPoint: ScreenPointTag?
    public var r: Double?
    public var rx: Double?
    public var ry: Double?
    public var w: Double?
    public var h: Double?
    public var text: String?
    public var font: String?
    public var size: Double?
    public var color: String?
    public var alpha: Double?
    public var taper: Bool?
    public var wobble: Double?
    /// A contrasting outline so ink reads on any background (default on for strokes).
    public var halo: Bool?
    public var seed: UInt64?
    /// Do not start before the spoken word with this index.
    public var atWord: Int?
    public var rect: [Double]?
    public var parts: [Part3D]?
    public var camera: Camera3D?
    public var board: PaperBoard?
    public var tint: PaperTint?
    public var tool: InkTool?
    public var wash: Bool?
    public var outline: String?
    public var underlay: Bool?
    public var surface: InkSurface?
    /// Stage identifier on stage3d, or target stage on a motion or label mark.
    public var stageID: String?
    public var partID: Int?
    public var motion: Motion3D?
    public var anchor: [Double]?
    public var side: LabelSide3D?
    /// Packed 14-float pose records for tick3d.
    public var tick: [Float]?

    public init(do kind: String) { self.do = kind }
}

public struct Part3D: Codable {
    public var kind: String

    public init(kind: String) { self.kind = kind }
    public var pos: [Double]?
    public var scale: [Double]?
    public var rot: [Double]?
    public var color: String?
    /// Radians per second around each axis.
    public var spin: [Double]?
    /// Seconds after the stage starts before this part pops in.
    public var delay: Double?
    public var bob: Double?
    public var id: Int?
    public var parent: Int?
}

public struct Camera3D: Codable {
    public var distance: Double?
    public var height: Double?
    /// Orbit speed in radians per second.
    public var orbit: Double?
    public var fov: Double?
}

public struct RGBA {
    public var r: Float, g: Float, b: Float, a: Float
    public static let ink = RGBA(r: 0.10, g: 0.10, b: 0.12, a: 1)

    public init(r: Float, g: Float, b: Float, a: Float) {
        self.r = r; self.g = g; self.b = b; self.a = a
    }

    public init(hex: String?, fallback: RGBA = .ink) {
        guard var s = hex?.trimmingCharacters(in: .whitespaces), s.hasPrefix("#") else {
            self = fallback
            return
        }
        s.removeFirst()
        guard s.count == 6 || s.count == 8, let v = UInt64(s, radix: 16) else {
            self = fallback
            return
        }
        let hasAlpha = s.count == 8
        let shift: UInt64 = hasAlpha ? 8 : 0
        r = Float((v >> (16 + shift)) & 0xFF) / 255
        g = Float((v >> (8 + shift)) & 0xFF) / 255
        b = Float((v >> shift) & 0xFF) / 255
        a = hasAlpha ? Float(v & 0xFF) / 255 : 1
    }

    public var simd: SIMD4<Float> { SIMD4(r, g, b, a) }
}
