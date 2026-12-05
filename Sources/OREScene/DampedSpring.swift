import Foundation

/// An under-damped spring step response as a pure function of time: starts at 0, overshoots 1 by a controlled amount and
/// settles at 1. Shared by the tag pop and the next-step pills. Constants are our choice (see docs/animation).
public struct DampedSpring: Equatable {
    public let zeta: Double
    public let omega: Double

    public init(zeta: Double, omega: Double) {
        self.zeta = min(max(zeta, 0.05), 0.999)
        self.omega = max(omega, 1)
    }

    /// 0 at t = 0, rising through 1 to a peak above 1, settling to 1.
    public func value(at t: Double) -> Double {
        guard t.isFinite else { return 1 }
        if t <= 0 { return 0 }
        let wd = omega * (1 - zeta * zeta).squareRoot()
        let envelope = exp(-zeta * omega * t)
        return 1 - envelope * (cos(wd * t) + zeta * omega / wd * sin(wd * t))
    }

    /// The overshoot above 1 at the first peak.
    public var overshoot: Double { exp(-.pi * zeta / (1 - zeta * zeta).squareRoot()) }
    /// Time of the first peak.
    public var peakTime: Double { .pi / (omega * (1 - zeta * zeta).squareRoot()) }
    /// Time after which the envelope is below `fraction` of the starting distance.
    public func settlingTime(fraction: Double = 0.01) -> Double { -log(max(fraction, 1e-9)) / (zeta * omega) }
}
