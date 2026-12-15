import AppKit
import QuartzCore

/// Layer tree shared by the live notch and offscreen previews.
@MainActor
final class NotchArtwork {
    let root = CALayer()
    private let shell = CALayer()
    private let glow = CAGradientLayer()
    private let geometry: NotchGeometry
    private var contents: [NotchActivity: CALayer] = [:]
    private var dashes: [CALayer] = []
    private var dots: [CALayer] = []
    private var bars: [CALayer] = []
    private var typingDashes: [CALayer] = []
    private var activity = NotchActivity.idle
    private static let states: [NotchActivity] = [.listening, .thinking, .speaking, .dictating]

    init(geometry: NotchGeometry, contentsScale: CGFloat) {
        self.geometry = geometry
        let size = geometry.frame.size
        root.frame = CGRect(origin: .zero, size: geometry.panelFrame.size)
        shell.bounds = CGRect(origin: .zero, size: size)
        shell.anchorPoint = CGPoint(x: 0.5, y: 1)
        shell.position = CGPoint(x: root.bounds.midX, y: root.bounds.maxY)
        shell.backgroundColor = CGColor(gray: 0, alpha: 1)
        let mask = CAShapeLayer()
        mask.frame = shell.bounds
        mask.path = geometry.outline()
        shell.mask = mask
        root.addSublayer(shell)

        glow.type = .radial
        glow.startPoint = CGPoint(x: 0.64, y: 0.5)
        glow.endPoint = CGPoint(x: 1, y: 1)
        glow.locations = [0, 0.35, 1]
        glow.frame = CGRect(x: size.width - 127, y: -12, width: 127, height: size.height + 12)
        glow.colors = Self.gradient(rgb: NotchActivity.idle.glowRGB ?? 0)
        shell.addSublayer(glow)

        for state in Self.states {
            let group = CALayer()
            group.frame = shell.bounds
            group.opacity = 0
            shell.addSublayer(group)
            contents[state] = group

            let name = CATextLayer()
            let font = NSFont.systemFont(ofSize: 12, weight: .semibold)
            name.string = NSAttributedString(string: state.rawValue, attributes: [
                .font: font, .foregroundColor: NSColor.white, .kern: -0.12,
            ])
            name.contentsScale = contentsScale
            name.frame = CGRect(x: 19, y: (size.height - 16) / 2, width: 67, height: 16)
            name.alignmentMode = .center
            group.addSublayer(name)
            let glyphColor = Self.color(rgb: state.glowRGB ?? 0xffffff, alpha: 0.96, lightening: 0.44)
            let center = size.width - 48
            switch state {
            case .listening:
                dashes = (0..<5).map { index in
                    pill(in: group, color: glyphColor, center: center + CGFloat(index - 2) * 5, width: 3.6, height: 2)
                }
            case .thinking:
                dots = (0..<3).map { index in
                    pill(in: group, color: glyphColor, center: center + CGFloat(index - 1) * 6, width: 4, height: 4)
                }
            case .speaking:
                bars = (0..<5).map { index in
                    pill(in: group, color: glyphColor, center: center + CGFloat(index - 2) * 4.1, width: 2.4, height: 12)
                }
            case .dictating:
                // Typing dashes: like the listening dashes, a little longer, rising and falling with the voice.
                typingDashes = (0..<4).map { index in
                    pill(in: group, color: glyphColor, center: center + CGFloat(index - 2) * 6 + 3, width: 4.6, height: 2.2)
                }
            case .idle: break
            }
        }
        pose(opening: 0, opacity: 0)
    }

    func show(_ state: NotchActivity, animated: Bool) {
        guard activity != state else { return }
        let crossFade = animated && activity != .idle
        let initialColors = glow.presentation()?.colors ?? glow.colors
        let initialOpacity = contents.mapValues { $0.presentation()?.opacity ?? $0.opacity }
        activity = state
        let colors = Self.gradient(rgb: state.glowRGB ?? 0)
        withoutActions {
            glow.colors = colors
            for (kind, layer) in contents { layer.opacity = kind == state ? 1 : 0 }
        }
        glow.removeAnimation(forKey: "state")
        for layer in contents.values { layer.removeAnimation(forKey: "state") }
        if crossFade {
            for (kind, layer) in contents {
                animate(layer, key: "state", property: "opacity", from: initialOpacity[kind] ?? 0,
                        to: layer.opacity, duration: NotchSpring.stateDuration)
            }
            animate(glow, key: "state", property: "colors", from: initialColors ?? colors,
                    to: colors, duration: NotchSpring.stateDuration)
        }
        animateDots(animated && state == .thinking)
    }

