import CoreGraphics

/// A standalone 3D figure. Coordinates use a right-handed, y-up coordinate system.
public struct StageScene: Codable, Equatable {
    public var width: Int?
    public var height: Int?
    /// Optional top-left canvas rect in points for an embedded stage.
    public var rect: CGRect?
    /// Identifies the window card that clips this stage. With no ID, the rect centre selects the card.
    public var cardID: String?
    /// Optional orbit rate in radians per second. Zero holds the opening view.
    public var orbit: Float?
    /// Camera elevation in degrees. The renderer derives distance and clip planes from model bounds.
    public var elevation: Float?
    /// A model-authored sheet uses the rect as a placement hint and fits the mesh to the canvas.
    public var fitSheet: Bool?
    /// Derive the camera fit from the mesh and its motion. Emitters still extend the depth range.
    public var fitModel: Bool?
    public var title: String?
    /// No window card or white sheet: the model floats straight on the screen (the product's look). `backing` ("light" or "dark")
    /// puts a solid backdrop behind it when the model would disappear into the screen it sits on.
    public var frameless: Bool?
    public var backing: String?
    public var parts: [StagePart]
    /// Particle emitters (sparks, smoke, spray). At most `StageEmitter.maxPerStage`.
    public var emitters: [StageEmitter]?

    public init(width: Int? = nil, height: Int? = nil, rect: CGRect? = nil, cardID: String? = nil, orbit: Float? = nil, elevation: Float? = nil,
                fitSheet: Bool? = nil, title: String? = nil, parts: [StagePart]) {
        self.width = width
        self.height = height
        self.rect = rect
        self.cardID = cardID
        self.orbit = orbit
        self.elevation = elevation
        self.fitSheet = fitSheet
        self.title = title
        self.parts = parts
    }
}

public struct StagePart: Codable, Equatable {
    public var kind: String
    /// Translation, nonzero scale and Euler angles in degrees, respectively.
    public var pos: SIMD3<Float>?
    public var scale: SIMD3<Float>?
    public var rot: SIMD3<Float>?
    /// A material preset, colour name, or a preset tinted with `preset:colour`.
    public var mat: String?
    /// Relative Euler rotations over the stage clock, in strictly increasing time order.
    public var pose: [StagePose]?
    /// One-based index of an earlier part. Position remains in stage coordinates at rest.
    public var parent: Int?
    public var actions: [StagePartAction]?
    /// A real-tone name or six-digit hex. Overrides any tint in `mat`.
    public var color: String?
    public var roughness: Float?
    public var metalness: Float?
    public var clearcoat: Float?
    public var opacity: Float?
    /// Physical parameters (size, radius, profile, copies, cut ...). With none, the part is the legacy unit shape sized by `scale`.
    public var shape: StageShape?
    /// Continuous motions that loop for as long as the stage is shown, starting when the part has grown in.
    public var loops: [StagePartLoop]?
    /// Build-up beat (see StagePartMotion.step) and the stage second the part starts growing (see StageSchedule).
    public var step: Int?
    public var appearAt: Double?
    /// The model's name for the part and its optional sound hint (a cue name or "none"); only the sound score reads them.
    public var name: String?
    public var sfx: String?
    /// A slider (a piston, a plunger): it moves only along this axis, as far as the rods linked to it need to keep their length.
    public var slide: SIMD3<Float>?
    /// A rod between two earlier parts, re-placed every frame between their current points, so a linkage moves as one.
    public var link: StageLink?
    /// Turned by an earlier part instead of by a loop of its own: meshed teeth (opposite way, by the tooth ratio) or a belt or chain
    /// (same way, by the radius ratio).
    public var drive: StageDrive?

    public init(kind: String, pos: SIMD3<Float>? = nil, scale: SIMD3<Float>? = nil,
                rot: SIMD3<Float>? = nil, mat: String? = nil, color: String? = nil,
                roughness: Float? = nil, metalness: Float? = nil, clearcoat: Float? = nil,
                opacity: Float? = nil, pose: [StagePose]? = nil, parent: Int? = nil,
                actions: [StagePartAction]? = nil, shape: StageShape? = nil) {
        self.shape = shape
        self.kind = kind
        self.pos = pos
        self.scale = scale
        self.rot = rot
        self.mat = mat
        self.color = color
        self.roughness = roughness
        self.metalness = metalness
        self.clearcoat = clearcoat
        self.opacity = opacity
        self.pose = pose
        self.parent = parent
        self.actions = actions
    }
}

/// The two parts a rod joins (one-based, like `parent`) and the rest-pose world points it meets on each.
public struct StageLink: Codable, Equatable {
    public var from: Int
    public var to: Int
    public var fromPoint: SIMD3<Float>
    public var toPoint: SIMD3<Float>

    public init(from: Int, to: Int, fromPoint: SIMD3<Float>, toPoint: SIMD3<Float>) {
        self.from = from; self.to = to; self.fromPoint = fromPoint; self.toPoint = toPoint
    }
}

/// The earlier part (one-based) that turns this one, and how: "mesh" (gear teeth) or "belt" (a belt or chain round both).
public struct StageDrive: Codable, Equatable {
    public var from: Int
    public var kind: String

