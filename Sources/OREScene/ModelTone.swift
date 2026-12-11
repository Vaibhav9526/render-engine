import CoreGraphics
import Foundation

/// Decides when a model that floats on the screen needs a backing. The owner's rule (2026-12-12): the model is always transparent on
/// the screen, except when it would melt into what is behind it, a grey, white or black model over a backdrop of about its own
/// brightness (a dark engine on a dark page, a white cup on a white page, a grey machine over a black-and-white page): then it sits on
/// a white card. Coloured models stand out on any screen and never get one.
public enum ModelTone {
    private static let neutralLight: Set<String> = ["steel", "alu", "chrome", "titanium", "glass", "paper", "ceramic", "white", "gloss",
                                                    "cream", "plastic", "grey", "gray", "silver"]
    private static let neutralDark: Set<String> = ["iron", "black", "rubber", "wood", "ink", "dark"]

    private static func words(_ part: StagePart) -> [String] {
        ((part.color ?? part.mat ?? "") as String).lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init)
    }

    /// Share of parts that are plain grey, white or black. Coloured parts (red, blue, copper, gold ...) stand out on any screen.
    static func neutralShare(parts: [StagePart]) -> Double {
        guard !parts.isEmpty else { return 0 }
        let neutral = parts.filter { part in
            let w = words(part)
            return w.isEmpty || w.contains(where: neutralLight.contains) || w.contains(where: neutralDark.contains)
        }
        return Double(neutral.count) / Double(parts.count)
    }

    /// Mean brightness of the plain parts, 0...1.
    public static func luminance(parts: [StagePart]) -> Double {
        var total = 0.0, count = 0.0
        for part in parts {
            let w = words(part)
            if w.contains(where: neutralDark.contains) { total += 0.2; count += 1 }
            else if w.contains(where: neutralLight.contains) { total += 0.72; count += 1 }
        }
        return count > 0 ? total / count : 0.5
    }

    /// A backdrop tile "matches" the model when their brightness differs by less than this.
    public static let mergeGap = 0.22
    /// The share of matching tiles under the model at which it would melt in.
    public static let mergeShare = 0.35

    /// "light" (a white card) when a mostly plain model would melt into the backdrop under it, nil (transparent) otherwise.
    public static func backing(parts: [StagePart], backdrop: Double?, tiles: BackdropTiles? = nil, under rect: CGRect? = nil,
                               canvas: CGSize? = nil) -> String? {
        guard !parts.isEmpty, neutralShare(parts: parts) >= 0.6 else { return nil }
        let model = luminance(parts: parts)
        if let tiles, let rect, let canvas {
            let lumas = tiles.lumas(in: rect, canvas: canvas)
            guard !lumas.isEmpty else { return nil }
            let matching = Double(lumas.filter { abs($0 - model) < mergeGap }.count) / Double(lumas.count)
            return matching >= mergeShare ? "light" : nil
        }
        guard let backdrop, backdrop.isFinite else { return nil }
        return abs(backdrop - model) < mergeGap ? "light" : nil
    }
}
