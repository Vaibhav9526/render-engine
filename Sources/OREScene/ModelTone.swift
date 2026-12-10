import CoreGraphics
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

    /// "light" when the space under the model is busy (at least `BackdropTiles.busyShare` of its tiles hold words, controls or photo
    /// detail), nil on calm space of any brightness: a light page with nothing under the model keeps the model floating. Without a
    /// screenshot (offline evaluation) the older whole-screen rule applies: a light screen counts as a busy page.
    public static func backing(parts: [StagePart], backdrop: Double?, tiles: BackdropTiles? = nil, under rect: CGRect? = nil,
                               canvas: CGSize? = nil) -> String? {
        guard !parts.isEmpty else { return nil }
        if let tiles, let rect, let canvas {
            return tiles.busyShare(in: rect, canvas: canvas) >= BackdropTiles.busyShare ? "light" : nil
        }
        guard let backdrop, backdrop.isFinite else { return nil }
        return backdrop >= lightScreen ? "light" : nil
    }
}
