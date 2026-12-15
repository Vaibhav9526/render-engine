import CoreGraphics
import Foundation

/// Where the pen is at a scene time, in canvas points (top-left origin, the same space as the marks). Built on the same
/// `InkTimeline` as the renderer, so the pen is where the ink is.
///
/// - while a stroke draws, the point along it at its drawing progress (progress is linear in arc length, as drawn);
/// - while a card, a label chip, a dot or a wash is placed, its centre;
/// - between marks, a smooth glide from where the last one ended to where the next one starts;
/// - after the last mark, it rests where that ended;
/// - nil before the first mark, and for scenes whose marks carry no geometry (voice only).
public struct PenPath {
    private struct Item {
        let index: Int
        let start: Double
        let duration: Double
        let route: Polyline
    }

    private struct Polyline {
        let points: [CGPoint]
        let cumulative: [Double]
        var first: CGPoint { points[0] }
        var last: CGPoint { points[points.count - 1] }

        init?(_ points: [CGPoint]) {
            guard let f = points.first, points.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return nil }
            var run = [0.0]
            for (a, b) in zip(points, points.dropFirst()) { run.append(run[run.count - 1] + Double(hypot(b.x - a.x, b.y - a.y))) }
            self.points = points.count == 1 ? [f, f] : points
            self.cumulative = points.count == 1 ? [0, 0] : run
        }

