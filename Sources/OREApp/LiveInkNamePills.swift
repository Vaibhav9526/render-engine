import CoreGraphics
import ORECursor
import OREScene

enum LiveInkNamePills {
    /// Names are laid out once when the plan changes, in physical screen points on the display the guide will visit.
    static func layout(beat: Beat, id: Int, canvas: CGSize, source: CGRect, displays: [CGRect],
                       busy: [CGRect], otherMarks: [CGRect]) -> [Int: NamePillCue] {
        func canvasRectOnSource(_ rect: CGRect) -> CGRect {
            let x = source.width / canvas.width, y = source.height / canvas.height
            return CGRect(x: rect.minX * x, y: rect.minY * y, width: rect.width * x, height: rect.height * y)
        }

        let blockedText = busy.map(canvasRectOnSource)
        let localMarks = beat.marks.map(bounds)
        let earlierMarks = otherMarks.map(canvasRectOnSource)
        var result: [Int: NamePillCue] = [:]
        for (index, mark) in beat.marks.enumerated() where mark.kind == "point" {
            guard let title = mark.text, let pill = NamePill(title), let anchor = mark.at ?? mark.anchor else { continue }
            let local = canvasRectOnSource(CGRect(origin: anchor, size: .zero)).origin
            let screenPoint = CGPoint(x: source.minX + local.x, y: source.maxY - local.y)
            let display = displays.first { $0.contains(screenPoint) } ?? source
            let center = CGPoint(x: screenPoint.x - display.minX, y: display.maxY - screenPoint.y)
            let radius: CGFloat = 12
            let pointer = CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius)
            let onSource = display == source
            let target = onSource ? mark.rect.map { pointer.union(canvasRectOnSource($0)) } ?? pointer : pointer
            let nearbyMarks = localMarks.enumerated().compactMap { otherIndex, other in
                otherIndex == index ? nil : other.map(canvasRectOnSource)
            }
            guard let rect = pill.placement(around: target, busy: onSource ? blockedText : [],
                                            marks: onSource ? earlierMarks + nearbyMarks : [],
                                            canvas: display.size) else { continue }
            result[index] = NamePillCue(beat: id, index: index, pill: pill, rect: rect, display: display)
        }
        return result
    }

    static func bounds(of mark: Mark) -> CGRect? {
        if let rect = mark.rect, mark.kind != "tag" { return rect }
        if let points = mark.points, let first = points.first {
            return points.dropFirst().reduce(CGRect(origin: first, size: .zero)) {
                $0.union(CGRect(origin: $1, size: .zero))
            }
        }
        guard let anchor = mark.at ?? mark.anchor else { return nil }
        switch mark.kind {
        case "card", "fill", "wash", "marquee", "region", "rect", "highlight":
            guard let width = mark.width, let height = mark.height else { return nil }
            return CGRect(origin: anchor, size: CGSize(width: width, height: height))
        case "circle", "ellipse", "ring", "dot", "point":
            let radius = mark.kind == "dot" ? 3.0 : (mark.kind == "point" ? 12.0 : (mark.kind == "ring" ? 34.0 : 40.0))
            let x = mark.radiusX ?? mark.radius ?? radius, y = mark.radiusY ?? mark.radius ?? radius
            return CGRect(x: anchor.x - x, y: anchor.y - y, width: x * 2, height: y * 2)
        case "text":
            guard let text = mark.text else { return nil }
            let size = min(max(mark.size ?? 26, 8), 90)
            return CGRect(origin: anchor, size: CGSize(width: Double(text.count) * size * 0.58, height: size * 1.25))
        default:
            return nil
        }
    }
}
