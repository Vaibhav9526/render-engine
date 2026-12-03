import Foundation
import CoreText
import ORECursor

public enum SceneParseError: Error, CustomStringConvertible {
    case noJSON
    case invalid(String)
    case empty

    public var description: String {
        switch self {
        case .noJSON: return "model reply contained no JSON object"
        case .invalid(let s): return "scene JSON did not decode: \(s)"
        case .empty: return "scene had no usable beats"
        }
    }
}

/// Turns raw model text into a safe `Scene`: strips fences, decodes, drops unknown marks, clamps to the canvas.
public enum SceneValidator {
    static let kinds: Set<String> = ["text", "line", "underline", "curve", "circle", "ellipse", "rect", "highlight", "arrow", "point", "card", "fill", "dot", "stage3d", "label3d", "pose", "move", "spin", "bob", "orbit", "path", "pulse", "camera", "tick3d"]
    static let parts: Set<String> = ["box", "sphere", "cylinder", "cone", "torus", "gear",
                                     "roundedbox", "capsule", "hemisphere", "frustum", "spring", "pipe", "piston", "valve", "vase"]

    public static func extractJSON(_ text: String) -> String? {
        guard let start = text.firstIndex(of: "{") else { return nil }
        var depth = 0, inString = false, escaped = false
        var i = start
        while i < text.endIndex {
            let c = text[i]
            if inString {
                if escaped { escaped = false } else if c == "\\" { escaped = true } else if c == "\"" { inString = false }
            } else if c == "\"" {
                inString = true
            } else if c == "{" {
                depth += 1
            } else if c == "}" {
                depth -= 1
                if depth == 0 { return String(text[start...i]) }
            }
            i = text.index(after: i)
        }
        return nil
    }

    public static func parse(_ text: String, canvas: SIMD2<Float>, liveGuidance: Bool = false) throws -> Scene {
        guard let json = extractJSON(text) else { throw SceneParseError.noJSON }
        var scene: Scene
        do { scene = try JSONDecoder().decode(Scene.self, from: Data(json.utf8)) } catch { throw SceneParseError.invalid("\(error)") }
        scene.canvas = [Double(canvas.x), Double(canvas.y)]
        scene.beats = scene.beats.compactMap { clean($0, canvas: canvas, fitCards: false, liveGuidance: liveGuidance) }
        guard !scene.beats.isEmpty else { throw SceneParseError.empty }
        scene.beats = fitCardsAcrossBeats(scene.beats, canvas: canvas)
        return scene
    }

    /// `fitCards`: shrink cards to content drawn in the same beat. On while streaming (the prompt asks for a card and its
    /// content in one beat); `parse` turns it off and fits across all beats once the whole scene is known.
    public static func clean(_ beat: Beat, canvas: SIMD2<Float>, fitCards fit: Bool = true,
                             liveGuidance: Bool = false) -> Beat? {
        let tagged = ScreenPointTag.extract(from: beat.say)
        let say = tagged.speech.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !say.isEmpty else { return nil }
        let maxX = Double(canvas.x), maxY = Double(canvas.y)
        func clampPt(_ p: [Double]) -> [Double] {
            p.count >= 2 ? [min(max(p[0], 0), maxX), min(max(p[1], 0), maxY)] : p
        }
        let wordCount = say.split(whereSeparator: { $0.isWhitespace }).count
        let taggedMarks = tagged.cues.map { cue in
            var mark = Mark(do: "point")
            mark.screenPoint = cue.point
            mark.text = cue.label
            mark.atWord = cue.word
            return mark
        }
        var marks: [Mark] = []
        for var m in beat.marks + taggedMarks where kinds.contains(m.do) {
            m.pts = m.pts?.map(clampPt).filter { $0.count == 2 }
            m.at = m.at.map(clampPt)
            if m.pts != nil, (m.pts?.count ?? 0) < 2 { continue }
            if let r = m.rect, r.count == 4 {
                let x = min(max(r[0], 0), maxX), y = min(max(r[1], 0), maxY)
                m.rect = [x, y, min(r[2], maxX - x), min(r[3], maxY - y)]
            }
            m.parts = m.parts?.filter { parts.contains($0.kind) }.map { part in
                // 3D parts are materials, not ink: a missing or near-black colour renders as a dead black body, so use steel.
                var p = part
                let c = RGBA(hex: p.color, fallback: RGBA(r: 0.6, g: 0.64, b: 0.7, a: 1))
                if p.color == nil || 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b < 0.2 { p.color = "#9aa3b2" }
                return p
            }
            if let n = m.atWord { m.atWord = min(max(n, 0), max(wordCount - 1, 0)) }
            m.size = m.size.map { min(max($0, 1), 80) }
            switch m.do {
            case "text": if (m.text ?? "").isEmpty || m.at == nil { continue }
            case "circle", "ellipse", "rect", "highlight": if m.at == nil { continue }
            case "point":
                if m.screenPoint == nil && (m.at?.count ?? 0) != 2 { continue }
            case "stage3d": if m.rect == nil || (m.parts ?? []).isEmpty { continue }
            default: break
            }
            marks.append(m)
        }
        let drawable = liveGuidance ? marks.flatMap { mark -> [Mark] in
            guard mark.do == "point", mark.screenPoint == nil,
                  mark.text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false else { return [mark] }
            return [mark] + expandPoints([mark]).dropFirst()
        } : expandPoints(marks)
        let repaired = snapArrows(drawable)
        return Beat(say: say, marks: fit ? fitCards(repaired, canvas: canvas) : repaired)
    }

