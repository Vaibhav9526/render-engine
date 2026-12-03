import AppKit
import QuartzCore
import SwiftUI

enum ShellMotion: Equatable {
    case notchOpen
    case mascot(NotchActivity)
    case captionWord
    case onboardingCard(Int)

    func apply(to layer: CALayer, reduceMotion: Bool = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) {
        layer.removeAnimation(forKey: "ore.motion")
        guard !reduceMotion else { return }
        let animation: CAAnimation
        switch self {
        case .notchOpen:
            animation = entrance([spring("transform.scale.x", from: 0.62, duration: 0.55),
                                  spring("transform.scale.y", from: 0.83, duration: 0.55),
                                  fade(from: 0.35, duration: 0.22)])
        case .mascot(.listening):
            animation = spring("transform.translation.y", from: -6, to: 0, duration: 0.52)
        case .mascot(.thinking):
            animation = wave("transform.rotation.z", from: -0.14, to: 0.13, duration: 0.75)
        case .mascot(.speaking):
            animation = wave("transform.translation.y", from: 0, to: -2.6, duration: 0.24)
        case .mascot(.idle):
            return
        case .captionWord:
            animation = spring("transform.scale", from: 0.88, duration: 0.3)
        case .onboardingCard(let index):
            let group = entrance([spring("transform.translation.y", from: 12, to: 0, duration: 0.5),
                                  fade(from: 0, duration: 0.27)])
            group.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) + Double(index) * 0.08
            group.fillMode = .backwards
            animation = group
        }
        layer.add(animation, forKey: "ore.motion")
    }

    private func spring(_ property: String, from: Double, to: Double = 1, duration: Double) -> CASpringAnimation {
        let animation = CASpringAnimation(keyPath: property)
        animation.fromValue = from
        animation.toValue = to
        animation.stiffness = 300
        animation.damping = 16
        animation.mass = 0.75
        animation.duration = duration
        return animation
    }

    private func fade(from: Double, duration: Double) -> CABasicAnimation {
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = from
        animation.toValue = 1
        animation.duration = duration
        return animation
    }

    private func entrance(_ clips: [CAAnimation]) -> CAAnimationGroup {
        let group = CAAnimationGroup()
        group.animations = clips
        group.duration = clips.map(\.duration).max() ?? 0
        return group
    }

    private func wave(_ property: String, from: Double, to: Double, duration: Double) -> CABasicAnimation {
        let animation = CABasicAnimation(keyPath: property)
        animation.fromValue = from
        animation.toValue = to
        animation.duration = duration
        animation.autoreverses = true
        animation.repeatCount = .infinity
        animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        return animation
    }
}

/// Gives one SwiftUI element its own layer so animation never scales the surrounding layout.
struct MotionHost<Content: View>: NSViewRepresentable {
    let motion: ShellMotion
    let content: Content

    final class Host: NSHostingView<Content> {
        var motion: ShellMotion? {
            didSet { playIfAttached() }
        }
        private var played: ShellMotion?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil {
                played = nil
                layer?.removeAnimation(forKey: "ore.motion")
            } else {
                playIfAttached()
            }
        }

        private func playIfAttached() {
            guard window != nil, let motion, motion != played, let layer else { return }
            played = motion
            motion.apply(to: layer)
        }
    }

    func makeNSView(context: Context) -> Host {
        let view = Host(rootView: content)
        view.wantsLayer = true
        view.motion = motion
        return view
    }

    func updateNSView(_ view: Host, context: Context) {
        view.rootView = content
        view.motion = motion
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Host, context: Context) -> CGSize? {
        nsView.fittingSize
    }
}
