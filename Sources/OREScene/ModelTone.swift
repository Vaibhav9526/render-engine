import Foundation

/// Decides when a model that floats on the screen needs a backing. A silver cutaway on a dark screen reads fine on its own; a dark
/// model on a dark screen (or a light one on a light screen) disappears, so it gets a solid backdrop of the opposite tone.
public enum ModelTone {
    private static let light: Set<String> = ["steel", "alu", "chrome", "titanium", "glass", "paper", "ceramic", "plastic", "white", "gloss",
                                             "cream", "sky", "water", "gold", "brass", "glow", "yellow", "butter", "sun"]
    private static let dark: Set<String> = ["iron", "black", "rubber", "wood", "ink", "paint", "copper", "tan", "red", "blue", "leaf", "green"]

    /// Mean brightness of the model, 0...1, from its material and colour names.
    public static func luminance(parts: [StagePart]) -> Double {
        var total = 0.0, count = 0.0
        for part in parts {
            let words = ((part.color ?? part.mat ?? "") as String).lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init)
            let value: Double = words.contains(where: light.contains) ? 0.7 : words.contains(where: dark.contains) ? 0.25 : 0.5
            total += value; count += 1
        }
        return count > 0 ? total / count : 0.5
    }

    /// "light" or "dark" when the model and the screen are too close in brightness, else nil. Nil `backdrop` means unknown: no backing.
    public static func backing(parts: [StagePart], backdrop: Double?) -> String? {
        guard let backdrop, backdrop.isFinite else { return nil }
        return abs(luminance(parts: parts) - backdrop) < 0.3 ? (backdrop < 0.5 ? "light" : "dark") : nil
    }
}
