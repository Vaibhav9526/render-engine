import CoreText
import Foundation

/// Timing of one handwritten 3D label being written on. Pure: everything is a function of the seconds since the label started and
/// its character count, so the renderer, the previews and the tests all ask the same function.
///
/// Sequence (constants are documented, with their source, in docs/animation/3d-labels.md):
///  1. the leader starts at 0 and eases out from the part toward the label over `leaderDuration`;
///  2. the first letter starts `textLead` seconds later, while the leader is already mostly drawn;
///  3. letters come at `charactersPerSecond`; inside each letter the pen eases out (fast start, slow finish), so the reveal is a
///     run of small strokes rather than a constant sweep;
///  4. the newest letter is drawn heavier (`penStrength`) and the weight fades `penFade` seconds after the last letter;
///  5. when the leader arrives it overshoots the label by up to `overshootPoints` and settles back over `settleDuration`.
public enum LabelWriteOn {
    public static let charactersPerSecond = 24.0
    public static let leaderDuration = 0.35
    public static let textLead = 0.06
    public static let overshootPoints: Float = 1.5
    public static let settleDuration = 0.14
    public static let penFade = 0.16

    public struct State: Equatable {
        /// Fractional glyph progress: 3.5 means three letters written and the fourth half written.
        public var visibleCharacters: Double
        /// 0...1, ease-out; 1 means the leader has reached the label.
        public var leaderProgress: Float
        /// Extra leader length in points beyond the label edge (0 outside the settle window).
        public var leaderOvershoot: Float
        /// 1 while a letter is being written, falling to 0 over `penFade` after the last one.
        public var penStrength: Float
    }

    static func easeOut(_ t: Double) -> Double { let u = 1 - min(1, max(0, t)); return 1 - u * u * u }

    /// Pen position in glyph units: whole letters behind it, the current letter eased out.
    public static func visible(textElapsed: Double, characters: Int) -> Double {
        guard textElapsed > 0, characters > 0 else { return 0 }
        let slots = textElapsed * charactersPerSecond
        if slots >= Double(characters) { return Double(characters) }
        let whole = slots.rounded(.down)
        let t = slots - whole
        return whole + 1 - (1 - t) * (1 - t)
    }

    public static func state(elapsed: Double, characters: Int) -> State {
        guard elapsed.isFinite, elapsed > 0 else { return State(visibleCharacters: 0, leaderProgress: 0, leaderOvershoot: 0, penStrength: 0) }
        let leader = easeOut(elapsed / leaderDuration)
        // The overshoot is a half sine bump that starts as the leader lands and decays to zero.
        let since = elapsed - leaderDuration
        let bump = since > 0 && since < settleDuration ? sin(since / settleDuration * Double.pi) : 0
        let text = elapsed - textLead
        let count = max(0, characters)
        let end = Double(count) / charactersPerSecond
        let pen = text <= 0 ? 0 : (text < end ? 1 : max(0, 1 - (text - end) / penFade))
        return State(visibleCharacters: visible(textElapsed: text, characters: count), leaderProgress: Float(leader),
                     leaderOvershoot: overshootPoints * Float(bump), penStrength: Float(count == 0 ? 0 : pen))
    }

    /// Seconds until the last letter is down (not counting the pen fade).
    public static func duration(characters: Int) -> Double { textLead + Double(max(0, characters)) / charactersPerSecond }

    /// x offsets in points (from the line start) of the N + 1 letter edges of `text`, N = `text.count` (grapheme clusters, so
    /// accents, emoji and CJK are one letter each). Nil when the line has no usable edges (right to left or mixed direction text,
    /// whose caret offsets are not increasing), in which case callers sweep left to right.
    static func glyphEdges(line: CTLine, text: String) -> [Float]? {
        guard !text.isEmpty else { return nil }
        let range = CTLineGetStringRange(line)
        let shown = range.location + range.length
        let total = Float(CTLineGetTypographicBounds(line, nil, nil, nil))
        var edges: [Float] = []
        var utf16 = 0
        for character in text {
            edges.append(utf16 < shown ? Float(CTLineGetOffsetForStringIndex(line, utf16, nil)) : total)
            utf16 += String(character).utf16.count
        }
        edges.append(total)
        for i in 1..<edges.count where edges[i] < edges[i - 1] - 0.01 { return nil }
        return edges.last! > edges.first! ? edges : nil
    }

    /// Letter edges for a label drawn in `fontName` at `size`; nil as above.
    public static func glyphEdges(text: String, fontName: String, size: CGFloat) -> [Float]? {
        InkFonts.ensureRegistered()
        let attrs: [NSAttributedString.Key: Any] = [NSAttributedString.Key(kCTFontAttributeName as String): CTFontCreateWithName(fontName as CFString, size, nil)]
        return glyphEdges(line: CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs)), text: text)
    }
    public static var labelFontName: String { InkFonts.handwriting }
}
