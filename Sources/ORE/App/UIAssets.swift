import AppKit

/// Menu-bar artwork, notch marks, and the original Pen Buddy fallback.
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
        guard let fallback = load(state, "pdf", "menubar") else { return nil }
        guard let mark = menuMark else {
            fallback.isTemplate = true
            return fallback
        }
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            let inset: CGFloat = state == "idle" ? 2 : 3
            mark.draw(in: rect.insetBy(dx: inset, dy: inset).offsetBy(dx: 0, dy: state == "idle" ? 0 : 2))
            NSColor.black.setFill()
            switch state {
            case "listening":
                NSBezierPath(ovalIn: NSRect(x: 8, y: 2, width: 2, height: 2)).fill()
            case "thinking":
                for x in [5.5, 8.25, 11.0] {
                    NSBezierPath(ovalIn: NSRect(x: x, y: 2.25, width: 1.5, height: 1.5)).fill()
                }
            case "speaking":
                NSBezierPath(roundedRect: NSRect(x: 5, y: 2.25, width: 8, height: 1.5), xRadius: 0.75, yRadius: 0.75).fill()
            default: break
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    private static let menuMark = load("icon-light", "svg", "reference")
    private static let notchOpen = load("notch-open", "svg", "reference")
    private static let notchBlink = load("notch-blink", "svg", "reference")

    static func drawNotchMascot(in rect: NSRect, mouth: Mouth, blinking: Bool) {
        guard let mark = blinking ? notchBlink : notchOpen else {
            NSColor(calibratedWhite: 0.96, alpha: 1).setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: -2, dy: -2)).fill()
            drawMascot(in: rect, mouth: mouth, blinking: blinking)
            return
        }
        let width = rect.width
        let height = width * mark.size.height / mark.size.width
        let lift: CGFloat = mouth == .closed || mouth == .flat ? 0 : 1
        mark.draw(in: NSRect(x: rect.midX - width / 2, y: rect.midY - height / 2 + lift,
                             width: width, height: height))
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
