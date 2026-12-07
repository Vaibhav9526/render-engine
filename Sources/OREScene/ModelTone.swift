import Foundation

/// Decides when a model that floats on the screen needs a backing. A silver cutaway or a colourful model on a dark screen reads fine
/// on its own; only a model made of plain dark parts on a dark screen (or plain light parts on a light one) disappears, and then it
/// gets a backdrop of the opposite tone.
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

    /// "light" or "dark" when a mostly plain model and the screen are too close in brightness, else nil. Nil `backdrop`: no backing.
    public static func backing(parts: [StagePart], backdrop: Double?) -> String? {
        guard let backdrop, backdrop.isFinite, neutralShare(parts: parts) >= 0.7 else { return nil }
        return abs(luminance(parts: parts) - backdrop) < 0.28 ? (backdrop < 0.5 ? "light" : "dark") : nil
    }
}