    /// `point` means "look here" without drawing on the target: the cursor goes there and a few short red tick marks appear
    /// beside it (this is how the reference app's demo shows pointing). Expanded into four short strokes.
    public static func expandPoints(_ marks: [Mark]) -> [Mark] {
        marks.flatMap { m -> [Mark] in
            guard m.do == "point", let at = m.at, at.count >= 2 else { return [m] }
            // An invisible stop on the target itself, so the cursor tip lands on it.
            var stop = Mark(do: "dot")
            stop.at = at; stop.r = 1; stop.alpha = 0; stop.halo = false
            stop.atWord = m.atWord
            // With a name ("kick step 9") the reference shows a small coloured rounded tag next to the target (red on a photo,
            // amber on a cream page): a filled rounded rectangle with white text. Without one, a few short red ticks.
            if let name = m.text?.trimmingCharacters(in: .whitespaces), !name.isEmpty {
                let label = String(name.prefix(28))
                let width = textWidth(label, size: 15, font: Fonts.label) + 18
                var tag = Mark(do: "fill")
                tag.rect = [at[0] + 14, at[1] + 12, width, 26]
                tag.r = 8
                tag.color = m.color ?? "#E5483C"
                tag.wash = false
                var text = Mark(do: "text")
                text.at = [at[0] + 14 + 9, at[1] + 12 + 3]
                text.text = label
                text.size = 15
                text.font = Fonts.label
                text.color = "#FFFFFF"
                return [stop, tag, text]
            }
            let ticks: [Mark] = (0..<4).map { i in
                var t = Mark(do: "line")
                let x = at[0] + 18 + Double(i) * 7, y = at[1] + 14
                t.pts = [[x, y + 10], [x + 5, y]]
                t.size = 3
                t.color = m.color ?? "#e4572e"
                t.taper = false
                t.halo = false
                t.wobble = 0.3
                return t
            }
            return [stop] + ticks
        }
    }

