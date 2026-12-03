import AppKit

/// Menu-bar icons and the Pen Buddy mascot layers (original artwork, bundled in Resources/UI).
public enum UIAssets {
    public enum Mouth: String, CaseIterable {
        case closed, small, wide, round, smile, flat

        /// Which mouth a spoken word shows: closed for m/b/p, flat for f/v, smile for "ee", wide for a, round for o/u, small otherwise.
        public static func forWord(_ word: String) -> Mouth {
            let w = word.lowercased().filter { $0.isLetter }
            guard let first = w.first else { return .closed }
            if w.contains("ee") || w.contains("ea") { return .smile }
            if let vowel = w.first(where: { "aeiou".contains($0) }) {
                switch vowel {
                case "a": return .wide
                case "o", "u": return .round
                default: return "mbp".contains(first) ? .closed : (("fv".contains(first)) ? .flat : .small)
                }
            }
            return "mbp".contains(first) ? .closed : .small
        }
    }

    private static func load(_ name: String, _ ext: String, _ dir: String) -> NSImage? {
        guard let url = Bundle.module.url(forResource: name, withExtension: ext, subdirectory: "UI/\(dir)") else { return nil }
        return NSImage(contentsOf: url)
    }

    /// Template (tinted by macOS) icon for an assistant state: idle, listening, thinking or speaking.
    public static func menubar(_ state: String) -> NSImage? {
        guard let image = load(state, "pdf", "menubar") else { return nil }
        image.isTemplate = true
        return image
    }

    public static let body = load("body", "svg", "mascot")
    public static let eyesOpen = load("eyes-open", "svg", "mascot")
    public static let eyesClosed = load("eyes-closed", "svg", "mascot")
    public static let mouths: [Mouth: NSImage] = Dictionary(uniqueKeysWithValues: Mouth.allCases.compactMap { m in
        load("mouth-\(m.rawValue)", "svg", "mascot").map { (m, $0) }
    })

    /// Draw the mascot into `rect` with the given mouth and eye state.
    static func drawMascot(in rect: NSRect, mouth: Mouth, blinking: Bool) {
        body?.draw(in: rect)
        (blinking ? eyesClosed : eyesOpen)?.draw(in: rect)
        mouths[mouth]?.draw(in: rect)
    }
}
