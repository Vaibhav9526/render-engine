import Foundation

/// Decides when a model that floats on the screen needs a backing, by the rule measured in the real product (docs/clicky-standard.md):
/// on a dark screen a 3D model always floats frameless (crusher, gear train, amoeba, Arduino, fountain, volcano: never a card); on a
/// light or busy screen it always sits on a light-grey card (planet, camera, turbofan, lever), whatever the model's own colour, a
/// black planet included. A dark backing was never seen, and a light one on a dark screen washes the screen out.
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

    /// Screens at least this bright (light pages, busy bright wallpapers) get the light card.
    public static let lightScreen = 0.35

    /// "light" on a light or busy screen, nil on a dark one or when the screen is unknown. `parts` is kept for callers; the product's
    /// rule does not depend on the model's tone.
    public static func backing(parts: [StagePart], backdrop: Double?) -> String? {
        guard let backdrop, backdrop.isFinite, !parts.isEmpty else { return nil }
        return backdrop >= lightScreen ? "light" : nil
    }
}