    /// An arrow whose tip lands in empty space is repaired: its tip moves to just outside the nearest target (text, shape, dot or
    /// stage) within reach of the tip, along the arrow's own direction. The mark the arrow starts from is never its target.
    public static func snapArrows(_ marks: [Mark]) -> [Mark] {
        var out = marks
        func dist(_ p: (Double, Double), _ e: (Double, Double, Double, Double)) -> Double {
            let dx = max(e.0 - p.0, 0, p.0 - e.2), dy = max(e.1 - p.1, 0, p.1 - e.3)
            return (dx * dx + dy * dy).squareRoot()
        }
        let targets: [(Int, (Double, Double, Double, Double))] = marks.enumerated().compactMap { i, m in
            guard ["text", "circle", "ellipse", "rect", "dot", "highlight", "point"].contains(m.do), let e = extent(m) else { return nil }
            return (i, e)
        }
        for (i, m) in marks.enumerated() where m.do == "arrow" {
            guard var pts = m.pts, pts.count >= 2, pts[0].count >= 2, pts[pts.count - 1].count >= 2 else { continue }
            let tail = (pts[0][0], pts[0][1]), tip = (pts[pts.count - 1][0], pts[pts.count - 1][1])
            let source = targets.min { dist(tail, $0.1) < dist(tail, $1.1) }.flatMap { dist(tail, $0.1) < 80 ? $0.0 : nil }
            let dirX = tip.0 - tail.0, dirY = tip.1 - tail.1
            // Only targets the arrow is heading towards (not behind it), and never the mark it starts from.
            let candidates = targets.filter { t in
                guard t.0 != source else { return false }
                let cx = (t.1.0 + t.1.2) / 2 - tip.0, cy = (t.1.1 + t.1.3) / 2 - tip.1
                return dirX * cx + dirY * cy > 0
            }
            guard let best = candidates.min(by: { dist(tip, $0.1) < dist(tip, $1.1) }) else { continue }
            let d = dist(tip, best.1)
            guard d > 24, d < 60 else { continue }                      // already touching, or too far to be a slip of the pen
            // Move the tip to the target's nearest edge point, backed off 8 pt along the arrow's direction.
            let nx = min(max(tip.0, best.1.0), best.1.2), ny = min(max(tip.1, best.1.1), best.1.3)
            let vx = nx - tail.0, vy = ny - tail.1, len = (vx * vx + vy * vy).squareRoot()
            guard len > 40 else { continue }
            pts[pts.count - 1] = [nx - vx / len * 8, ny - vy / len * 8]
            out[i].pts = pts
        }
        return out
    }

    /// Bounds (x0, y0, x1, y1) of what a mark draws, or nil if it has no extent.
    static func extent(_ m: Mark) -> (Double, Double, Double, Double)? {
        var xs: [Double] = [], ys: [Double] = []
        if let pts = m.pts { for p in pts where p.count >= 2 { xs.append(p[0]); ys.append(p[1]) } }
        if let r = m.rect, r.count == 4 { xs += [r[0], r[0] + r[2]]; ys += [r[1], r[1] + r[3]] }
        else if let at = m.at, at.count >= 2 {
            let rx = m.rx ?? m.r ?? 0, ry = m.ry ?? m.r ?? 0
            let w = m.w ?? (m.do == "text" ? textWidth(m.text ?? "", size: m.size ?? 28, font: m.font) : 0)
            let h = m.h ?? (m.do == "text" ? (m.size ?? 28) * 1.2 : 0)
            if m.do == "circle" || m.do == "ellipse" || m.do == "dot" { xs += [at[0] - rx, at[0] + rx]; ys += [at[1] - ry, at[1] + ry] }
            else { xs += [at[0], at[0] + w]; ys += [at[1], at[1] + h] }
        }
        guard let x0 = xs.min(), let x1 = xs.max(), let y0 = ys.min(), let y1 = ys.max() else { return nil }
        return (x0, y0, x1, y1)
    }

    /// Measured width of a line of text in the font it will be drawn in (CoreText), not a guess per character.
    public static func textWidth(_ text: String, size: Double, font: String?) -> Double {
        Fonts.ensureRegistered()
        // A name that is not an installed PostScript font would silently become a system font and give the wrong width:
        // fall back to the handwriting font, which is what the renderer will use for it too.
        var f = CTFontCreateWithName((font ?? Fonts.handwriting) as CFString, CGFloat(size), nil)
        if let font, (CTFontCopyPostScriptName(f) as String) != font { f = CTFontCreateWithName(Fonts.handwriting as CFString, CGFloat(size), nil) }
        let attrs = [NSAttributedString.Key(kCTFontAttributeName as String): f]
        // Several lines are as wide as the widest one.
        let widest = text.split(separator: "\n", omittingEmptySubsequences: false).map { line -> Double in
            let l = CTLineCreateWithAttributedString(NSAttributedString(string: String(line), attributes: attrs))
            return Double(CTLineGetTypographicBounds(l, nil, nil, nil))
        }.max() ?? 0
        return widest + 8
    }

