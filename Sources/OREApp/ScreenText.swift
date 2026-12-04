import CoreGraphics
import Foundation
import ImageIO
import OREScene
import Vision

/// Finds the real text on a screenshot with Apple Vision, as word and line boxes in canvas points (top-left origin).
/// The screenshot is the canvas, so Vision's normalised boxes scale straight to canvas points; Vision's origin is bottom-left,
/// so y is flipped. The Vision call is synchronous and slow (accurate level): run it off the main thread.
public enum ScreenText {
    // MARK: pure geometry (no Vision), testable on its own

    /// A Vision box (normalised 0...1, bottom-left origin) as a canvas rectangle (points, top-left origin).
    public static func canvasRect(normalised r: CGRect, canvas: CGSize) -> CGRect {
        CGRect(x: r.minX * canvas.width, y: (1 - r.maxY) * canvas.height,
               width: r.width * canvas.width, height: r.height * canvas.height)
    }

    /// The ranges of the whitespace-separated words in a string.
    public static func wordRanges(in text: String) -> [Range<String.Index>] {
        var out: [Range<String.Index>] = []
        var start: String.Index?
        var i = text.startIndex
        while i < text.endIndex {
            if text[i].isWhitespace {
                if let s = start { out.append(s..<i); start = nil }
            } else if start == nil { start = i }
            i = text.index(after: i)
        }
        if let s = start { out.append(s..<text.endIndex) }
        return out
    }

    /// Word boxes by splitting a line's box in proportion to the characters (a fallback when Vision gives no per-word box).
    public static func proportionalWords(_ text: String, in line: CGRect, confidence: Float = 1) -> [ScreenTextBox] {
        let total = max(text.count, 1)
        return wordRanges(in: text).map { range in
            let lo = text.distance(from: text.startIndex, to: range.lowerBound)
            let hi = text.distance(from: text.startIndex, to: range.upperBound)
            let rect = CGRect(x: line.minX + line.width * CGFloat(lo) / CGFloat(total), y: line.minY,
                              width: line.width * CGFloat(hi - lo) / CGFloat(total), height: line.height)
            return ScreenTextBox(text: String(text[range]), rect: rect, confidence: confidence, isLine: false)
        }
    }

    // MARK: Vision

    /// Recognise the text of an image file. `canvas` is the size the boxes are reported in (the screenshot's canvas).
    public static func recognize(file url: URL, canvas: CGSize) -> [ScreenTextBox] {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return [] }
        return recognize(image: image, canvas: canvas)
    }

    public static func recognize(image: CGImage, canvas: CGSize) -> [ScreenTextBox] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false   // names and UI labels, not prose: do not "correct" them
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        guard (try? handler.perform([request])) != nil else { return [] }
        var boxes: [ScreenTextBox] = []
        for observation in request.results ?? [] {
            guard let candidate = observation.topCandidates(1).first else { continue }
            let text = candidate.string
            let line = canvasRect(normalised: observation.boundingBox, canvas: canvas)
            boxes.append(ScreenTextBox(text: text, rect: line, confidence: candidate.confidence, isLine: true))
            let ranges = wordRanges(in: text)
            guard ranges.count > 1 else { continue }
            for range in ranges {
                if let observed = try? candidate.boundingBox(for: range) {
                    let rect = canvasRect(normalised: observed.boundingBox, canvas: canvas)
                    boxes.append(ScreenTextBox(text: String(text[range]), rect: rect, confidence: candidate.confidence, isLine: false))
                } else {
                    boxes.append(contentsOf: proportionalWords(text, in: line, confidence: candidate.confidence)
                        .filter { $0.text == String(text[range]) }.prefix(1))
                }
            }
        }
        return boxes
    }

    /// Off the main thread; resolves when Vision is done.
    public static func recognizeInBackground(file url: URL, canvas: CGSize) async -> [ScreenTextBox] {
        await Task.detached(priority: .userInitiated) { recognize(file: url, canvas: canvas) }.value
    }
}
