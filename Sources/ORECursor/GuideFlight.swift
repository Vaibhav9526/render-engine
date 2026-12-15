import Foundation

/// A guide flight in AppKit screen points, where positive Y is up.
public struct GuideFlight {
    public let from: CGPoint
    public let to: CGPoint
    public let control1: CGPoint
    public let control2: CGPoint
    public let duration: TimeInterval

    public init(from: CGPoint, to: CGPoint, quick: Bool = false) {
        self.from = from
        self.to = to
        let distance = hypot(to.x - from.x, to.y - from.y)
        let apex = CGPoint(x: (from.x + to.x) / 2,
                           y: (from.y + to.y) / 2 + min(distance * 0.2, 80))
        // A raised quadratic arc expressed as cubic control points.
        control1 = CGPoint(x: from.x + (apex.x - from.x) * 2 / 3, y: from.y + (apex.y - from.y) * 2 / 3)
        control2 = CGPoint(x: to.x + (apex.x - to.x) * 2 / 3, y: to.y + (apex.y - to.y) * 2 / 3)
        duration = quick ? min(max(distance / 960, 0.14), 0.60) : min(max(distance / 800, 0.6), 1.4)
    }

    public struct Pose {
        public let position: CGPoint
        public let scale: CGFloat
        public let travelAngle: CGFloat
        public let stretch: CGFloat
    }

    public func pose(at elapsed: TimeInterval) -> Pose {
        let progress = min(max(elapsed / duration, 0), 1)
        // A short push off, then a longer deceleration into the first stroke.
        let t = progress * progress * (6 - 8 * progress + 3 * progress * progress)
        let u = 1 - t
        let position = CGPoint(
            x: u * u * u * from.x + 3 * u * u * t * control1.x + 3 * u * t * t * control2.x + t * t * t * to.x,
            y: u * u * u * from.y + 3 * u * u * t * control1.y + 3 * u * t * t * control2.y + t * t * t * to.y
        )
        let dx = u * u * (control1.x - from.x) + 2 * u * t * (control2.x - control1.x) + t * t * (to.x - control2.x)
        let dy = u * u * (control1.y - from.y) + 2 * u * t * (control2.y - control1.y) + t * t * (to.y - control2.y)
        let pulse = sin(.pi * progress)
        return Pose(position: position, scale: 1 + 0.3 * pulse, travelAngle: atan2(dy, dx), stretch: pulse)
    }

    /// Speed in points per second at `elapsed`, from a short central difference of the pose (independent of the frame rate).
    public func speed(at elapsed: TimeInterval) -> CGFloat {
        let h = 0.004
        let a = pose(at: max(elapsed - h, 0)).position, b = pose(at: min(elapsed + h, duration)).position
        let span = min(elapsed + h, duration) - max(elapsed - h, 0)
        guard span > 0 else { return 0 }
        let v = hypot(b.x - a.x, b.y - a.y) / span
        return v.isFinite ? v : 0
    }

    public static func follow(near point: CGPoint) -> CGPoint {
        CGPoint(x: point.x + 35, y: point.y - 25)
    }

    public static func landing(near point: CGPoint) -> CGPoint {
        CGPoint(x: point.x + 8, y: point.y - 12)
    }

    public static func shouldCancelReturn(from mouseAnchor: CGPoint, to mouse: CGPoint) -> Bool {
        hypot(mouse.x - mouseAnchor.x, mouse.y - mouseAnchor.y) > 100
    }

    public static func inkHold(distance: Double?, first: Double = 0.45, threshold: Double = 110,
                               base: Double = 0.2, perPoint: Double = 1 / 2400, cap: Double = 0.55) -> Double {
        guard let distance else { return first }
        return distance < threshold ? 0 : min(cap, base + distance * perPoint)
    }
}

/// An analytic critically damped spring stepped in display time.
public struct GuideSpring {
    public private(set) var position: CGPoint
    private var velocity = CGPoint.zero
    private let rate: Double

    public init(position: CGPoint, rate: Double) {
        self.position = position
        self.rate = max(rate, 1)
    }

    public mutating func step(toward target: CGPoint, elapsed: TimeInterval) {
        guard elapsed > 0 else { return }
        let decay = exp(-rate * elapsed)
        let offsetX = position.x - target.x, offsetY = position.y - target.y
        let speedX = velocity.x + rate * offsetX, speedY = velocity.y + rate * offsetY
        position = CGPoint(x: target.x + (offsetX + speedX * elapsed) * decay,
                           y: target.y + (offsetY + speedY * elapsed) * decay)
        velocity = CGPoint(x: (velocity.x - rate * speedX * elapsed) * decay,
                           y: (velocity.y - rate * speedY * elapsed) * decay)
    }
}

/// Reveal dates for grapheme clusters, followed by a hold and an opacity fade.
public struct GuideLabel {
    public static let holdDuration = 3.0
    public static let fadeDuration = 0.5
    private let characters: [Character]
    private let revealTimes: [TimeInterval]
    public let duration: TimeInterval

    public init(_ text: String) {
        characters = Array(text.prefix(28))
        let delays = [0.030, 0.045, 0.060]
        var elapsed = 0.0
        revealTimes = characters.indices.map { index in
            elapsed += delays[index % delays.count]
            return elapsed
        }
        duration = elapsed + Self.holdDuration + Self.fadeDuration
    }

    public func presentation(at elapsed: TimeInterval) -> (text: String, opacity: CGFloat) {
        let next = revealTimes.firstIndex { $0 > elapsed } ?? characters.count
        return (String(characters.prefix(next)), min(max((duration - elapsed) / Self.fadeDuration, 0), 1))
    }
}