    func setLevel(_ level: Float, animated: Bool) {
        let values = Self.meterValues(activity: activity, level: level)
        let glyph = activity == .listening ? dashes : activity == .dictating ? typingDashes : activity == .speaking ? bars : []
        for (layer, value) in zip(glyph, values) {
            let initial = layer.presentation()?.transform.m22 ?? layer.transform.m22
            withoutActions {
                layer.transform = CATransform3DMakeScale(1, value, 1)
                layer.opacity = (activity == .listening || activity == .dictating) ? Float(min(1, 0.4 + value * 0.32)) : 0.96
            }
            layer.removeAnimation(forKey: "meter")
            if animated { animate(layer, key: "meter", property: "transform.scale.y", from: initial, to: value, duration: 0.075) }
        }
    }

    func open(reduceMotion: Bool) {
        let initial = shell.presentation() ?? shell
        let from = initial.transform
        let opacity = initial.opacity
        pose(opening: 1, opacity: 1)
        shell.removeAnimation(forKey: "shape")
        shell.removeAnimation(forKey: "appear")
        guard !reduceMotion else { return }
        let clips = [spring("transform.scale.x", from: from.m11), spring("transform.scale.y", from: from.m22)]
        let group = CAAnimationGroup()
        group.animations = clips
        group.duration = NotchSpring.duration
        shell.add(group, forKey: "shape")
        animate(shell, key: "appear", property: "opacity", from: opacity, to: 1, duration: NotchSpring.fadeDuration)
    }

    func close(reduceMotion: Bool, completion: @escaping () -> Void) {
        let initial = shell.presentation() ?? shell
        let width = initial.transform.m11
        let height = initial.transform.m22
        let opacity = initial.opacity
        animateDots(false)
        if reduceMotion {
            pose(opening: 0, opacity: 0)
            completion()
            return
        }
        let duration = NotchSpring.collapseDuration
        CATransaction.begin()
        CATransaction.setCompletionBlock(completion)
        pose(opening: 0, opacity: 0)
        let group = CAAnimationGroup()
        group.animations = [
            basic("transform.scale.x", from: width, to: shell.transform.m11, duration: duration),
            basic("transform.scale.y", from: height, to: shell.transform.m22, duration: duration),
        ]
        group.duration = duration
        shell.add(group, forKey: "shape")
        animate(shell, key: "appear", property: "opacity", from: opacity, to: 0, duration: duration)
        CATransaction.commit()
    }

    /// Samples the live transition model without a window or a running animation clock.
    func preview(opening: CGFloat, opacity: Float, from: NotchActivity, to: NotchActivity,
                 mix: Double, level: Float, dotTime: Double = 0) {
        pose(opening: opening, opacity: opacity)
        withoutActions {
            for state in Self.states {
                let weight = (state == from ? 1 - mix : 0) + (state == to ? mix : 0)
                contents[state]?.opacity = Float(weight)
                activity = state
                setLevel(level, animated: false)
            }
            glow.colors = Self.gradient(from: from.glowRGB ?? 0, to: to.glowRGB ?? 0, mix: mix)
            for (index, layer) in dots.enumerated() {
                let phase = max(0, dotTime - Double(index) * 0.14).truncatingRemainder(dividingBy: 0.90) / 0.90
                let pulse = max(0, 1 - abs(phase - 0.24) / 0.24)
                layer.opacity = Float(0.46 + 0.54 * pulse)
                layer.transform = CATransform3DMakeTranslation(0, 3 * pulse, 0)
            }
        }
    }

