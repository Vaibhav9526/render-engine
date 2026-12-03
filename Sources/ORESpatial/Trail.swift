import Foundation
import CoreGraphics

public struct TrailPoint: Equatable {
    public var x: Double, y: Double, t: Double
    public init(x: Double, y: Double, t: Double) { self.x = x; self.y = y; self.t = t }
}

/// What the person did with the pointer while holding the talk keys.
public enum Gesture: Equatable {
    case hover(x: Double, y: Double)                 // rested on something
    case circle(CGRect)                              // drew a loop around something
    case stroke(CGRect)                              // swiped, underlined or scribbled across something
    case none
}

/// Records the pointer path while the keys are held and classifies it. Pure geometry: no AppKit, testable headless.
public struct Trail {
    public private(set) var points: [TrailPoint] = []
    private var firstTime: Double?
    private var lastTime: Double = 0
    public init() {}

    public mutating func add(x: Double, y: Double, at t: Double) {
        if firstTime == nil { firstTime = t }
        lastTime = t
        if let last = points.last, last.x == x, last.y == y { points[points.count - 1].t = t; return }
        points.append(TrailPoint(x: x, y: y, t: t))
    }

    public var length: Double {
        zip(points, points.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
    }
    public var bounds: CGRect {
        guard let f = points.first else { return .zero }
        var (minX, maxX, minY, maxY) = (f.x, f.x, f.y, f.y)
        for p in points { minX = min(minX, p.x); maxX = max(maxX, p.x); minY = min(minY, p.y); maxY = max(maxY, p.y) }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }
    public var duration: Double { lastTime - (firstTime ?? lastTime) }

    /// hover: barely moved for a moment. circle: a long path that comes back near its start. stroke: any other long path.
    public func classify(hoverRadius: Double = 14, minHoverTime: Double = 0.3) -> Gesture {
        guard let first = points.first, let last = points.last else { return .none }
        let len = length
        let box = bounds
        if len < hoverRadius * 2, box.width <= hoverRadius * 2, box.height <= hoverRadius * 2 {
            guard duration >= minHoverTime else { return .none }
            let cx = points.reduce(0) { $0 + $1.x } / Double(points.count)
            let cy = points.reduce(0) { $0 + $1.y } / Double(points.count)
            return .hover(x: cx, y: cy)
        }
        guard len > 60 else { return .none }
        let closure = hypot(last.x - first.x, last.y - first.y) / len
        if closure < 0.25, box.width > 24, box.height > 24 { return .circle(box) }
        return .stroke(box)
    }

    /// The part of the screen the question is about: the gesture's box padded, or a square around a hover point,
    /// clamped to the display. Display coordinates are points, origin top left.
    public func focusRect(in display: CGSize, hoverSize: Double = 280, padding: Double = 24) -> CGRect? {
        let full = CGRect(origin: .zero, size: display)
        switch classify() {
        case .none: return nil
        case let .hover(x, y):
            return CGRect(x: x - hoverSize / 2, y: y - hoverSize / 2, width: hoverSize, height: hoverSize).intersection(full)
        case let .circle(box), let .stroke(box):
            return box.insetBy(dx: -padding, dy: -padding).intersection(full)
        }
    }
}

public enum SpatialMapping {
    /// A rectangle in display points mapped to pixels in a screenshot of that display.
    public static func pixelRect(_ rect: CGRect, display: CGSize, imagePixels: CGSize) -> CGRect {
        let sx = imagePixels.width / display.width, sy = imagePixels.height / display.height
        return CGRect(x: rect.minX * sx, y: rect.minY * sy, width: rect.width * sx, height: rect.height * sy).integral
    }
}
