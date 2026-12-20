import CoreGraphics
import Foundation
import simd

enum LabelSide { case left, right }

struct LabelRequest {
    let key: Int
    let part: Int
    let size: InkPoint
    let start: Double
}

struct LabelPlacement {
    let key: Int
    let side: LabelSide
    let origin: InkPoint
    let size: InkPoint
    let anchor: InkPoint
    let attach: InkPoint
    let alpha: Float
    let occluded: Bool
    var rect: CGRect { CGRect(x: Double(origin.x), y: Double(origin.y), width: Double(size.x), height: Double(size.y)) }
}

/// What a label layout knows about the stage for one frame (canvas points, top left).
struct LabelStageInputs {
    var anchors: [Int: LabelAnchor]
    /// The model's horizontal extent over a whole turntable sweep (stable while it spins).
    var silhouette: CGRect?
    /// Signed horizontal offset of a part from the model centre at the pose where its label first shows.
    var restOffset: (_ part: Int, _ start: Double) -> Float?
}

/// Two-column label layout. The side and the slot order of a label are chosen once, when it first appears; positions and leader
/// ends are eased; labels never overlap and keep at least `gap` points between them. Calls with the same time reuse their result,
/// and a call that moves backwards or jumps more than half a second snaps instead of easing (snapshots and seeks).
final class LabelLayout {
    static let gap: Float = 14
    static let margin: Float = 8
    static let anchorTime: Float = 0.04, positionTime: Float = 0.14, fadeTime: Float = 0.12
    static let maxSpeed: Float = 600
    static let maxAnchorSpeed: Float = 300
    static let hiddenAlpha: Float = 0.75   // a label on a hidden part stays readable (Clicky never greys one out)

    private struct State {
        var side: LabelSide
        var seq: Int
        var y: Float
        var x: Float = 0
        var placed = false
        var anchor: InkPoint
        var alpha: Float
        var size: InkPoint
        /// Where the label's middle rests. It stays put while its part moves a little (a spinning gear, a bobbing piston, a
        /// swinging pendulum): only the leader's dot follows the part. It moves on only when the part has gone `rehome` away.
        var home: Float?
    }
    static let rehome: Float = 48
    private var states: [Int: State] = [:]
    private var order: [LabelSide: [Int]] = [.left: [], .right: []]
    private var counter = 0
    private var lastTime: Double?
    private var cache: [Int: LabelPlacement] = [:]

    /// Reference test for two text boxes: they overlap when their middle bands (20 to 80 percent of the height) overlap by more
    /// than 1 point vertically and more than 3 points horizontally. Used for labels against headings and other text.
    static func textOverlap(_ a: CGRect, _ b: CGRect) -> Bool {
        func band(_ r: CGRect) -> (CGFloat, CGFloat) { (r.minY + 0.2 * r.height, r.minY + 0.8 * r.height) }
        let (a0, a1) = band(a), (b0, b1) = band(b)
        let horizontal = min(a.maxX, b.maxX) - max(a.minX, b.minX)
        let vertical = min(a1, b1) - max(a0, b0)
        return horizontal > 3 && vertical > 1
    }

