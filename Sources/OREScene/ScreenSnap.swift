import CoreGraphics
import Foundation

/// A piece of real text found on the screen: its words as the person reads them, where it is (canvas points, top-left origin)
/// and how sure the recogniser was.
public struct ScreenTextBox: Equatable {
    public var text: String
    public var rect: CGRect
    public var confidence: Float
    /// True for a whole line of text, false for a single word.
    public var isLine: Bool
    public init(text: String, rect: CGRect, confidence: Float = 1, isLine: Bool = false) {
        self.text = text; self.rect = rect; self.confidence = confidence; self.isLine = isLine
    }
}

/// Moves the model's marks onto the text they point at. The model's pixel guesses are off by tens of points; the real text
/// boxes are exact. A mark is moved only when a plausible box is within `reach` points; otherwise it keeps its own geometry.
public enum ScreenSnap {
    public static let reach: CGFloat = 90
    public static let pad: CGFloat = 4
    /// Distance under which a label that names nothing nearby may still snap by proximity alone.
    static let labelledReach: CGFloat = 45
    static let snapped: Set<String> = ["underline", "ring", "capsule", "highlight", "marquee", "point", "tag"]

    public static func apply(to marks: [Mark], boxes: [ScreenTextBox]) -> [Mark] {
        guard !boxes.isEmpty, marks.contains(where: { snapped.contains($0.kind) }) else { return marks }
        let usable = boxes.filter { $0.confidence >= 0.3 && $0.rect.width > 1 && $0.rect.height > 1 }
        guard !usable.isEmpty else { return marks }
        let index = Candidates(usable)
        let labels = marks.compactMap { m -> (CGPoint, String)? in
            guard m.kind == "tag" || m.kind == "point", let t = m.text, let p = m.at else { return nil }
            return (p, t)
        }
        return marks.map { mark in
            guard snapped.contains(mark.kind) else { return mark }
            return snap(mark, index: index, labels: labels)
        }
    }

    /// Like `apply`, for marks that carry only a screenshot location (`screenLocation`, global bottom-left points): they are
    /// mapped into canvas space, snapped, and mapped back.
    public static func apply(to marks: [Mark], boxes: [ScreenTextBox], display: CGRect, canvas: CGSize) -> [Mark] {
        guard display.width > 0, display.height > 0 else { return apply(to: marks, boxes: boxes) }
        let sx = canvas.width / display.width, sy = canvas.height / display.height
        var work = marks
        for i in work.indices where work[i].at == nil {
            if let g = work[i].screenLocation {
                work[i].at = CGPoint(x: (g.x - display.minX) * sx, y: (display.maxY - g.y) * sy)
            }
        }
        let result = apply(to: work, boxes: boxes)
        return zip(marks, result).map { original, new in
            guard original.at == nil, original.screenLocation != nil, let at = new.at else { return new }
            var out = new
            out.at = nil
            out.screenLocation = CGPoint(x: display.minX + at.x / sx, y: display.maxY - at.y / sy)
            return out
        }
    }

    // MARK: matching

    public static func searchTerms(_ question: String) -> [String]? {
        let words = tokens(question)
        let prefixes = [["where", "is"], ["where", "can", "i", "find"], ["point", "to"], ["find"], ["locate"]]
        guard let prefix = prefixes.first(where: { words.starts(with: $0) }) else { return nil }
        var terms = words.dropFirst(prefix.count)
        if terms.first == "the" { terms = terms.dropFirst() }
        if let last = terms.last, ["button", "tab", "menu", "link", "field"].contains(last) { terms = terms.dropLast() }
        return terms.isEmpty ? nil : Array(terms)
    }

    public static func uniqueMatch(_ terms: [String], boxes: [ScreenTextBox]) -> CGRect? {
        let index = Candidates(boxes.filter { $0.confidence >= 0.65 && !$0.rect.isEmpty })
        var hit: CGRect?
        for (box, words) in index.all where words == terms {
            // OCR often returns the same label as both a word and a line.
            if let hit, !hit.contains(CGPoint(x: box.rect.midX, y: box.rect.midY)) { return nil }
            hit = box.rect
        }
        return hit?.insetBy(dx: -pad, dy: -pad)
    }