    public init(from: Int, kind: String) { self.from = from; self.kind = kind }
}

public struct StagePose: Codable, Equatable {
    public var time: Float
    public var rotation: SIMD3<Float>

    public init(time: Float, rotation: SIMD3<Float>) {
        self.time = time
        self.rotation = rotation
    }
}

/// Timeline actions use local stage time and stay active until replaced by another action of the same kind.
public enum StagePartAction: Codable, Equatable {
    case spin(start: Float, axis: SIMD3<Float>, period: Float)
    case bob(start: Float, axis: SIMD3<Float>, period: Float, amplitude: Float)
    case move(start: Float, position: SIMD3<Float>, duration: Float)
}

/// One looping motion of a part. `type` is spin, bob, pulse, flow or ripple. All times are seconds on the stage clock (the same
/// clock as the audio-driven timeline); a loop starts when its part has finished growing in, never later than that.
public struct StagePartLoop: Codable, Equatable {
    public static let maxPerPart = 4
    public static let types: Set<String> = ["spin", "bob", "pulse", "flow", "ripple", "swing"]
    public var type: String
    /// Unit direction of a spin or bob ("x", "y", "z" or [x,y,z] in the wire format; stored as a vector).
    public var axis: [Double]?
    /// Seconds per cycle, 0.2...60.
    public var period: Double?
    /// bob: distance in world units; swing: peak angle in DEGREES either side of rest; pulse: scale change (0.15 = plus and minus 15 percent); ripple: final radius factor.
    public var amp: Double?
    /// Offset into the cycle, 0...1.
    public var phase: Double?
    /// flow: the polyline in world units the part travels along (2...12 points).
    public var path: [[Double]]?
    /// The part is only visible and moving from this fraction of the cycle to that one (flow, ripple). Defaults 0 to 1.
    public var from: Double?
    public var to: Double?
    /// flow: accelerate like a falling body instead of constant speed.
    public var fall: Bool?
    /// flow, ripple: copies spread over the cycle (1...6), each a separate part with its own phase.
    public var count: Int?

    public init(type: String, axis: [Double]? = nil, period: Double? = nil, amp: Double? = nil, phase: Double? = nil,
                path: [[Double]]? = nil, from: Double? = nil, to: Double? = nil, fall: Bool? = nil, count: Int? = nil) {
        self.type = type; self.axis = axis; self.period = period; self.amp = amp; self.phase = phase
        self.path = path; self.from = from; self.to = to; self.fall = fall; self.count = count
    }

    private enum CodingKeys: String, CodingKey { case type, axis, period, amp, phase, path, from, to, fall, count }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        type = (try c.decode(String.self, forKey: .type)).lowercased()
        if let letter = try? c.decodeIfPresent(String.self, forKey: .axis) {
            switch letter.lowercased() {
            case "x": axis = [1, 0, 0]
            case "y": axis = [0, 1, 0]
            case "z": axis = [0, 0, 1]
            default: axis = nil
            }
        } else { axis = try? c.decodeIfPresent([Double].self, forKey: .axis) }
        period = try? c.decodeIfPresent(Double.self, forKey: .period)
        amp = try? c.decodeIfPresent(Double.self, forKey: .amp)
        phase = try? c.decodeIfPresent(Double.self, forKey: .phase)
        path = try? c.decodeIfPresent([[Double]].self, forKey: .path)
        from = try? c.decodeIfPresent(Double.self, forKey: .from)
        to = try? c.decodeIfPresent(Double.self, forKey: .to)
        fall = try? c.decodeIfPresent(Bool.self, forKey: .fall)
        count = try? c.decodeIfPresent(Int.self, forKey: .count)
    }

    /// Nil when every field is in range; otherwise why not. Used by the validator and the renderer alike.
    public var problem: String? {
        guard Self.types.contains(type) else { return "unknown loop type \(type)" }
        if let period, !(0.2...60).contains(period) { return "loop period must be 0.2...60 seconds" }
        if let amp, !(amp.isFinite && abs(amp) <= (type == "swing" ? 90 : 10)) { return "loop amp out of range" }
        if let phase, !(0...1).contains(phase) { return "loop phase must be 0...1" }
        if let axis, !(axis.count == 3 && axis.allSatisfy { $0.isFinite && abs($0) <= 1000 } && axis.contains { $0 != 0 }) { return "loop axis needs 3 numbers" }
        let lo = from ?? 0, hi = to ?? 1
        if !(0...1).contains(lo) || !(0...1).contains(hi) || hi - lo < 0.02 { return "loop from/to must be inside 0...1" }
        if let count, !(1...6).contains(count) { return "loop count must be 1...6" }
        if type == "flow" {
            guard let path, (2...12).contains(path.count),
                  path.allSatisfy({ $0.count == 3 && $0.allSatisfy { $0.isFinite && abs($0) <= 1000 } }) else { return "flow needs a path of 2...12 [x,y,z] points" }
        }
        return nil
    }
}

