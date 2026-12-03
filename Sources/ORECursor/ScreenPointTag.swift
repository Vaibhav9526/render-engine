import Foundation

public struct ScreenPointTag: Codable {
    public let x: Double
    public let y: Double
    public let screen: Int

    public init(x: Double, y: Double, screen: Int = 1) {
        self.x = x
        self.y = y
        self.screen = screen
    }

    /// Maps top-left screenshot pixels to global bottom-left AppKit points.
    public func location(in display: CGRect, screenshotPixels: CGSize) -> CGPoint? {
        guard x.isFinite, y.isFinite, !display.isEmpty,
              screenshotPixels.width.isFinite, screenshotPixels.height.isFinite,
              screenshotPixels.width > 0, screenshotPixels.height > 0 else { return nil }
        let fractionX = min(max(x / screenshotPixels.width, 0), 1)
        let fractionY = min(max(y / screenshotPixels.height, 0), 1)
        return CGPoint(x: display.minX + fractionX * display.width, y: display.maxY - fractionY * display.height)
    }

    private static let pattern = try? NSRegularExpression(
        pattern: #"\[POINT:(?:none|(-?[0-9]+(?:\.[0-9]+)?)\s*,\s*(-?[0-9]+(?:\.[0-9]+)?):([^:\]\r\n]+?)(?::screen([1-9][0-9]*))?)\]"#
    )

    public static func extract(from text: String) -> (speech: String, cues: [(point: ScreenPointTag, label: String, word: Int)]) {
        let matches = pattern?.matches(in: text, range: NSRange(text.startIndex..., in: text)) ?? []
        var speech = ""
        var cues: [(point: ScreenPointTag, label: String, word: Int)] = []
        var end = text.startIndex
        for match in matches {
            guard let range = Range(match.range, in: text) else { continue }
            speech += text[end..<range.lowerBound]
            if range.upperBound != text.endIndex, let previous = speech.last,
               previous.isLetter || previous.isNumber,
               text[range.upperBound].isLetter || text[range.upperBound].isNumber {
                speech += " "
            }
            end = range.upperBound
            func capture(_ index: Int) -> Substring? {
                Range(match.range(at: index), in: text).map { text[$0] }
            }
            guard let x = capture(1).flatMap({ Double($0) }), x.isFinite,
                  let y = capture(2).flatMap({ Double($0) }), y.isFinite,
                  let label = capture(3)?.trimmingCharacters(in: .whitespaces), !label.isEmpty else { continue }
            let screenNumber = capture(4) ?? "1"
            guard let screen = Int(screenNumber) else { continue }
            let word = max(speech.split(whereSeparator: \.isWhitespace).count - 1, 0)
            cues.append((ScreenPointTag(x: x, y: y, screen: screen), String(label.prefix(28)), word))
        }
        speech += text[end...]
        return (matches.isEmpty ? text : speech.split(whereSeparator: \.isWhitespace).joined(separator: " "), cues)
    }
}