    private struct Candidates {
        let all: [(box: ScreenTextBox, tokens: [String])]
        init(_ boxes: [ScreenTextBox]) {
            var out: [(box: ScreenTextBox, tokens: [String])] = boxes.map { ($0, ScreenSnap.tokens($0.text)) }
            // A phrase of two to four neighbouring words on one line is a candidate too ("Show both airflow paths").
            let words = boxes.filter { !$0.isLine }
            let rows = Dictionary(grouping: words) { Int(($0.rect.midY / 6).rounded()) }
            for (_, row) in rows {
                let ordered = row.sorted { $0.rect.minX < $1.rect.minX }
                guard ordered.count >= 2 else { continue }
                for start in ordered.indices {
                    for len in 2...4 where start + len <= ordered.count {
                        let slice = Array(ordered[start..<(start + len)])
                        let gapOK = zip(slice, slice.dropFirst()).allSatisfy { $1.rect.minX - $0.rect.maxX < $0.rect.height * 1.2 }
                        guard gapOK else { break }
                        let rect = slice.dropFirst().reduce(slice[0].rect) { $0.union($1.rect) }
                        let text = slice.map(\.text).joined(separator: " ")
                        let box = ScreenTextBox(text: text, rect: rect, confidence: slice.map(\.confidence).min() ?? 1, isLine: false)
                        out.append((box, ScreenSnap.tokens(text)))
                    }
                }
            }
            all = out
        }
    }

    private static let filler: Set<String> = ["the", "a", "an", "this", "that", "button", "tab", "menu", "item", "icon", "link", "field",
                                              "option", "section", "area", "here", "of", "to", "and", "on", "in", "for", "your", "my", "its"]

    static func tokens(_ s: String) -> [String] {
        s.lowercased().split { !($0.isLetter || $0.isNumber) }.map(String.init)
    }

    /// 0...1: how well the label names this text. Exact words 1, containment 0.9, close spellings in between.
    static func similarity(label: [String], text: [String]) -> CGFloat {
        let key = label.filter { !filler.contains($0) }
        guard !key.isEmpty, !text.isEmpty else { return 0 }
        var total: CGFloat = 0
        for q in key { total += text.map { tokenScore(q, $0) }.max() ?? 0 }
        let coverage = total / CGFloat(key.count)
        // A long line that merely contains the word is a weaker match than the word itself.
        let extra = CGFloat(max(0, text.count - key.count))
        return coverage * (1 / (1 + 0.04 * extra))
    }

    private static func tokenScore(_ a: String, _ b: String) -> CGFloat {
        if a == b { return 1 }
        if min(a.count, b.count) >= 3, a.contains(b) || b.contains(a) { return 0.9 }
        let d = editDistance(Array(a), Array(b))
        let s = 1 - CGFloat(d) / CGFloat(max(a.count, b.count))
        return s >= 0.7 ? s : 0
    }

