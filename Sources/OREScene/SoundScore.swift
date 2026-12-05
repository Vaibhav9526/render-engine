import Foundation

/// The general sound effects a drawing can use. Raw values are the file names of the bundled cues (`SoundCue` in the app).
public enum SfxCue: String, CaseIterable, Codable {
    case slideHard = "slide_hard"
    case slideSmooth = "slide_smooth"
    case thudHeavy = "thud_heavy"
    case clackWood = "clack_wood"
    case metalClink = "metal_clink"
    case waterDrip = "water_drip"
    case gearTickLoop = "gear_tick_loop"
    case airWhooshLoop = "air_whoosh_loop"
    case motorHumLoop = "motor_hum_loop"

    /// True for the cues that are made to loop; the rest are one-shots (a slide is played as a segment, looped over its length).
    public var isLoop: Bool { self == .gearTickLoop || self == .airWhooshLoop || self == .motorHumLoop }
    public var isSlide: Bool { self == .slideHard || self == .slideSmooth }

    public enum Parsed: Equatable { case silent, cue(SfxCue) }

    /// "none" and the nine cue names, in snake_case or camelCase, any case. Nil for anything else.
    public static func parse(_ text: String?) -> Parsed? {
        guard let text else { return nil }
        let flat = text.lowercased().filter { $0.isLetter || $0.isNumber }
        if flat == "none" { return .silent }
        return allCases.first { $0.rawValue.filter { $0 != "_" } == flat }.map { .cue($0) }
    }

    /// The canonical spelling of a hint ("none" or the snake_case name), or nil when it is not one.
    public static func canonical(_ text: String?) -> String? {
        switch parse(text) { case .silent?: return "none"; case .cue(let c)?: return c.rawValue; case nil: return nil }
    }
}

/// A deterministic plan of the general sound effects of a drawing, a pure function of the scene (no audio here). Times are on the
/// scene clock, the same audio-driven clock the pen and the stage follow. Everything is conservative on purpose:
/// base gains stay under `maxGain`, at most `maxLoops` loops or slides are audible at once, at most `maxOneShotsPerSecond`
/// one-shots in any second, and every effect drops 6 dB while the narrator speaks.
public struct SoundScore: Equatable {
    public static let maxGain = 0.40
    public static let maxLoops = 2
    public static let maxOneShotsPerSecond = 6
    public static let maxHintsPerStage = 8
    /// 6 dB below the base gain while a sentence plays; the duck eases in over `duckAttack` before it and out over `duckRelease` after it.
    public static let duckFactor = 0.5012
    public static let duckAttack = 0.10
    public static let duckRelease = 0.60
    /// Loops stop this long after the last sentence (the drawing may stay up until Escape, but a ticking gear must not).
    public static let tail = 1.5
    public static let minSegment = 0.25
    /// The stage eases its loops in over 0.4 s, so a loop is started that much after its part has grown in.
    public static let loopEase = 0.4
    public static let maxThuds = 3
    /// Rotation (degrees) or position change below this is not a move.
    public static let minTurn = 3.0

    public struct OneShot: Equatable {
        public var time: Double
        public var cue: SfxCue
        /// The level before ducking.
        public var gain: Double
        /// Why: the part (or mark) and the rule that made it.
        public var because: String
    }
    public struct Segment: Equatable {
        public var start: Double
        public var end: Double
        public var cue: SfxCue
        public var gain: Double
        public var because: String
        public var id: String { "\(cue.rawValue)@\(Int((start * 100).rounded()))" }
    }

    public private(set) var oneShots: [OneShot] = []
    public private(set) var segments: [Segment] = []
    /// When a sentence is spoken, on the scene clock.
    public private(set) var narration: [ClosedRange<Double>] = []
    public private(set) var horizon: Double = 0

    public var isEmpty: Bool { oneShots.isEmpty && segments.isEmpty }

    // MARK: Ducking

    /// 1 while no one speaks, `duckFactor` while a sentence plays, eased at both ends.
    public func duck(at time: Double) -> Double {
        var depth = 0.0
        for window in narration {
            let d: Double
            if time < window.lowerBound { d = max(0, 1 - (window.lowerBound - time) / Self.duckAttack) }
            else if time <= window.upperBound { d = 1 }
            else { d = max(0, 1 - (time - window.upperBound) / Self.duckRelease) }
            depth = max(depth, d)
            if depth >= 1 { break }
        }
        return 1 - (1 - Self.duckFactor) * depth
    }

    /// The level to play at: base gain times the duck at that moment.
    public func level(_ base: Double, at time: Double) -> Double { base * duck(at: time) }

    /// Slides and loops that sound at `time`.
    public func segments(at time: Double) -> [Segment] { segments.filter { $0.start <= time && time < $0.end } }