    static func meterValues(activity: NotchActivity, level: Float) -> [CGFloat] {
        let normalized = level.isFinite ? CGFloat(min(max(level, 0), 1)) : 0
        switch activity {
        case .listening: return [0.48, 0.76, 1, 0.78, 0.52].map { 0.45 + $0 * normalized * 1.12 }
        case .dictating: return [0.55, 1, 0.8, 0.6].map { 0.45 + $0 * normalized * 1.1 }
        case .speaking: return [0.40, 0.72, 1, 0.76, 0.50].map { 0.20 + $0 * normalized * 0.80 }
        case .thinking, .idle: return []
        }
    }

    private func pose(opening p: CGFloat, opacity: Float) {
        let w = geometry.openingSize.width / geometry.frame.width
        let h = geometry.openingSize.height / geometry.frame.height
        withoutActions {
            shell.transform = CATransform3DMakeScale(w + (1 - w) * p, h + (1 - h) * p, 1)
            shell.opacity = opacity
        }
    }

    private func pill(in parent: CALayer, color: CGColor, center: CGFloat, width: CGFloat, height: CGFloat) -> CALayer {
        let layer = CALayer()
        layer.backgroundColor = color
        layer.cornerRadius = min(width, height) / 2
        layer.frame = CGRect(x: center - width / 2, y: geometry.frame.height / 2 - height / 2, width: width, height: height)
        parent.addSublayer(layer)
        return layer
    }

    private func animateDots(_ enabled: Bool) {
        for (index, dot) in dots.enumerated() {
            dot.removeAnimation(forKey: "pulse")
            dot.removeAnimation(forKey: "lift")
            withoutActions { dot.opacity = enabled ? 0.46 : 0.7 }
            guard enabled else { continue }
            let pulse = CAKeyframeAnimation(keyPath: "opacity")
            pulse.values = [0.46, 1, 0.46, 0.46]
            pulse.keyTimes = [0, 0.24, 0.48, 1]
            pulse.duration = 0.90
            pulse.repeatCount = .infinity
            pulse.fillMode = .backwards
            pulse.beginTime = dot.convertTime(CACurrentMediaTime(), from: nil) + Double(index) * 0.14
            dot.add(pulse, forKey: "pulse")
            let lift = pulse.copy() as! CAKeyframeAnimation
            lift.keyPath = "transform.translation.y"
            lift.values = [0, 3, 0, 0]
            dot.add(lift, forKey: "lift")
        }
    }

    private static func components(_ rgb: UInt32) -> SIMD3<Double> {
        SIMD3(Double((rgb >> 16) & 255), Double((rgb >> 8) & 255), Double(rgb & 255)) / 255
    }

    private static func color(rgb: UInt32, alpha: Double, lightening: Double) -> CGColor {
        let values = components(rgb) * (1 - lightening) + SIMD3(repeating: lightening)
        return NSColor(srgbRed: values.x, green: values.y, blue: values.z, alpha: alpha).cgColor
    }

    private static func gradient(rgb: UInt32) -> [CGColor] { gradient(from: rgb, to: rgb, mix: 1) }

    private static func gradient(from: UInt32, to: UInt32, mix: Double) -> [CGColor] {
        let c = components(from) * (1 - mix) + components(to) * mix
        return [0.54, 0.24, 0].map { NSColor(srgbRed: c.x, green: c.y, blue: c.z, alpha: $0).cgColor }
    }

    private func spring(_ key: String, from value: CGFloat) -> CASpringAnimation {
        let spring = CASpringAnimation(keyPath: key)
        spring.fromValue = value
        spring.toValue = 1
        spring.mass = NotchSpring.mass
        spring.stiffness = NotchSpring.stiffness
        spring.damping = NotchSpring.damping
        spring.duration = NotchSpring.duration
        return spring
    }

    private func animate(_ layer: CALayer, key: String, property: String, from: Any, to: Any, duration: TimeInterval) {
        layer.add(basic(property, from: from, to: to, duration: duration), forKey: key)
    }

    private func basic(_ property: String, from: Any, to: Any, duration: TimeInterval) -> CABasicAnimation {
        let animation = CABasicAnimation(keyPath: property)
        animation.fromValue = from
        animation.toValue = to
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: .linear)
        return animation
    }

    private func withoutActions(_ changes: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        changes()
        CATransaction.commit()
    }
}
