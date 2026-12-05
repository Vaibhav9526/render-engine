import CoreGraphics
import Foundation
import OREScene

/// Gel capsule geometry in display points, with a top-left origin.
public struct NamePill: Equatable {
    public static let fontSize: CGFloat = 12
    private static let margin: CGFloat = 4
    private static let gap: CGFloat = 5

    public let text: String

    public init?(_ text: String) {
        let label = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !label.isEmpty else { return nil }
        self.text = label
    }

    public var size: CGSize {
        let height = Self.fontSize * 1.9
        return CGSize(width: CGFloat(text.count) * Self.fontSize * 0.58 + height, height: height)
    }

    struct Palette {
        let top, mid, low, rim, paper: UInt32
    }

    struct Layer {
        let rect: CGRect
        let colors: [UInt32]
        var opacity: CGFloat = 1
        var cornerRadius: CGFloat? = nil
        var endOpacity: CGFloat = 1
    }

    func layers(in body: CGRect, color: CompanionColor) -> [Layer] {
        let palette = color.gel
        let rim = body.insetBy(dx: -1, dy: -1)
        let glossInset = max(1.5, 0.09 * body.height)
        func top(_ fraction: CGFloat) -> CGRect {
            CGRect(origin: body.origin, size: CGSize(width: body.width, height: fraction * body.height))
        }
        return [
            Layer(rect: rim.offsetBy(dx: 0, dy: 1), colors: [0x000000], opacity: 0.10),
            Layer(rect: rim, colors: [palette.rim]),
            Layer(rect: body, colors: [palette.mid, palette.low]),
            Layer(rect: top(0.78), colors: [palette.top, palette.mid], cornerRadius: 0.33 * body.height, endOpacity: 0),
            Layer(rect: top(0.42), colors: [palette.top, palette.mid], opacity: 0.75, endOpacity: 0),
            Layer(rect: CGRect(x: body.minX + glossInset, y: body.minY + glossInset,
                               width: body.width - 2 * glossInset, height: 0.22 * body.height),
                  colors: [0xFFFFFF, 0xFFFFFF], opacity: 0.60, endOpacity: 0),
        ]
    }

    /// Near candidates, in preference order, with the same coordinates reused for the far search.
    static func candidates(size: CGSize, target: CGRect, gap: CGFloat) -> [CGRect] {
        let above = target.minY - gap - size.height, below = target.maxY + gap
        let left = target.minX - gap - size.width, right = target.maxX + gap
        let mid = target.midY - size.height / 2
        let stack = size.height + margin
        return [
            (target.minX, above), (target.minX, below), (right, mid), (left, mid),
            (target.maxX - size.width, above), (target.maxX - size.width, below),
            (left, above), (right, above), (left, below), (right, below),
            (target.midX - size.width / 2, above - stack), (target.midX - size.width / 2, below + stack),
        ].map { CGRect(origin: CGPoint(x: $0.0, y: $0.1), size: size) }
    }

    /// Search the near and far spots, rejecting placements over the target, screen text or another mark.
    /// Suppress the pill when the canvas has no eligible spot.
    public func placement(around target: CGRect, busy: [CGRect], marks: [CGRect] = [], canvas: CGSize) -> CGRect? {
        // Include the rim and the one-point drop shadow when testing fit and collisions.
        let frameSize = CGSize(width: size.width + 2, height: size.height + 3)
        guard canvas.width >= frameSize.width + 2 * Self.margin,
              canvas.height >= frameSize.height + 2 * Self.margin else { return nil }
        let safe = CGRect(origin: .zero, size: canvas).insetBy(dx: Self.margin, dy: Self.margin)
        let blockers = [target] + marks.map { $0.insetBy(dx: -Self.margin, dy: -Self.margin) }
        var best: (rect: CGRect, score: CGFloat)?
        for (ring, gap) in [Self.gap, Self.gap * 3 + size.height].enumerated() {
            for (rank, candidate) in Self.candidates(size: frameSize, target: target, gap: gap).enumerated() {
                let x = min(max(safe.minX, candidate.minX), safe.maxX - frameSize.width)
                let y = min(max(safe.minY, candidate.minY), safe.maxY - frameSize.height)
                let frame = CGRect(origin: CGPoint(x: x, y: y), size: frameSize)
                guard blockers.allSatisfy({ TagPlacement.overlapArea(frame, $0) == 0 }) else { continue }
                let busyCost = busy.reduce(CGFloat.zero) { $0 + TagPlacement.overlapArea(frame, $1) }
                guard busyCost == 0 else { continue }
                let score = CGFloat(rank) * 0.004 + CGFloat(ring) * 0.02
                if score < (best?.score ?? .infinity) { best = (frame, score) }
            }
        }
        return best.map { CGRect(x: $0.rect.minX + 1, y: $0.rect.minY + 1, width: size.width, height: size.height) }
    }
}