    private static func editDistance(_ a: [Character], _ b: [Character]) -> Int {
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var prev = Array(0...b.count)
        for i in 1...a.count {
            var cur = [i] + Array(repeating: 0, count: b.count)
            for j in 1...b.count { cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1)) }
            prev = cur
        }
        return prev[b.count]
    }

    static func distance(_ p: CGPoint, _ r: CGRect) -> CGFloat {
        hypot(min(max(p.x, r.minX), r.maxX) - p.x, min(max(p.y, r.minY), r.maxY) - p.y)
    }

    static func distance(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let dx = max(0, max(a.minX - b.maxX, b.minX - a.maxX)), dy = max(0, max(a.minY - b.maxY, b.minY - a.maxY))
        return hypot(dx, dy)
    }

    // MARK: per mark

    /// The mark's own (rough) region.
    private static func region(of mark: Mark) -> CGRect? {
        switch mark.kind {
        case "underline":
            guard let pts = mark.points, pts.count >= 2 else { return nil }
            let xs = pts.map(\.x), ys = pts.map(\.y)
            return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
        case "ring":
            guard let c = mark.at else { return nil }
            let r = CGFloat(mark.radius ?? 34)
            return CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)
        case "point", "tag":
            return mark.at.map { CGRect(x: $0.x, y: $0.y, width: 0, height: 0) }
        default:
            if let r = mark.rect { return r }
            guard let at = mark.at else { return nil }
            return CGRect(x: at.x, y: at.y, width: mark.width ?? 0, height: mark.height ?? 0)
        }
    }

    private static func snap(_ mark: Mark, index: Candidates, labels: [(CGPoint, String)]) -> Mark {
        guard let region = region(of: mark) else { return mark }
        let anchor = CGPoint(x: region.midX, y: region.midY)
        var label = mark.text.map(tokens) ?? []
        if label.isEmpty, mark.kind != "tag", mark.kind != "point" {
            let near = labels.filter { hypot($0.0.x - anchor.x, $0.0.y - anchor.y) < reach + max(region.width, region.height) / 2 }
                .min { hypot($0.0.x - anchor.x, $0.0.y - anchor.y) < hypot($1.0.x - anchor.x, $1.0.y - anchor.y) }
            if let near { label = tokens(near.1) }
        }
        let keyed = label.contains { !filler.contains($0) }
        let wideMark = mark.kind == "underline" || mark.kind == "highlight" || mark.kind == "marquee" || mark.kind == "capsule"
        let sized = region.width > 0 || region.height > 0

        var best: (box: ScreenTextBox, score: CGFloat)?
        for (box, toks) in index.all {
            let d = sized ? distance(region, box.rect) : distance(anchor, box.rect)
            guard d <= reach, box.rect.height <= 80 else { continue }
            var score: CGFloat
            if keyed {
                // A label names a word or a phrase: take that sub-box, never the centre of a long line that merely contains it.
                if box.isLine, toks.count > 3 { continue }
                let sim = similarity(label: label, text: toks)
                if sim >= 0.6 { score = 2 * sim - d / reach * 0.5 }
                else if d <= labelledReach { score = 0.3 - d / reach }   // the label names nothing here: proximity only, and only when close
                else { continue }
            } else {
                score = -d / reach
            }
            if wideMark, region.width > 0 {
                let overlap = max(0, min(region.maxX, box.rect.maxX) - max(region.minX, box.rect.minX))
                let union = max(region.maxX, box.rect.maxX) - min(region.minX, box.rect.minX)
                score += overlap / max(union, 1)
                if overlap <= 0 && !keyed { continue }
            } else if !wideMark {
                if box.rect.contains(anchor) { score += 0.5 }
                if box.isLine { score -= 0.15 }   // prefer the word under the pointer to the whole line
            }
            if best == nil || score > best!.score { best = (box, score) }
        }
        guard let target = best?.box.rect else { return mark }
        return place(mark, on: target, region: region)
    }

    private static func place(_ mark: Mark, on box: CGRect, region: CGRect) -> Mark {
        var out = mark
        switch mark.kind {
        case "underline":
            // Vision's box bottom already includes descenders, so 2.5 pt below it clears every glyph. Three points keep the
            // line straight (a two-point line is bowed by the pen).
            let y = box.maxY + 2.5
            out.points = [CGPoint(x: box.minX, y: y), CGPoint(x: box.midX, y: y), CGPoint(x: box.maxX, y: y)]
        case "point", "tag":
            out.at = CGPoint(x: box.midX, y: box.midY)
            if mark.kind == "point" { out.rect = box }
        case "ring":
            let fit = max(max(box.width, box.height) / 2 + pad, 12)
            if max(box.width, box.height) > 3 * 2 * CGFloat(mark.radius ?? 34) { return mark }   // the text is far bigger than the ring: a line, not a target
            if let r = mark.radius, CGFloat(r) > max(60, 2.5 * fit) { return mark }   // a ring round something big, not round this text
            out.at = CGPoint(x: box.midX, y: box.midY)
            out.radius = Double(fit)
        default:  // capsule, highlight, marquee
            let fit = box.insetBy(dx: -pad, dy: -pad)
            if region.width > 2.5 * fit.width + 40 || region.height > 2.5 * fit.height + 40 { return mark }  // a region, not this text
            out.rect = fit
            out.at = nil; out.width = nil; out.height = nil
            out.pad = nil
        }
        return out
    }
}
