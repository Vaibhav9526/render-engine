import Foundation

/// Pure animation curves for the notch surface. No AppKit, so every function can be unit-tested.
public enum WaveformMath {
    /// Equalizer bar heights in 0...1, one per bar. Each bar is two phase-shifted sines scaled by `level`
    /// (clamped to 0...1) and never drops below 0.12, so an idle bar still shows as a dot.
    public static func barHeights(count: Int, time: Double, level: Float) -> [Float] {
        guard count > 0 else { return [] }
        let scale = level.isFinite ? min(max(level, 0), 1) : 0
        return (0..<count).map { i in
            let phase = Double(i) * 0.9
            let wave = sin(time * 7.0 + phase) + sin(time * 3.1 + phase * 1.7)
            let unit = Float(wave * 0.25 + 0.5)
            return max(unit * scale, 0.12)
        }
    }

    /// Dot opacities in 0.25...1 for a pulse that travels left to right across `count` dots.
    public static func dotPulse(count: Int, time: Double) -> [Float] {
        guard count > 0 else { return [] }
        return (0..<count).map { i in
            let phase = time * 4.0 - Double(i) * (2 * Double.pi / Double(count))
            let unit = Float((sin(phase) + 1) / 2)
            return 0.25 + 0.75 * unit
        }
    }

    /// Smoothstep easing: 0 at `t <= 0`, 1 at `t >= 1`, and monotone in between.
    public static func ease(_ t: Double) -> Double {
        let x = min(max(t, 0), 1)
        return x * x * (3 - 2 * x)
    }
}
