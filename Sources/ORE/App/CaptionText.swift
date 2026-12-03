import Foundation

/// Splits a spoken sentence into the part already said and the part still to come.
public enum CaptionText {
    /// `spokenWords` is the index of the word being said now (it counts as spoken); -1 means none yet.
    public static func split(_ text: String, spokenWords index: Int) -> (spoken: String, rest: String) {
        guard index >= 0 else { return ("", text) }
        var words = 0
        var inWord = false
        var cut = text.endIndex
        for i in text.indices {
            let isSpace = text[i].isWhitespace
            if !isSpace && !inWord {
                if words == index + 1 { cut = i; break }
                words += 1
                inWord = true
            } else if isSpace {
                inWord = false
            }
        }
        return (String(text[text.startIndex..<cut]), String(text[cut...]))
    }
}
