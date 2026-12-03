import Foundation

/// Turns the model's streamed text (JSON Lines, one beat per line) into validated beats as soon as each line completes.
public final class BeatStreamParser {
    private var buffer = ""
    private let canvas: SIMD2<Float>
    private let liveGuidance: Bool
    public private(set) var skipped = 0

    public init(canvas: SIMD2<Float>, liveGuidance: Bool = false) {
        self.canvas = canvas
        self.liveGuidance = liveGuidance
    }

    /// Feed a chunk of streamed text; returns every beat completed by it.
    public func feed(_ chunk: String) -> [Beat] {
        buffer += chunk
        var out: [Beat] = []
        while let nl = buffer.firstIndex(of: "\n") {
            let line = String(buffer[buffer.startIndex..<nl])
            buffer = String(buffer[buffer.index(after: nl)...])
            if let b = parse(line) { out.append(b) }
        }
        return out
    }

    /// The stream ended: parse whatever is left without a trailing newline.
    public func finish() -> [Beat] {
        let rest = buffer
        buffer = ""
        return parse(rest).map { [$0] } ?? []
    }

    private func parse(_ raw: String) -> Beat? {
        let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard line.hasPrefix("{"), let json = SceneValidator.extractJSON(line), let data = json.data(using: .utf8) else {
            if !line.isEmpty, !line.hasPrefix("```") { skipped += 1 }
            return nil
        }
        // Tolerate a model that wraps the beat as {"beats":[...]} on one line.
        if let wrapper = try? JSONDecoder().decode(Scene.self, from: data), !wrapper.beats.isEmpty, wrapper.beats.count >= 1,
           (try? JSONDecoder().decode(Beat.self, from: data)) == nil {
            return wrapper.beats.compactMap { SceneValidator.clean($0, canvas: canvas, liveGuidance: liveGuidance) }.first
        }
        guard let beat = try? JSONDecoder().decode(Beat.self, from: data) else { skipped += 1; return nil }
        return SceneValidator.clean(beat, canvas: canvas, liveGuidance: liveGuidance)
    }
}
