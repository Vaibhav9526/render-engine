import Foundation

public enum CompanionActivity { case idle, listening, thinking, speaking }

public enum CompanionColor: UInt32 {
    case amber = 0xE8A33A
    case blue = 0x2F6BFF
    case electricBlue = 0x3380FF
    case red = 0xFF4C4C
    case yellow = 0xD4A017
    case green = 0x26C281

    public static func choose(luminance: Double?, isTeal: Bool = false) -> Self {
        guard let luminance, luminance.isFinite else { return .blue }
        return luminance < 0.53 || isTeal ? .amber : .blue
    }
}

public struct CompanionMotion {
    public struct Target {
        public let beat: Int
        public let entry: CGPoint
        public let tip: CGPoint
        /// For authored ink and model cues, the tip is in screen coordinates and never follows the mouse.
        public let precise: Bool

        public init(beat: Int, entry: CGPoint, tip: CGPoint, precise: Bool = false) {
            self.beat = beat
            self.entry = entry
            self.tip = tip
            self.precise = precise
        }
    }

    public enum Phase: Equatable { case following, outbound, drawing, returning }

    public struct Frame {
        public let position: CGPoint
        public let ghost: CGPoint
        public let ghostOpacity: CGFloat
        public let scale: CGFloat
        public let opacity: CGFloat
        public let listening: CGFloat
        public let thinking: CGFloat
        public let level: CGFloat
        public let time: TimeInterval
        /// Set only while flying: the gooey body's state. nil at rest, where the body is the triangle.
        public let flight: Flight?
        public let anchored: Bool
    }

    /// The gooey body's inputs during a flight. `angle` is in the flipped drawing space (positive y down).
    public struct Flight: Equatable {
        public let angle: CGFloat
        public let speed: CGFloat
        public let merge: CGFloat
    }

    public static let linger = 2.0
    public static let flightThreshold: CGFloat = 110

    /// The product's guide never leaves: it sits beside the real pointer from launch (observed in the reference recording before
    /// the first question). Persistent mode skips the idle linger and the fade-out.
    public var persistent = false
    public private(set) var phase = Phase.following
    public private(set) var beat: Int?
    private var spring: GuideSpring?
    private var listening = GuideSpring(position: .zero, rate: 24)
    private var thinking = GuideSpring(position: .zero, rate: 24)
    private var level: CGFloat = 0
    private var last: TimeInterval?
    private var idleSince: TimeInterval?
    private var wasActive = false
    private var position = CGPoint.zero
    private var trail = PenTrail()
    private var flight: GuideFlight?
    private var departure: TimeInterval = 0
    private var mouseAnchor = CGPoint.zero
    private var workDock: CGPoint?

    public init() {}

    /// Screen points in AppKit coordinates. Negative Y is down from the real pointer.
    public static func follow(near mouse: CGPoint, on display: CGRect? = nil) -> CGPoint {
        let x = mouse.x + 16
        let y = mouse.y - 18
        guard let display else { return CGPoint(x: x, y: y) }
        return CGPoint(x: x + 27 > display.maxX ? mouse.x - 32 : x,
                       y: y - 10 < display.minY ? mouse.y + 18 : y)
    }

    public mutating func step(now: TimeInterval, mouse: CGPoint, activity: CompanionActivity,
                              microphone: Float, target: Target?, display: CGRect? = nil) -> Frame? {
        if persistent { wasActive = true; idleSince = nil }
        if activity != .idle || target?.precise == true || workDock != nil {
            wasActive = true
            idleSince = nil
        } else if wasActive, idleSince == nil {
            idleSince = now
        }
        let quiet = idleSince.map { now - $0 } ?? 0
        guard wasActive, quiet < Self.linger else {
            self = Self()
            return nil
        }

        let dt = min(max(0, now - (last ?? now)), 0.1)
        last = now
        let besideMouse = Self.follow(near: mouse, on: display)
        if spring == nil { resetFollow(at: besideMouse) }

        if let target, target.beat != beat {
            if target.precise, workDock == nil { workDock = position }
            beat = target.beat
            let threshold = target.precise ? 16 : Self.flightThreshold
            if hypot(target.entry.x - position.x, target.entry.y - position.y) >= threshold {
                beginFlight(to: target.entry, at: now, phase: .outbound, quick: target.precise)
            } else {
                flight = nil
                phase = .drawing
            }
        } else if target == nil, beat != nil {
            beat = nil
            mouseAnchor = mouse
            beginFlight(to: workDock ?? besideMouse, at: now, phase: .returning, quick: workDock != nil)
        }

        if phase == .returning, workDock == nil, GuideFlight.shouldCancelReturn(from: mouseAnchor, to: mouse) {
            resetFollow(at: position)
        }

        var scale: CGFloat = 1
        var body: Flight?
        if let flight {
            let elapsed = now - departure
            let pose = flight.pose(at: elapsed)
            position = pose.position
            // A return flight lands on where the pointer is NOW, not where it was when the flight began (no chasing or circling).
            if phase == .returning, workDock == nil {
                let t = CGFloat(min(max(elapsed / flight.duration, 0), 1))
                position.x += (besideMouse.x - flight.to.x) * t
                position.y += (besideMouse.y - flight.to.y) * t
            }
            scale = pose.scale
            body = Flight(angle: -pose.travelAngle, speed: flight.speed(at: elapsed),
                          merge: GooeyBody.merge(elapsed: elapsed, duration: flight.duration))
            if elapsed >= flight.duration {
                if phase == .outbound {
                    phase = .drawing
                    self.flight = nil
                    if let target, target.precise { position = target.tip }
                } else {
                    resetFollow(at: workDock ?? besideMouse)
                    workDock = nil
                }
            }
        } else if phase == .drawing, let target {
            // The guide rides just below and beside the pen tip, like a hand writing, so it never covers what is being drawn.
            position = target.precise ? target.tip : CGPoint(x: target.tip.x + 5, y: target.tip.y - 13 + 0.65 * sin(now * 24))
        } else if persistent, phase == .following {
            // Rigid: the guide is glued beside the real pointer and moves with it, not swinging behind it on a rope.
            position = besideMouse
            spring = GuideSpring(position: besideMouse, rate: 26)
        } else {
            spring?.step(toward: besideMouse, elapsed: dt)
            position = spring?.position ?? besideMouse
        }
        let quietGlyph = phase == .following || phase == .returning
        listening.step(toward: CGPoint(x: quietGlyph && activity == .listening ? 1 : 0, y: 0), elapsed: dt)
        thinking.step(toward: CGPoint(x: quietGlyph && activity == .thinking ? 1 : 0, y: 0), elapsed: dt)
        let input = microphone.isFinite ? CGFloat(min(max(microphone, 0), 1)) : 0
        level += (input - level) * (1 - exp(-26 * dt))
        trail.record(position, at: now)
        return Frame(position: position, ghost: trail.ghost(at: position), ghostOpacity: persistent && phase == .following ? 0 : trail.opacity,
                     scale: scale, opacity: persistent ? 1 : min(1, max(0, (Self.linger - quiet) / 0.24)),
                     listening: listening.position.x, thinking: thinking.position.x, level: level, time: now, flight: body,
                     anchored: phase == .drawing && target?.precise == true)
    }

    private mutating func resetFollow(at point: CGPoint) {
        flight = nil
        phase = .following
        position = point
        spring = GuideSpring(position: point, rate: 26)
    }

    private mutating func beginFlight(to target: CGPoint, at now: TimeInterval, phase: Phase, quick: Bool = false) {
        flight = GuideFlight(from: position, to: target, quick: quick)
        departure = now
        self.phase = phase
    }
}