    func update(time: Double, requests: [LabelRequest], inputs: LabelStageInputs?, fallbackAnchors: [Int: InkPoint],
                bounds: CGRect, obstacles: [CGRect]) -> [Int: LabelPlacement] {
        if let lastTime, lastTime == time { return cache }
        let snap = lastTime.map { time < $0 || time - $0 > 0.5 } ?? true
        let dt = Float(snap ? 1.0 / 30 : time - (lastTime ?? time))
        lastTime = time

        // Anchors for this frame.
        var live: [(request: LabelRequest, anchor: InkPoint, occluded: Bool, present: Bool)] = []
        for request in requests.sorted(by: { ($0.start, $0.key) < ($1.start, $1.key) }) {
            if let a = inputs?.anchors[request.part], let p = Geometry.point(a.point) {
                live.append((request, p, a.occluded, true))
            } else if inputs == nil, let p = fallbackAnchors[request.key] {
                live.append((request, p, false, true))
            } else if let state = states[request.key] {
                live.append((request, state.anchor, false, false))   // out of view: hold position and fade out
            }
        }

        let centre = Float(inputs?.silhouette?.midX ?? bounds.midX)
        for item in live where states[item.request.key] == nil && item.present {
            let offset = inputs?.restOffset(item.request.part, item.request.start) ?? (item.anchor.x - centre)
            let dead: Float = 14
            var side: LabelSide
            if offset < -dead { side = .left } else if offset > dead { side = .right } else if let sil = inputs?.silhouette {
                // A part on the middle line (a crown, a nose cone) goes to the side whose edge of the model is nearer: the shorter
                // leader crosses less of the model (a raised arm on the other side).
                let toLeft = item.anchor.x - Float(sil.minX), toRight = Float(sil.maxX) - item.anchor.x
                if abs(toLeft - toRight) > 8 { side = toLeft < toRight ? .left : .right }
                else { side = (order[.left]?.count ?? 0) < (order[.right]?.count ?? 0) ? .left : .right }
            } else {
                side = (order[.left]?.count ?? 0) < (order[.right]?.count ?? 0) ? .left : .right
            }
            // A label sits level with its part, on a short horizontal leader (as in the reference). When labels already on its side
            // would push it up or down, and the other side has room at that height, it goes there instead of taking a slanted leader.
            func push(_ s: LabelSide) -> Float {
                (order[s] ?? []).compactMap { states[$0] }.map { other in
                    max(0, (other.size.y + item.request.size.y) / 2 + Self.gap - abs((other.home ?? other.anchor.y) - item.anchor.y))
                }.max() ?? 0
            }
            let otherSide: LabelSide = side == .left ? .right : .left
            if push(side) > push(otherSide) + 6 { side = otherSide }
            // Two leaders at about the same height cross when the left label's part lies right of the right label's part (two
            // valves, two eyes). Such a label joins the other one's side instead, where they stack without crossing.
            func crosses(_ s: LabelSide) -> Bool {
                let opposite: LabelSide = s == .left ? .right : .left
                return (order[opposite] ?? []).compactMap { states[$0] }.contains { o in
                    abs(o.anchor.y - item.anchor.y) < (o.size.y + item.request.size.y) / 2 + Self.gap + 24
                        && (s == .left ? item.anchor.x > o.anchor.x : item.anchor.x < o.anchor.x)
                }
            }
            let flipped: LabelSide = side == .left ? .right : .left
            if crosses(side), !crosses(flipped) { side = flipped }
            counter += 1
            states[item.request.key] = State(side: side, seq: counter, y: item.anchor.y, anchor: item.anchor, alpha: 0,
                                             size: item.request.size)
            // Slot order is fixed here, by the anchor heights of the labels already in this column. Parts at the same height (gears
            // in a row) go nearest-first: the part closest to the column takes the level slot, so a farther part's leader runs
            // past it on a slant instead of through its centre.
            var column = order[side] ?? []
            let at = column.firstIndex { key in
                guard let other = states[key] else { return false }
                if abs(other.anchor.y - item.anchor.y) <= 12 {
                    return side == .right ? other.anchor.x < item.anchor.x : other.anchor.x > item.anchor.x
                }
                return other.anchor.y > item.anchor.y
            } ?? column.count
            column.insert(item.request.key, at: at)
            order[side] = column
        }

        // Ease anchors and fade.
        let anchorRate: Float = snap ? 1 : 1 - exp(-dt / Self.anchorTime)
        let fadeRate: Float = snap ? 1 : 1 - exp(-dt / Self.fadeTime)
        var shown: [Int: (occluded: Bool, present: Bool)] = [:]
        for item in live {
            guard var s = states[item.request.key] else { continue }
            if item.present {
                // Eased, and never faster than maxAnchorSpeed, so a switch to another visible point glides instead of jumping.
                var step = (item.anchor - s.anchor) * anchorRate
                let length = simd_length(step), cap = Self.maxAnchorSpeed * dt
                if !snap, length > cap { step *= cap / length }
                s.anchor += step
            }
            let target: Float = !item.present ? 0 : (item.occluded ? Self.hiddenAlpha : 1)
            s.alpha += (target - s.alpha) * fadeRate
            s.size = item.request.size
            states[item.request.key] = s
            shown[item.request.key] = (item.occluded, item.present)
        }

        // Column geometry: outside the model's silhouette, clamped to the bounds.
        let clampLeft = Float(bounds.minX) + Self.margin, clampRight = Float(bounds.maxX) - Self.margin
        let sil = inputs?.silhouette
        let leftEdge = min(sil.map { Float($0.minX) - 22 } ?? centre - 150, centre - 60)
        let rightEdge = max(sil.map { Float($0.maxX) + 22 } ?? centre + 150, centre + 60)
        let top = Float(bounds.minY) + Self.margin, bottom = Float(bounds.maxY) - Self.margin
        let yRate: Float = snap ? 1 : 1 - exp(-dt / Self.positionTime)
        var result: [Int: LabelPlacement] = [:]

        for side in [LabelSide.left, .right] {
            let keys = (order[side] ?? []).filter { shown[$0] != nil }
            guard !keys.isEmpty else { continue }
            let heights = keys.map { states[$0]!.size.y }
            let widths = keys.map { states[$0]!.size.x }
            let x: [Float] = keys.indices.map { i in
                var state = states[keys[i]]!
                let goal = side == .left ? max(leftEdge - widths[i], clampLeft) : min(rightEdge, clampRight - widths[i])
                let cap = Self.maxAnchorSpeed * dt
                state.x = snap || !state.placed ? goal : state.x + min(max((goal - state.x) * anchorRate, -cap), cap)
                states[keys[i]] = state
                return state.x
            }
            // Targets: centred on the anchor, packed top to bottom with the gap, kept off headings and inside the bounds.
            var target = keys.indices.map { i -> Float in
                var state = states[keys[i]]!
                // A rubber band, not a jump: past `rehome` the rest point is dragged along only by the excess.
                if let home = state.home {
                    let off = state.anchor.y - home
                    if abs(off) > Self.rehome { state.home = home + off - (off > 0 ? Self.rehome : -Self.rehome) }
                } else { state.home = state.anchor.y }
                states[keys[i]] = state
                return state.home! - heights[i] / 2
            }
            for _ in 0..<2 {
                for i in keys.indices {
                    let floor = i > 0 ? target[i - 1] + heights[i - 1] + Self.gap : top
                    target[i] = Self.avoid(max(target[i], floor), height: heights[i], x: x[i], width: widths[i], obstacles: obstacles)
                }
                if let last = keys.indices.last, target[last] + heights[last] > bottom {
                    target[last] = bottom - heights[last]
                    for i in stride(from: last - 1, through: 0, by: -1) {
                        target[i] = min(target[i], target[i + 1] - Self.gap - heights[i])
                    }
                }
            }
            // Ease toward the targets, capped per frame; a label's first frame is placed directly.
            var y = keys.indices.map { i -> Float in
                var s = states[keys[i]]!
                if snap || !s.placed {
                    s.y = target[i]
                    s.placed = true
                } else {
                    let cap = Self.maxSpeed * dt
                    s.y += min(max((target[i] - s.y) * yRate, -cap), cap)
                }
                states[keys[i]] = s
                return s.y
            }
            // Never overlap: when two labels meet, the newer one gives way.
            for _ in 0..<keys.count {
                var moved = false
                for i in 1..<max(1, keys.count) {
                    let need = y[i - 1] + heights[i - 1] + Self.gap - y[i]
                    guard need > 0 else { continue }
                    moved = true
                    if states[keys[i]]!.seq > states[keys[i - 1]]!.seq { y[i] += need } else { y[i - 1] -= need }
                }
                if !moved { break }
            }
            for i in keys.indices {
                y[i] = max(y[i], i > 0 ? y[i - 1] + heights[i - 1] + Self.gap : top)
                states[keys[i]]!.y = y[i]
            }
            for (i, key) in keys.enumerated() {
                let s = states[key]!
                let origin = InkPoint(x[i], y[i])
                let attach = side == .left ? InkPoint(origin.x + s.size.x + 4, y[i] + s.size.y / 2)
                                           : InkPoint(origin.x - 4, y[i] + s.size.y / 2)
                let flags = shown[key]!
                result[key] = LabelPlacement(key: key, side: side, origin: origin, size: s.size, anchor: s.anchor,
                                             attach: attach, alpha: s.alpha, occluded: flags.occluded || !flags.present)
            }
        }
        cache = result
        return result
    }

