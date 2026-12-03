import CoreGraphics
import Foundation

public enum NotchActivity: String, CaseIterable {
    case idle = "Idle", listening = "Listening", thinking = "Thinking", speaking = "Speaking"

    public var glowRGB: UInt32? {
        switch self {
        case .idle: return nil
        case .listening: return 0x2ce8bc
        case .thinking: return 0xde58ee
        case .speaking: return 0xff953e
        }
    }
}

/// Screen-space geometry in AppKit's bottom-left coordinates, in points.
public struct NotchGeometry: Equatable {
    public let cutout: CGRect?
    public let frame: CGRect
    public let openingSize: CGSize

    public init(screen: CGRect, safeTop: CGFloat, auxiliaryLeft: CGRect? = nil, auxiliaryRight: CGRect? = nil) {
        let depth = safeTop.isFinite && safeTop > 0 ? min(safeTop, screen.height / 2) : 0
        var left = screen.midX - 73
        var right = screen.midX + 73
        if depth > 0 {
            if let area = auxiliaryLeft, !area.isEmpty { left = area.maxX }
            if let area = auxiliaryRight, !area.isEmpty { right = area.minX }
            if !(right > left && left > screen.minX && right < screen.maxX) {
                left = screen.midX - 73
                right = screen.midX + 73
            }
        }
        cutout = depth > 0 ? CGRect(x: left, y: screen.maxY - depth, width: right - left, height: depth) : nil

        let width = min(screen.width, max(190, (cutout?.width ?? 0) + 62))
        let height = depth + 28
        let center = cutout?.midX ?? screen.midX
        let x = min(max(center - width / 2, screen.minX), screen.maxX - width)
        frame = CGRect(x: x, y: screen.maxY - height, width: width, height: height)
        openingSize = CGSize(width: min(width, cutout?.width ?? 114), height: max(depth, 3))
    }

    // Allow the spring's overshoot without cropping the shoulders or bottom of the pill.
    var panelFrame: CGRect {
        CGRect(x: frame.minX - 10, y: frame.minY - 5, width: frame.width + 20, height: frame.height + 5)
    }

    func outline() -> CGPath {
        let width = frame.width
        let height = frame.height
        let flare: CGFloat = 12
        let radius: CGFloat = 10
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 0, y: height))
        path.addLine(to: CGPoint(x: width, y: height))
        path.addCurve(to: CGPoint(x: width - flare, y: height - 10),
                      control1: CGPoint(x: width - 6, y: height), control2: CGPoint(x: width - flare, y: height - 5))
        path.addLine(to: CGPoint(x: width - flare, y: radius))
        path.addQuadCurve(to: CGPoint(x: width - flare - radius, y: 0), control: CGPoint(x: width - flare, y: 0))
        path.addLine(to: CGPoint(x: flare + radius, y: 0))
        path.addQuadCurve(to: CGPoint(x: flare, y: radius), control: CGPoint(x: flare, y: 0))
        path.addLine(to: CGPoint(x: flare, y: height - 10))
        path.addCurve(to: CGPoint(x: 0, y: height),
                      control1: CGPoint(x: flare, y: height - 5), control2: CGPoint(x: 6, y: height))
        path.closeSubpath()
        return path
    }
}

enum NotchSpring {
    static let mass = 1.0
    static let stiffness = 270.0
    static let damping = 23.0
    static let duration = 0.54
    static let stateDuration = 0.22
    static let fadeDuration = 0.13
    static let collapseDuration = 0.26

    /// Under-damped, zero-velocity response from the same coefficients used by Core Animation.
    static func progress(at time: TimeInterval) -> CGFloat {
        if time <= 0 { return 0 }
        if time >= duration { return 1 }
        let decay = damping / (2 * mass)
        let frequency = sqrt(stiffness / mass - decay * decay)
        return 1 - exp(-decay * time) * (cos(frequency * time) + decay / frequency * sin(frequency * time))
    }
}
