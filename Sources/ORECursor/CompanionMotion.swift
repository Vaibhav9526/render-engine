import Foundation

public enum CompanionActivity { case idle, listening, thinking, speaking }

public enum CompanionColor: UInt32 {
    case amber = 0xE8A33A
    case blue = 0x2F6BFF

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

        public init(beat: Int, entry: CGPoint, tip: CGPoint) {
            self.beat = beat
            self.entry = entry
            self.tip = tip
        }
    }

    public enum Phase: Equatable { case following, outbound, drawing, returning }

    public struct Frame {
        public let position: CGPoint
        public let ghost: CGPoint
        public let scale: CGFloat
        public let opacity: CGFloat
        public let listening: CGFloat
        public let thinking: CGFloat
        public let level: CGFloat
        public let time: TimeInterval
    }

    public static let linger = 2.0
    public static let flightThreshold: CGFloat = 110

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
    private var trail: [(TimeInterval, CGPoint)] = []
    private var flight: GuideFlight?
    private var departure: TimeInterval = 0
    private var mouseAnchor = CGPoint.zero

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
        if activity != .idle {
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
            beat = target.beat
            if hypot(target.entry.x - position.x, target.entry.y - position.y) >= Self.flightThreshold {
                beginFlight(to: target.entry, at: now, phase: .outbound)
            } else {
                flight = nil
                phase = .drawing
            }
        } else if target == nil, beat != nil {
            beat = nil
            mouseAnchor = mouse
            beginFlight(to: besideMouse, at: now, phase: .returning)
        }

        if phase == .returning, GuideFlight.shouldCancelReturn(from: mouseAnchor, to: mouse) {
            resetFollow(at: position)
        }

        var scale: CGFloat = 1
        if let flight {
            let elapsed = now - departure
            let pose = flight.pose(at: elapsed)
            position = pose.position
            scale = pose.scale
            if elapsed >= flight.duration {
                if phase == .outbound { phase = .drawing; self.flight = nil }
                else { resetFollow(at: flight.to) }
            }
        } else if phase == .drawing, let target {
            position = CGPoint(x: target.tip.x, y: target.tip.y + 0.65 * sin(now * 24))
        } else {
            spring?.step(toward: besideMouse, elapsed: dt)
            position = spring?.position ?? besideMouse
        }
        let quietGlyph = phase == .following || phase == .returning
        listening.step(toward: CGPoint(x: quietGlyph && activity == .listening ? 1 : 0, y: 0), elapsed: dt)
        thinking.step(toward: CGPoint(x: quietGlyph && activity == .thinking ? 1 : 0, y: 0), elapsed: dt)
        let input = microphone.isFinite ? CGFloat(min(max(microphone, 0), 1)) : 0
        level += (input - level) * (1 - exp(-26 * dt))
        trail.append((now, position))
        let ghostTime = now - PenCursorStyle.ghostLag
        while trail.count > 2, trail[1].0 <= ghostTime { trail.removeFirst() }
        var ghost = position
        if let first = trail.first {
            ghost = first.1
            if trail.count > 1 {
                let next = trail[1]
                let fraction = min(1, max(0, (ghostTime - first.0) / max(0.001, next.0 - first.0)))
                ghost.x += (next.1.x - ghost.x) * fraction
                ghost.y += (next.1.y - ghost.y) * fraction
            }
        }
        let ghostDX = ghost.x - 7 - position.x
        let ghostDY = ghost.y - 5 - position.y
        let ghostScale = min(1, 23 / max(1, hypot(ghostDX, ghostDY)))
        let trailingGhost = CGPoint(x: position.x + ghostDX * ghostScale, y: position.y + ghostDY * ghostScale)
        return Frame(position: position, ghost: trailingGhost,
                     scale: scale, opacity: min(1, max(0, (Self.linger - quiet) / 0.24)),
                     listening: listening.position.x, thinking: thinking.position.x, level: level, time: now)
    }

    private mutating func resetFollow(at point: CGPoint) {
        flight = nil
        phase = .following
        position = point
        spring = GuideSpring(position: point, rate: 26)
    }

    private mutating func beginFlight(to target: CGPoint, at now: TimeInterval, phase: Phase) {
        flight = GuideFlight(from: position, to: target)
        departure = now
        self.phase = phase
    }
}
