import CoreGraphics

/// A guide follows the same leader fraction and the same grapheme edges as the ink pass.
public enum GuideInkTip {
    public static func position(anchor: CGPoint, attach: CGPoint, rect: CGRect, leaderProgress: Double,
                                visibleCharacters: Double, characterCount: Int, glyphEdges: [Float]?) -> CGPoint {
        guard visibleCharacters > 0, characterCount > 0 else {
            let t = CGFloat(min(max(leaderProgress, 0), 1))
            return CGPoint(x: anchor.x + (attach.x - anchor.x) * t, y: anchor.y + (attach.y - anchor.y) * t)
        }
        let visible = min(visibleCharacters, Double(characterCount))
        var fraction = visible / Double(characterCount)
        if let edges = glyphEdges, edges.count == characterCount + 1, let first = edges.first, let last = edges.last, last > first {
            let i = min(Int(visible), characterCount - 1)
            let x = edges[i] + Float(visible - Double(i)) * (edges[i + 1] - edges[i])
            fraction = Double((x - first) / (last - first))
        }
        // The renderer writes left to right on both sides of the model.
        return CGPoint(x: rect.minX + rect.width * fraction, y: rect.minY + rect.height * 0.84)
    }
}
