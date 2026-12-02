import Foundation

/// Original synthesised UI sounds. Pure functions that return mono Float PCM, so they are testable without audio hardware.
public enum SoundSynth {
    public static let sampleRate: Double = 44100

    /// Smooth attack/decay envelope, exactly zero at both ends so there are no clicks.
    static func envelope(_ t: Double, _ duration: Double, attack: Double = 0.008) -> Double {
        guard t >= 0, t <= duration else { return 0 }
        let a = min(t / attack, 1)
        let r = 1 - t / duration
        return a * r * r
    }

    /// A short bell-like note: fundamental plus a soft octave and fifth partial.
    public static func note(frequency: Double, duration: Double, gain: Double = 0.3) -> [Float] {
        let n = Int(duration * sampleRate)
        return (0..<n).map { i in
            let t = Double(i) / sampleRate
            let tone = sin(2 * .pi * frequency * t) + 0.35 * sin(2 * .pi * frequency * 2 * t) + 0.12 * sin(2 * .pi * frequency * 3 * t)
            return Float(tone * envelope(t, duration) * gain / 1.5)
        }
    }

    /// Notes laid end to end, each overlapping the previous by `overlap` seconds.
    public static func sequence(_ freqs: [Double], noteDuration: Double, overlap: Double = 0.03, gain: Double = 0.3) -> [Float] {
        let step = Int((noteDuration - overlap) * sampleRate)
        var out = [Float](repeating: 0, count: step * max(freqs.count - 1, 0) + Int(noteDuration * sampleRate))
        for (k, f) in freqs.enumerated() {
            let note = note(frequency: f, duration: noteDuration, gain: gain)
            for (i, s) in note.enumerated() { out[k * step + i] += s }
        }
        return out
    }

    /// Rising pair: the app is listening.
    public static func listenStart() -> [Float] { sequence([659.25, 987.77], noteDuration: 0.16) }
    /// Falling pair: the app stopped listening.
    public static func listenStop() -> [Float] { sequence([987.77, 659.25], noteDuration: 0.14, gain: 0.24) }
    /// Soft major arpeggio when an answer has finished.
    public static func done() -> [Float] { sequence([523.25, 659.25, 783.99], noteDuration: 0.22, gain: 0.26) }
    /// Low blip for errors.
    public static func error() -> [Float] { note(frequency: 196, duration: 0.28, gain: 0.34) }

    /// Felt-pen scratch: band-limited noise that swells and fades over the stroke's duration.
    public static func penScratch(duration: Double, seed: UInt64 = 7) -> [Float] {
        let n = max(Int(duration * sampleRate), 1)
        var rng = SeededRandom(seed: seed)
        var low: Float = 0, band: Float = 0
        return (0..<n).map { i in
            let t = Double(i) / Double(n)
            let white = rng.next() * 2 - 1
            low += 0.18 * (white - low)               // one-pole low-pass
            band += 0.02 * (low - band)               // minus a slower one = band-pass
            let swell = Float(sin(.pi * t) * min(t / 0.05, 1) * min((1 - t) / 0.05, 1))
            return (low - band) * swell * 0.55
        }
    }
}
