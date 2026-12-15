import Foundation

public struct WordTiming: Equatable {
    public var start: Double
    public var end: Double
    public init(start: Double, end: Double) { self.start = start; self.end = end }
}

/// Collapses per-character times into one timing per whitespace-delimited word.
public enum WordAlignment {
    public static func words(characters: [String], starts: [Double], ends: [Double]) -> [WordTiming] {
        var out: [WordTiming] = []
        var inWord = false
        for i in 0..<min(characters.count, starts.count, ends.count) {
            if characters[i].allSatisfy({ $0.isWhitespace }) { inWord = false }
            else if !inWord { out.append(WordTiming(start: starts[i], end: ends[i])); inWord = true }
            else { out[out.count - 1].end = ends[i] }
        }
        return out
    }
}

/// Parses ElevenLabs `/stream/with-timestamps` output (JSON lines with base64 16-bit 24 kHz mono PCM and per-character
/// alignment). Alignment times may count from the start of the stream or from the start of each chunk (docs and servers
/// differ), so a chunk whose times jump back is treated as chunk-relative and shifted by the audio that came before it.
public struct TTSChunkParser {
    public static let sampleRate = 24_000.0
    public private(set) var samples = 0
    private var chars: [String] = []
    private var starts: [Double] = []
    private var ends: [Double] = []
    public private(set) var words: [WordTiming] = []
    public var duration: Double { Double(samples) / Self.sampleRate }
    public init() {}

    /// Returns the PCM carried by the line, or nil if it was not valid JSON.
    public mutating func ingest(line: String) -> [Int16]? {
        guard let data = line.data(using: .utf8), let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        var pcm: [Int16] = []
        if let b64 = obj["audio_base64"] as? String {
            guard let raw = Data(base64Encoded: b64), raw.count.isMultiple(of: 2) else { return nil }
            pcm = raw.withUnsafeBytes { buf in
                (0..<(raw.count / 2)).map { Int16(littleEndian: buf.loadUnaligned(fromByteOffset: $0 * 2, as: Int16.self)) }
            }
        }
        let before = Double(samples) / Self.sampleRate
        if let al = obj["alignment"] as? [String: Any], let c = al["characters"] as? [String],
           let s = al["character_start_times_seconds"] as? [Double], let e = al["character_end_times_seconds"] as? [Double], !c.isEmpty {
            let relative = (s.first ?? 0) + 0.05 < (ends.last ?? 0)
            let base = relative ? before : 0
            chars += c; starts += s.map { $0 + base }; ends += e.map { $0 + base }
            words = WordAlignment.words(characters: chars, starts: starts, ends: ends)
        }
        samples += pcm.count
        return pcm
    }
}

/// How much of a sentence has actually been heard: buffers the output reports as played back, plus wall-clock
/// interpolation inside the buffer being played, capped at its length, so an underrun stops progress instead of
/// letting words and the finish event run ahead of the sound.
public struct PlayedPosition {
    public let sampleRate: Double
    private var queue: [Int] = []
    private var headStart: Double?
    public private(set) var completed = 0
    public init(sampleRate: Double) { self.sampleRate = sampleRate }
    public mutating func scheduled(frames: Int, at now: Double) { if queue.isEmpty { headStart = now }; queue.append(frames) }
    public mutating func playedBack(at now: Double) {
        guard !queue.isEmpty else { return }
        completed += queue.removeFirst()
        headStart = queue.isEmpty ? nil : now
    }
    public func seconds(at now: Double) -> Double {
        let head = queue.first.map { min(Double($0) / sampleRate, max(0, now - (headStart ?? now))) } ?? 0
        return Double(completed) / sampleRate + head
    }
}
