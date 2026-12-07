import Foundation
import OREScene

/// Keeps a drawing on the subject the person named. "Draw a Rubik's cube" must not come back as a plain cube.
///
/// Two parts: `directive` goes into the question so the model is told the exact subject, and `check` reads the finished
/// answer and reports when the subject's words never appear on the card, the labels or the model's part names.
public enum SubjectGuard {
    private static let verbs = ["draw", "sketch", "show", "render", "illustrate", "build", "make", "model", "create", "paint"]
    private static let fillers: Set<String> = ["a", "an", "the", "me", "us", "some", "one", "please", "simple", "small", "big", "little",
                                                "quick", "nice", "cute", "3d", "2d", "model", "drawing", "picture", "diagram", "sketch",
                                                "of", "for", "my", "your", "in", "with", "on", "and", "to", "how", "it", "this", "that"]
    private static let aliases = ["rubic": "rubik", "rubix": "rubik", "rubick": "rubik", "rubiks": "rubik", "rubics": "rubik"]

    /// What the person asked to be drawn, or nil for an ordinary question.
    public static func subject(of question: String) -> String? {
        let words = question.lowercased().replacingOccurrences(of: "’", with: "'")
            .components(separatedBy: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "'")).inverted).filter { !$0.isEmpty }
        guard let at = words.firstIndex(where: { verbs.contains($0) }) else { return nil }
        let rest = words[(at + 1)...].prefix(6).filter { !fillers.contains($0) }
        let text = rest.joined(separator: " ")
        return text.isEmpty ? nil : text
    }

    /// The words a drawing of `subject` has to carry, normalised (possessives and plurals dropped, spelling variants merged).
    public static func tokens(of subject: String) -> [String] {
        subject.lowercased().replacingOccurrences(of: "’", with: "'").split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init).filter { !$0.isEmpty && !fillers.contains($0) }.map(normalise).filter { $0.count >= 3 }
    }

    static func normalise(_ word: String) -> String {
        var w = word
        if w.hasSuffix("s") && !w.hasSuffix("ss") && w.count > 3 { w.removeLast() }
        if w.hasSuffix("s") && aliases[w + "s"] == nil && aliases[w] == nil && w.count > 4 { /* keep */ }
        return aliases[word] ?? aliases[w] ?? w
    }

    /// Added to the question: names the exact subject and forbids substituting a simpler object.
    public static func directive(for subject: String?) -> String {
        guard let subject else { return "" }
        return """

        The person asked you to DRAW: "\(subject)". Draw exactly that, not a simpler or more generic object. Put its name in the card title, \
        build the features that make it that object and not its plain relative (a Rubik's cube is a 3 by 3 grid of coloured stickers on \
        every face, not a plain cube; a clock has a face, numbers and hands), and label parts only if they exist in the drawing.
        """
    }

    public struct Report: Equatable {
        public var subject: String
        public var missing: [String]
        public var ok: Bool { missing.isEmpty }
    }

    /// The words on the drawing: card titles, texts, tags, labels, assembly and part names.
    static func evidence(_ beats: [Beat]) -> String {
        var pieces: [String] = []
        for beat in beats {
            for mark in beat.marks {
                if let text = mark.text { pieces.append(text) }
                if let assembly = mark.assembly { pieces.append(assembly) }
                if let name = mark.partName { pieces.append(name) }
                for part in mark.parts ?? [] { if let name = part.name { pieces.append(name) } }
            }
        }
        return pieces.joined(separator: " ").lowercased().replacingOccurrences(of: "_", with: " ")
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map { normalise(String($0)) }.joined(separator: " ")
    }

    /// nil when the person did not ask for a drawing or the answer drew nothing (a talk answer has nothing to check).
    public static func check(question: String, beats: [Beat]) -> Report? {
        guard let subject = subject(of: question) else { return nil }
        let drew = beats.contains { $0.marks.contains { ["card", "stage3d"].contains($0.kind) } }
        guard drew else { return nil }
        let words = evidence(beats)
        let missing = tokens(of: subject).filter { !words.contains($0) }
        return Report(subject: subject, missing: missing)
    }
}
