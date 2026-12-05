import Foundation

/// How a mark draws itself on, as pure functions of time. No UI, no Metal: the renderer feeds in the elapsed time of
/// the mark's own planned slot and reads back how much of the stroke is visible (or how big the tag is).
///
/// Source of the numbers: the durations and the "tag pops in, rings dash and move 14 pt/s" behaviour are OBSERVED in the
/// owner's recordings of the real product; the easing shapes and the spring constants below are OUR CHOICE (the original
/// constants are unrecoverable). See docs/animation/cursor-and-marks.md.
public enum MarkDrawOn {
    /// What curve a mark kind uses. `.linear` is the old behaviour and stays for every other mark.
    public enum Curve: Equatable {
        case linear
        case capsule      // starts at the left end, ease-out, closes with a slight overshoot
        case underline    // left to right
        case guide        // dashed ring / marquee draw-in
        case tag          // spring pop, no stroke
    }

    public static func curve(forKind kind: String) -> Curve {
        switch kind {
        case "capsule": return .capsule
        case "underline": return .underline
        case "ring", "marquee": return .guide
        case "tag": return .tag
        default: return .linear
        }
    }

    // Nominal durations in seconds (observed: about 0.45 / 0.3 / 0.55 / 0.25).
    public static let capsuleDuration = 0.45
    public static let underlineDuration = 0.3
    public static let guideDuration = 0.55
    public static let tagDuration = 0.25
    /// Dash phase speed of an animated ring or marquee, in points per second (observed about 14).
    public static let dashSpeed = 14.0
    /// How far the capsule pen runs past the closing point, as a fraction of the loop (our choice).
    public static let capsuleOvershoot = 0.04

    /// The nominal draw time of a mark kind, or nil when the kind keeps its path-length timing.
    public static func nominalDuration(forKind kind: String) -> Double? {
        switch curve(forKind: kind) {
        case .capsule: return capsuleDuration
        case .underline: return underlineDuration
        case .guide: return guideDuration
        case .tag: return tagDuration
        case .linear: return nil
        }
    }

    /// Unclamped pen progress at normalised time `u` in 0...1. Capsule may exceed 1 (the overshoot); it is exactly 1 at u = 1.
    public static func rawProgress(_ curve: Curve, u: Double) -> Double {
        let t = u.isFinite ? min(max(u, 0), 1) : 1
        switch curve {
        case .linear, .tag: return t
        case .underline: return 1 - (1 - t) * (1 - t)
        case .guide: return 1 - pow(1 - t, 3)
        case .capsule:
            // ease-out cubic with a bump that crosses 1 near u = 0.8 and comes back to exactly 1 at the end
            return (1 - pow(1 - t, 3)) * (1 + capsuleOvershoot * sin(.pi * t))
        }
    }

    /// The visible fraction of the stroke at normalised time `u`: raw progress clamped to 0...1 (the overshoot shows as the
    /// loop closing a little early and holding).
    public static func progress(_ curve: Curve, u: Double) -> Double {
        min(max(rawProgress(curve, u: u), 0), 1)
    }

    /// Same, from the time since the mark started and the mark's planned duration.
    public static func progress(_ curve: Curve, elapsed: Double, duration: Double) -> Double {
        progress(curve, u: duration > 0 ? elapsed / duration : 1)
    }

    // MARK: tag pop

    // Spring constants of the tag pop (our choice): damping ratio 0.54 gives about 4 percent overshoot on a 0.7 start,
    // natural frequency 31.1 rad/s puts the peak near 0.12 s.
    static let tagStart = 0.7
    static let tagSpring = DampedSpring(zeta: 0.54, omega: 31.1)
    static let tagBlendFrom = 0.2

    /// The scale of the popping tag `elapsed` seconds after it starts: 0.7, a rise through 1 to about 1.04 near 0.12 s,
    /// then 1. Exactly 1 from `tagDuration` on.
    public static func tagScale(elapsed: Double) -> Double {
        guard elapsed.isFinite else { return 1 }
        if elapsed <= 0 { return tagStart }
        if elapsed >= tagDuration { return 1 }
        let raw = tagStart + (1 - tagStart) * tagSpring.value(at: elapsed)
        // fade the last 0.05 s into the exact end value so there is no visible step at 0.25 s
        let w = min(max((elapsed - tagBlendFrom) / (tagDuration - tagBlendFrom), 0), 1)
        let blend = w * w * (3 - 2 * w)
        return raw * (1 - blend) + blend
    }

    /// Opacity of the tag: fades in over the first 0.1 s.
    public static func tagOpacity(elapsed: Double) -> Double {
        guard elapsed.isFinite else { return 1 }
        return min(max(elapsed / 0.1, 0), 1)
    }
}
