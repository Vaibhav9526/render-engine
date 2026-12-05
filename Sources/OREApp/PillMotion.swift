import AppKit
import OREScene

/// The motion of the next-step pills as pure functions of time (testable), plus the one place that applies it to views.
///
/// OBSERVED: three pills drop in beside the notch one after another and the Clear pill comes last. The spring constants,
/// the drop distance and the fade times are OUR CHOICE. See docs/animation/cursor-and-marks.md.
public enum PillDrop {
    public static let stagger = 0.08
    public static let fadeIn = 0.14
    public static let fadeOut = 0.18
    /// How far above its place a pill starts, in points (it falls out of the notch).
    public static let dropDistance: CGFloat = 20
    public static let startScale: CGFloat = 0.82
    /// Under-damped: about 8 percent overshoot, peak near 0.11 s, settled by about 0.4 s.
    public static let spring = DampedSpring(zeta: 0.62, omega: 30)

    /// When pill `index` starts (the pills are listed with Clear last, so Clear starts last).
    public static func delay(index: Int) -> TimeInterval { Double(max(index, 0)) * stagger }

    public static var settleTime: TimeInterval { spring.settlingTime(fraction: 0.01) }

    public struct Pose: Equatable {
        public let offset: CGFloat   // upwards offset from the resting place; negative is the overshoot below it
        public let scale: CGFloat
        public let opacity: CGFloat
    }

    /// The pose `elapsed` seconds after the whole drop began, for the pill at `index`.
    public static func pose(index: Int, elapsed: TimeInterval) -> Pose {
        let t = elapsed - delay(index: index)
        guard t.isFinite else { return Pose(offset: 0, scale: 1, opacity: 1) }
        if t <= 0 { return Pose(offset: dropDistance, scale: startScale, opacity: 0) }
        let k = CGFloat(spring.value(at: t))
        let settled = t >= settleTime
        return Pose(offset: settled ? 0 : dropDistance * (1 - k),
                    scale: settled ? 1 : startScale + (1 - startScale) * k,
                    opacity: CGFloat(min(max(t / fadeIn, 0), 1)))
    }

    /// Opacity of a pill `elapsed` seconds after it began to leave: 0.18 s linear fade, all pills together.
    public static func exitOpacity(elapsed: TimeInterval) -> CGFloat {
        guard elapsed.isFinite else { return 0 }
        return CGFloat(1 - min(max(elapsed / fadeOut, 0), 1))
    }
}

/// How the pills move, applied to layers. The single swap point: the panel only calls `appear` and `disappear`.
enum PillMotion {
    static var stagger: Double { PillDrop.stagger }

    /// Drops in from the notch side with the spring of `PillDrop`, sampled into a keyframe animation.
    static func appear(_ view: NSView, index: Int) {
        guard let layer = view.layer else { return }
        layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        layer.position = CGPoint(x: view.frame.midX, y: view.frame.midY)
        let total = PillDrop.settleTime
        let steps = 48
        let times = (0...steps).map { Double($0) / Double(steps) * total }
        let poses = times.map { PillDrop.pose(index: 0, elapsed: $0) }
        let begin = CACurrentMediaTime() + PillDrop.delay(index: index)
        func animate(_ keyPath: String, _ values: [Any]) {
            let animation = CAKeyframeAnimation(keyPath: keyPath)
            animation.values = values
            animation.keyTimes = times.map { NSNumber(value: $0 / total) }
            animation.duration = total
            animation.beginTime = begin
            animation.fillMode = .backwards
            layer.add(animation, forKey: "pill." + keyPath)
        }
        animate("transform", poses.map { pose in
            var transform = CATransform3DMakeTranslation(0, pose.offset, 0)
            transform = CATransform3DScale(transform, pose.scale, pose.scale, 1)
            return NSValue(caTransform3D: transform)
        })
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = PillDrop.fadeIn
        fade.beginTime = begin
        fade.fillMode = .backwards
        layer.add(fade, forKey: "pill.fade")
    }

    static func disappear(_ view: NSView, completion: @escaping () -> Void) {
        guard let layer = view.layer else { completion(); return }
        CATransaction.begin()
        CATransaction.setCompletionBlock(completion)
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 1
        fade.toValue = 0
        fade.duration = PillDrop.fadeOut
        fade.timingFunction = CAMediaTimingFunction(name: .easeIn)
        layer.opacity = 0
        layer.add(fade, forKey: "pill.out")
        CATransaction.commit()
    }
}