    /// Fit cards once the whole scene is known: a card's content is every later (or same-beat) mark that starts inside it.
    public static func fitCardsAcrossBeats(_ beats: [Beat], canvas: SIMD2<Float>) -> [Beat] {
        var out = beats
        for (bi, beat) in beats.enumerated() {
            for (ci, card) in beat.marks.enumerated() where card.do == "card" {
                guard let r = card.rect, r.count == 4 else { continue }
                let (cx0, cy0, cx1, cy1) = (r[0], r[1], r[0] + r[2], r[1] + r[3])
                var u: (Double, Double, Double, Double)?
                for bj in bi..<beats.count {
                    for (mj, m) in beats[bj].marks.enumerated() where m.do != "card" && !(bj == bi && mj == ci) {
                        guard let e = extent(m), e.0 >= cx0 - 4, e.1 >= cy0 - 4, e.0 <= cx1, e.1 <= cy1 else { continue }
                        let c = (e.0, e.1, min(e.2, cx1), min(e.3, cy1))
                        u = u.map { (min($0.0, c.0), min($0.1, c.1), max($0.2, c.2), max($0.3, c.3)) } ?? c
                    }
                }
                guard let u else { continue }
                let nx0 = max(cx0, u.0 - 32), ny0 = max(cy0, u.1 - 28 - 24)
                let nx1 = min(cx1, max(u.2 + 32, nx0 + 280)), ny1 = min(cy1, max(u.3 + 32, ny0 + 180))
                guard (nx1 - nx0) * (ny1 - ny0) * 1.6 < r[2] * r[3] else { continue }
                out[bi].marks[ci].rect = [nx0, ny0, nx1 - nx0, ny1 - ny0]
            }
        }
        return out
    }

    /// A card much bigger than what is drawn on it looks empty. Shrink it to its content (marks of the same beat that lie
    /// inside it) plus room for the header and padding. Cards with nothing on them are left alone.
    public static func fitCards(_ marks: [Mark], canvas: SIMD2<Float>) -> [Mark] {
        var out = marks
        for (i, card) in marks.enumerated() where card.do == "card" {
            guard let r = card.rect ?? card.at.flatMap({ at in card.w.flatMap { w in card.h.map { [at[0], at[1], w, $0] } } }), r.count == 4 else { continue }
            let (cx0, cy0, cx1, cy1) = (r[0], r[1], r[0] + r[2], r[1] + r[3])
            var u: (Double, Double, Double, Double)?
            for (j, m) in marks.enumerated() where j != i && m.do != "card" {
                guard let e = extent(m), e.0 >= cx0 - 4, e.1 >= cy0 - 4, e.0 <= cx1, e.1 <= cy1 else { continue }
                let clipped = (e.0, e.1, min(e.2, cx1), min(e.3, cy1))
                u = u.map { (min($0.0, clipped.0), min($0.1, clipped.1), max($0.2, clipped.2), max($0.3, clipped.3)) } ?? clipped
            }
            guard let u else { continue }
            let nx0 = max(cx0, u.0 - 32), ny0 = max(cy0, u.1 - 28 - 24)
            let nx1 = min(cx1, max(u.2 + 32, nx0 + 280)), ny1 = min(cy1, max(u.3 + 32, ny0 + 180))
            let newArea = (nx1 - nx0) * (ny1 - ny0)
            guard newArea * 1.6 < r[2] * r[3] else { continue }       // only worth changing when clearly too big
            out[i].rect = [nx0, ny0, nx1 - nx0, ny1 - ny0]
            out[i].at = nil; out[i].w = nil; out[i].h = nil
        }
        return out
    }
}