    // MARK: Building

    public init() {}

    public init(scene: InkScene) {
        var shots: [OneShot] = []
        var segs: [Segment] = []
        var t = 0.0
        let plan = (try? InkTimeline.plan(scene)) ?? []
        for (index, beat) in scene.beats.enumerated() {
            let natural = beat.marks.dropLast().reduce(0) { $0 + $1.advance } + (beat.marks.last?.duration ?? 0)
            let length = scene.lineDurations.flatMap { index < $0.count ? $0[index] : nil } ?? natural
            if !beat.say.trimmingCharacters(in: .whitespaces).isEmpty, length > 0 { narration.append(t...(t + length)) }
            t += length
        }
        horizon = t > 0 ? min(max(t, scene.answerEnd ?? 0), t + 30) + Self.tail : 0
        if let stage = scene.stage, horizon > 0, !Self.stageSilenced(scene) {
            Self.score(stage: stage, start: scene.stageStart ?? 0, horizon: horizon, shots: &shots, segments: &segs)
        }
        // A mark's own `sfx` hint: a cue at the moment it is drawn.
        for (mark, placement) in plan {
            guard mark.kind != "stage3d", case .cue(let cue)? = SfxCue.parse(mark.sfx) else { continue }
            if cue.isLoop || cue.isSlide {
                segs.append(Segment(start: placement.start, end: placement.start + max(placement.duration, 1.5), cue: cue, gain: 0.22, because: "mark \(mark.kind) hint"))
            } else {
                shots.append(OneShot(time: placement.start, cue: cue, gain: 0.26, because: "mark \(mark.kind) hint"))
            }
        }
        oneShots = Self.limited(shots, horizon: horizon)
        segments = Self.limited(segs)
    }

    private static func stageSilenced(_ scene: InkScene) -> Bool {
        scene.beats.flatMap(\.marks).contains { $0.kind == "stage3d" && SfxCue.parse($0.sfx) == .silent }
    }

    // MARK: Heuristics

    enum Material { case metal, stone, wood, smooth, unknown }