/// A deterministic particle emitter: a pure function of the stage clock, so it stays in sync with the audio timeline, can be
/// sampled at any time and stops when the stage does. World units, y up.
public struct StageEmitter: Codable, Equatable {
    public static let maxPerStage = 3
    public static let maxParticles = 300
    public var name: String?
    public var pos: [Double]
    /// Mean direction (default up) and half-angle of the spray in degrees.
    public var dir: [Double]?
    public var spread: Double?
    /// Spawn disc radius around `pos`.
    public var radius: Double?
    /// Launch speed range [min, max], units per second.
    public var speed: [Double]?
    public var life: Double
    /// Particles per second; the live count is rate * life, capped by `max` (at most 300).
    public var rate: Double
    public var max: Int?
    /// Acceleration along y (negative falls); drag slows particles (per second).
    public var gravity: Double?
    public var drag: Double?
    /// Size at birth and at death, in world units.
    public var size: [Double]?
    /// Colours at birth and death, "#rrggbb".
    public var color: [String]?
    public var alpha: [Double]?
    /// Additive glow (sparks, fire) instead of ordinary smoke blending.
    public var glow: Bool?
    /// The part (by name) the emitter waits for: it starts once that part has grown in. Resolved to `start` by the stage builder.
    public var after: String?
    /// Stage seconds at which the emitter starts.
    public var start: Double?
    public var seed: Int?
    /// If set, spawn a short burst every period (seconds) instead of a continuous spray.
    public var period: Double?

    public init(pos: [Double], life: Double, rate: Double) { self.pos = pos; self.life = life; self.rate = rate }

    public var problem: String? {
        func ok(_ v: [Double]?, count: Int, range: ClosedRange<Double>) -> Bool {
            guard let v else { return true }
            return v.count == count && v.allSatisfy { range.contains($0) }
        }
        guard ok(pos, count: 3, range: -1000...1000) else { return "emitter pos needs 3 numbers" }
        guard (0.2...6).contains(life) else { return "emitter life must be 0.2...6 seconds" }
        guard (0.5...400).contains(rate) else { return "emitter rate must be 0.5...400 per second" }
        guard ok(dir, count: 3, range: -1000...1000), dir.map({ $0.contains { $0 != 0 } }) ?? true else { return "emitter dir needs 3 numbers" }
        guard (spread ?? 0) >= 0, (spread ?? 0) <= 180 else { return "emitter spread must be 0...180 degrees" }
        guard (radius ?? 0) >= 0, (radius ?? 0) <= 20 else { return "emitter radius must be 0...20" }
        guard ok(speed, count: 2, range: 0...50), (speed.map { $0[0] <= $0[1] } ?? true) else { return "emitter speed is [min,max] within 0...50" }
        guard (-50...50).contains(gravity ?? 0), (0...20).contains(drag ?? 0) else { return "emitter gravity or drag out of range" }
        guard ok(size, count: 2, range: 0.001...5) else { return "emitter size is [start,end] within 0.001...5" }
        guard ok(alpha, count: 2, range: 0...1) else { return "emitter alpha is [start,end] within 0...1" }
        if let color, !(color.count == 2 && color.allSatisfy { Self.hex($0) != nil }) {
            return "emitter color is two rrggbb hex values"
        }
        if let start, !(0...3600).contains(start) { return "emitter start out of range" }
        if let period, !(life...60).contains(period) { return "emitter period must be between life and 60 seconds" }
        return nil
    }

    /// "ffe08a" or "#ffe08a" as "#ffe08a"; nil when it is not six hex digits.
    public static func hex(_ text: String) -> String? {
        let digits = text.hasPrefix("#") ? String(text.dropFirst()) : text
        guard digits.count == 6, UInt32(digits, radix: 16) != nil else { return nil }
        return "#" + digits
    }

    /// The number of live particles: rate times life, at least 1, never above `max` or 300.
    public var particleCount: Int {
        Swift.max(1, Swift.min(Swift.min(max ?? Self.maxParticles, Self.maxParticles), Int((rate * life).rounded(.up))))
    }
}

extension StageEmitter {
    /// Stage seconds at which part `index` (0 based) has finished growing in: the same numbers as `StageEntry.partGrown` in the
    /// renderer (a test keeps them equal). Emitters and loops wait for this.
    public static func grownAt(index: Int) -> Double { StageSchedule.start(index: index) + 0.65 }
}

/// When each part of the current stage starts growing in. Parts built up beat by beat ("step") have their own start; every other
/// part keeps the quick staggered pop-in. The scene is authoritative: the renderer sets this when it builds a stage.
public enum StageSchedule {
    /// An offscreen renderer must never overwrite the live guide and animation clock.
    @TaskLocal public static var preview: [Double?]?
    nonisolated(unsafe) public static var appear: [Double?] = []
    public static let advance = 0.12

    public static func use(parts: [StagePart]) {
        guard preview == nil else { return }
        appear = parts.contains { $0.appearAt != nil } ? parts.map(\.appearAt) : []
    }

    /// Stage seconds at which part `index` (0 based) starts growing.
    public static func start(index: Int) -> Double {
        let times = preview ?? appear
        if index >= 0, index < times.count, let at = times[index] { return at }
        return Double(index + 1) * advance
    }
}