    /// Moves a label down until its middle band clears every heading it would overlap horizontally.
    private static func avoid(_ y: Float, height: Float, x: Float, width: Float, obstacles: [CGRect]) -> Float {
        var y = y
        for _ in 0..<4 {
            let box = CGRect(x: Double(x), y: Double(y), width: Double(width), height: Double(height))
            guard let hit = obstacles.first(where: { textOverlap(box, $0) }) else { break }
            y = Float(hit.minY + 0.8 * hit.height) + 2 - 0.2 * height
        }
        return y
    }
}

/// One layout per window (nil for the canvas), reused across frames so easing has memory.
final class LabelLayouts {
    private var layouts: [Int: LabelLayout] = [:]
    var silhouette: CGRect??
    var turned: CGRect?
    var turnedKey: SIMD3<Int>?
    private var anchorTime: Double?
    private var anchors: [Int: LabelAnchor] = [:]

    func projectAnchors(at time: Double, project: ([Int: Int]) -> [Int: LabelAnchor]) -> [Int: LabelAnchor] {
        if anchorTime == time { return anchors }
        let continuous = anchorTime.map { time > $0 && time - $0 <= 0.5 } ?? false
        anchors = project(continuous ? anchors.compactMapValues(\.sample) : [:])
        anchorTime = time
        return anchors
    }

    func layout(for window: Int?) -> LabelLayout {
        if let existing = layouts[window ?? -1] { return existing }
        let made = LabelLayout()
        layouts[window ?? -1] = made
        return made
    }
}