    static func material(_ part: StagePart) -> Material {
        let words = (part.mat ?? "").lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init)
        func has(_ list: [String]) -> Bool { words.contains { w in list.contains { w.hasPrefix($0) } } }
        if has(["steel", "alu", "titanium", "chrome", "brass", "gold", "copper", "iron", "metal", "silver", "bronze"]) { return .metal }
        if has(["stone", "ceramic", "concrete", "rock", "marble", "granite", "brick"]) { return .stone }
        if has(["wood", "oak", "pine", "timber"]) { return .wood }
        if has(["glass", "plastic", "water", "liquid", "ice", "rubber"]) { return .smooth }
        return .unknown
    }

    private static func words(_ part: StagePart) -> String { (part.name ?? "").lowercased() + " " + part.kind.lowercased() }
    private static func contains(_ text: String, _ tokens: [String]) -> Bool { tokens.contains { text.contains($0) } }

    static let gearWords = ["gear", "cog", "ratchet", "clock", "escapement", "sprocket", "pawl", "watch", "tick"]
    static let motorWords = ["motor", "rotor", "turbine", "shaft", "generator", "armature", "crank", "engine", "axle", "flywheel", "spindle"]
    static let fanWords = ["fan", "propeller", "prop", "blade", "impeller", "vane", "windmill"]
    static let leverWords = ["lever", "beam", "seesaw", "plank", "slider", "slide", "arm", "rod", "bar", "board", "drawer", "door", "lid",
                             "handle", "block", "sled", "cart", "ramp", "plunger", "piston"]
    static let heavyWords = ["anvil", "boulder", "rock", "stone", "weight", "slab", "ingot", "base", "block"]
    static let waterWords = ["water", "drop", "drip", "rain", "liquid", "splash", "fountain", "tear", "pond", "puddle"]
    static let notWater = ["lava", "magma", "fire", "ember", "ash", "spark", "smoke", "sound", "signal", "radio", "light", "shock"]
    static let beamKinds: Set<String> = ["box", "roundedbox", "rbox", "cyl", "cylinder", "capsule", "wedge", "piston"]

    static func spinCue(_ part: StagePart) -> SfxCue? {
        let w = words(part)
        if part.kind.lowercased() == "gear" || contains(w, gearWords) { return .gearTickLoop }
        if contains(w, motorWords) { return .motorHumLoop }
        if contains(w, fanWords) { return .airWhooshLoop }
        return nil
    }

    private static func size(_ part: StagePart) -> Float {
        if let box = StageRepair.approximateBounds(of: part) {
            let d = box.high - box.low
            return max(d.x, d.y, d.z)
        }
        let s = part.scale ?? SIMD3(repeating: 1)
        return max(abs(s.x), abs(s.y), abs(s.z))
    }

    private static func maxAbs(_ v: SIMD3<Float>) -> Double { Double(max(abs(v.x), abs(v.y), abs(v.z))) }
    private static func clamp(_ v: Double) -> Double { min(max(v, 0), 1) }

    private struct Move { var from: Double; var to: Double; var speed: Double; var stops: Bool }

    /// Pose keyframes and translate actions as moves on the scene clock. `speed` is degrees per second for turns; for translations
    /// it is world units per second times 15, so that both live on the same 0...45 scale.
    private static func moves(of part: StagePart, start: Double) -> [Move] {
        var found: [Move] = []
        if let pose = part.pose?.sorted(by: { $0.time < $1.time }), pose.count >= 2 {
            for i in 0..<(pose.count - 1) {
                let a = pose[i], b = pose[i + 1]
                let turn = maxAbs(b.rotation - a.rotation), dt = Double(b.time - a.time)
                guard turn >= minTurn, dt > 0.05 else { continue }
                let stops = i + 2 < pose.count ? maxAbs(pose[i + 2].rotation - b.rotation) < 1 : true
                found.append(Move(from: start + Double(a.time), to: start + Double(b.time), speed: turn / dt, stops: stops))
            }
        }
        for case let .move(at, position, duration) in part.actions ?? [] where duration > 0.05 {
            let d = position - (part.pos ?? .zero)
            let dist = Double((d.x * d.x + d.y * d.y + d.z * d.z).squareRoot())
            guard dist >= 0.05 else { continue }
            found.append(Move(from: start + Double(at), to: start + Double(at + duration), speed: dist / Double(duration) * 15, stops: true))
        }
        return found
    }

    private static func score(stage: StageScene, start: Double, horizon: Double, shots: inout [OneShot], segments: inout [Segment]) {
        var hints = 0
        var loopSegments: [SfxCue: Segment] = [:]
        let extent = Double(max(0.001, StageBuilder.extents(of: stage.parts).max()))
        var thuds: [(size: Double, shot: OneShot)] = []
        func addLoop(_ cue: SfxCue, from: Double, gain: Double, because: String) {
            guard from + minSegment < horizon else { return }
            let seg = Segment(start: from, end: horizon, cue: cue, gain: min(gain, maxGain), because: because)
            if let old = loopSegments[cue] {
                // One sound per kind for the whole model, not one per tooth or blade: the earliest start, the loudest level.
                loopSegments[cue] = Segment(start: min(old.start, seg.start), end: horizon, cue: cue, gain: max(old.gain, seg.gain),
                                            because: old.gain >= seg.gain ? old.because : because)
            } else { loopSegments[cue] = seg }
        }
        for (index, part) in stage.parts.enumerated() {
            let name = part.name ?? "part \(index + 1) (\(part.kind))"
            var hint: SfxCue.Parsed?
            if let raw = part.sfx, hints < maxHintsPerStage, let parsed = SfxCue.parse(raw) { hint = parsed; hints += 1 }
            if hint == .silent { continue }
            var hinted: SfxCue?
            if case .cue(let c)? = hint { hinted = c }
            let landed = start + StageEmitter.grownAt(index: index)
            let mat = material(part)
            let w = words(part)
            let moves = moves(of: part, start: start)
            let gearLike = spinCue(part) == .gearTickLoop

            // A lever, beam or slider that moves: a slide for the length of the move, a clack where it stops.
            if !moves.isEmpty, !gearLike, hinted != nil || contains(w, leverWords) || beamKinds.contains(part.kind.lowercased()) {
                let slide: SfxCue = hinted.flatMap { $0.isSlide || $0.isLoop ? $0 : nil } ?? (mat == .smooth ? .slideSmooth : .slideHard)
                let stop: SfxCue = hinted.flatMap { $0.isSlide || $0.isLoop ? nil : $0 } ?? ((mat == .metal || mat == .smooth) ? .metalClink : .clackWood)
                for m in moves {
                    let frac = clamp(m.speed / 45)
                    if m.to - m.from >= minSegment, hinted.map({ $0.isSlide || $0.isLoop }) ?? true {
                        segments.append(Segment(start: m.from, end: min(m.to, m.from + 6), cue: slide, gain: min(0.10 + 0.25 * frac, maxGain),
                                                because: "\(name) moves (speed \(Int(m.speed.rounded())))"))
                    }
                    if m.stops, m.speed >= 4, m.to < horizon, !(hinted?.isLoop ?? false) {
                        shots.append(OneShot(time: m.to, cue: stop, gain: min(0.16 + 0.16 * frac, maxGain), because: "\(name) stops"))
                    }
                }
            } else if let hinted, moves.isEmpty, !(part.loops?.isEmpty == false) {
                // A hint on a part that does not move: the cue when the part lands (a loop starts after its ease-in).
                if hinted.isLoop { addLoop(hinted, from: landed + loopEase, gain: 0.2, because: "\(name) sfx hint") }
                else { shots.append(OneShot(time: landed, cue: hinted, gain: 0.26, because: "\(name) sfx hint")) }
            }

            // A heavy, large part set down.
            if hinted == nil || hinted == .thudHeavy, moves.isEmpty, part.parent == nil {
                let big = Double(size(part))
                let heavy = mat == .metal || mat == .stone || mat == .wood || (mat == .unknown && contains(w, heavyWords))
                if hinted == .thudHeavy || (heavy && big >= 1.0 && big >= 0.45 * extent) {
                    thuds.append((big, OneShot(time: landed, cue: .thudHeavy, gain: min(0.22 + 0.18 * clamp(big / extent), maxGain),
                                               because: "\(name) lands (heavy, large)")))
                }
            }

            // Looping motions.
            for loop in part.loops ?? [] {
                let period = max(loop.period ?? (loop.type == "ripple" ? 2.4 : loop.type == "spin" ? 4 : 2.5), 0.2)
                switch loop.type {
                case "spin":
                    let cue = hinted.map { $0.isLoop ? $0 : nil } ?? spinCue(part)
                    if let cue {
                        addLoop(cue, from: landed + loopEase, gain: 0.12 + 0.18 * clamp((1 / period) / 2),
                                because: "\(name) spins, period \(String(format: "%.1f", period)) s")
                    }
                case "ripple", "flow":
                    guard hinted == nil || hinted == .waterDrip else { continue }
                    let text = w + " " + (part.mat ?? "").lowercased()
                    let wet = loop.type == "ripple" ? !contains(text, notWater) : (contains(text, waterWords) && !contains(text, notWater))
                    guard wet || hinted == .waterDrip else { continue }
                    // The impact: a ripple is born, and a falling drop lands, at a fixed fraction of its cycle.
                    let mark = loop.type == "ripple" ? (loop.from ?? 0) : (loop.to ?? 1)
                    var offset = (mark - (loop.phase ?? 0)).truncatingRemainder(dividingBy: 1)
                    if offset < 0 { offset += 1 }
                    var at = landed + offset * period
                    var count = 0
                    while at < horizon, count < 200 {
                        if at >= landed + 0.05 {
                            shots.append(OneShot(time: at, cue: .waterDrip, gain: loop.type == "flow" ? 0.26 : 0.20, because: "\(name) \(loop.type) impact"))
                        }
                        at += period
                        count += 1
                    }
                default: break
                }
            }
        }
        shots += thuds.sorted { $0.size > $1.size }.prefix(maxThuds).map(\.shot)
        segments += loopSegments.values.sorted { $0.cue.rawValue < $1.cue.rawValue }
    }

    // MARK: Limits

    /// Drops one-shots beyond the horizon, merges near-duplicates of a cue (within 0.15 s, the louder stays), and keeps at most
    /// `maxOneShotsPerSecond` in any second (earlier events win).
    static func limited(_ shots: [OneShot], horizon: Double) -> [OneShot] {
        let sorted = shots.filter { $0.time >= 0 && $0.time < horizon }
            .sorted { ($0.time, $0.cue.rawValue) < ($1.time, $1.cue.rawValue) }
        var merged: [OneShot] = []
        for s in sorted {
            if let i = merged.lastIndex(where: { $0.cue == s.cue && s.time - $0.time < 0.15 }) {
                if s.gain > merged[i].gain { merged[i].gain = s.gain; merged[i].because = s.because }
                continue
            }
            merged.append(s)
        }
        var kept: [OneShot] = []
        for s in merged where kept.reversed().prefix(while: { s.time - $0.time < 1 }).count < maxOneShotsPerSecond { kept.append(s) }
        return kept
    }

    /// Keeps the loudest segments such that never more than `maxLoops` overlap (ties: the earlier one).
    static func limited(_ segs: [Segment]) -> [Segment] {
        let ranked = segs.filter { $0.end - $0.start >= minSegment }
            .sorted { $0.gain != $1.gain ? $0.gain > $1.gain : ($0.start, $0.cue.rawValue) < ($1.start, $1.cue.rawValue) }
        var kept: [Segment] = []
        for s in ranked {
            let probes = [s.start] + kept.map(\.start).filter { $0 > s.start && $0 < s.end }
            if probes.allSatisfy({ p in kept.filter { $0.start <= p && p < $0.end }.count < maxLoops }) { kept.append(s) }
        }
        return kept.sorted { ($0.start, $0.cue.rawValue) < ($1.start, $1.cue.rawValue) }
    }
}