        func point(at progress: Double) -> CGPoint {
            let total = cumulative[cumulative.count - 1]
            guard total > 0 else { return first }
            let target = min(max(progress, 0), 1) * total
            var i = 1
            while i < cumulative.count - 1, cumulative[i] < target { i += 1 }
            let span = cumulative[i] - cumulative[i - 1]
            let f = span > 0 ? (target - cumulative[i - 1]) / span : 0
            let a = points[i - 1], b = points[i]
            return CGPoint(x: a.x + (b.x - a.x) * CGFloat(f), y: a.y + (b.y - a.y) * CGFloat(f))
        }
    }

    /// How long before a mark starts the pen is already at its first point, when there is a gap to travel in (our choice).
    /// The guide cursor leads the ink: it arrives, then the mark draws.
    public static let arrivalLead = 0.18

    private let items: [Item]

    public init(scene: InkScene, renderedRoutes: [Int: [CGPoint]] = [:], firstMark: Int = 0) {
        let plan = (try? InkTimeline.plan(scene)) ?? []
        items = plan.compactMap { entry -> Item? in
            guard let route = renderedRoutes[firstMark + entry.placement.index].flatMap(Polyline.init) ?? Self.route(for: entry.mark, canvas: CGSize(width: scene.width, height: scene.height)) else { return nil }
            return Item(index: entry.placement.index, start: entry.placement.start, duration: entry.placement.duration, route: route)
        }.sorted { $0.start < $1.start }
    }

    /// True when the scene has anything for the pen to do.
    public var isEmpty: Bool { items.isEmpty }
    public var entry: CGPoint? { items.first?.route.first }

    /// The time the pen is first at the first point of each mark, in plan order (start minus the lead, or the start when
    /// the previous mark is still drawing and the pen has to jump).
    public var arrivals: [(start: Double, arrival: Double, point: CGPoint)] {
        items.enumerated().map { index, item in
            guard index > 0 else { return (item.start, item.start, item.route.first) }
            let gap = item.start - (items[index - 1].start + items[index - 1].duration)
            return (item.start, gap > 0 ? item.start - min(Self.arrivalLead, gap * 0.6) : item.start, item.route.first)
        }
    }

    private func currentItem(at time: Double) -> Int? {
        guard time.isFinite, let firstItem = items.first, time >= firstItem.start else { return nil }
        var current = 0
        while current + 1 < items.count, items[current + 1].start <= time { current += 1 }
        return current
    }

    /// The mark the pen is drawing or resting on. Between marks the pen is in transit.
    public func stationaryMarkIndex(at time: Double) -> Int? {
        guard let current = currentItem(at: time) else { return nil }
        let item = items[current]
        guard current == items.count - 1 || time < item.start + item.duration else { return nil }
        return item.index
    }

    public func position(at time: Double) -> CGPoint? {
        guard let current = currentItem(at: time) else { return nil }
        let item = items[current]
        let end = item.start + item.duration
        if time < end { return item.route.point(at: item.duration > 0 ? (time - item.start) / item.duration : 1) }
        guard current + 1 < items.count else { return item.route.last }
        let next = items[current + 1]
        let gap = next.start - end
        guard gap > 0 else { return next.route.first }
        // glide so that the pen has arrived `lead` before the next mark starts, and waits there
        let lead = min(Self.arrivalLead, gap * 0.6)
        let u = min(1, (time - end) / max(gap - lead, 1e-9))
        let eased = u * u * (3 - 2 * u)
        let a = item.route.last, b = next.route.first
        return CGPoint(x: a.x + (b.x - a.x) * CGFloat(eased), y: a.y + (b.y - a.y) * CGFloat(eased))
    }

    // MARK: geometry per mark kind (marks without geometry give nil)

    private static func route(for mark: Mark, canvas: CGSize) -> Polyline? {
        switch mark.kind {
        case "line", "underline", "curve", "arrow":
            let pts = Array((mark.points ?? []).prefix(256))
            return pts.count >= 2 ? Polyline(pts) : nil
        case "circle", "ellipse":
            guard let c = mark.at else { return nil }
            let rx = CGFloat(mark.radiusX ?? mark.radius ?? 40), ry = CGFloat(mark.radiusY ?? mark.radius ?? 40)
            guard rx > 0, ry > 0 else { return nil }
            let steps = 48
            return Polyline((0...steps).map { i in
                let a = Double(i) / Double(steps) * 2 * .pi
                return CGPoint(x: c.x + cos(a) * rx, y: c.y + sin(a) * ry)
            })
        case "highlight":
            guard let r = rect(mark) else { return nil }
            return Polyline([CGPoint(x: r.minX, y: r.midY), CGPoint(x: r.maxX, y: r.midY)])
        case "capsule":
            // The pen goes to the left end of the outline and draws round it.
            guard let r = rect(mark) else { return nil }
            let pad = CGFloat(max(mark.pad ?? 0, 0))
            return Polyline([CGPoint(x: r.minX - pad, y: r.midY)])
        case "rect":
            guard let r = rect(mark) else { return nil }
            return Polyline([CGPoint(x: r.minX, y: r.minY), CGPoint(x: r.maxX, y: r.minY), CGPoint(x: r.maxX, y: r.maxY), CGPoint(x: r.minX, y: r.maxY), CGPoint(x: r.minX, y: r.minY)])
        case "card", "fill", "wash":
            guard let r = rect(mark) else { return nil }
            return Polyline([CGPoint(x: r.midX, y: r.midY)])
        case "dot", "point", "ring", "tag":
            return (mark.at ?? mark.anchor).flatMap { Polyline([$0]) }
        case "marquee", "region":
            return (rect(mark)?.origin ?? mark.at).flatMap { Polyline([$0]) }
        case "label3d", "chip":
            return (mark.at ?? mark.anchor).flatMap { Polyline([$0]) }
        case "text":
            guard let at = mark.at, let text = mark.text, !text.isEmpty else { return nil }
            let size = CGFloat(min(max(mark.size ?? 26, 8), 90))
            let width = min(CGFloat(min(text.count, 256)) * size * 0.5, max(canvas.width - at.x, 1))
            let y = at.y + size / 2
            return Polyline([CGPoint(x: at.x, y: y), CGPoint(x: at.x + width, y: y)])
        default:
            return nil
        }
    }

    private static func rect(_ mark: Mark) -> CGRect? {
        guard let origin = mark.rect?.origin ?? mark.at,
              let w = mark.rect.map({ Double($0.width) }) ?? mark.width,
              let h = mark.rect.map({ Double($0.height) }) ?? mark.height, w > 0, h > 0 else { return nil }
        return CGRect(x: origin.x, y: origin.y, width: w, height: h)
    }
}
