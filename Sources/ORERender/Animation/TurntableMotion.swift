import Foundation

/// The slow turntable of a 3D answer. `angle(at:)` is the rotation about the vertical axis, `pitchWobble(at:)` a small nod of the
/// camera. Both are pure functions of the seconds since the stage started and continuous (the angle keeps counting up, so there
/// is no jump after a full turn). Parameterised so tests can run it fast.
public struct TurntableMotion: Equatable {
    public static let defaultSecondsPerTurn: Float = 14
    public static let defaultEaseIn: Float = 1.5
    public static let defaultPitchAmplitude: Float = 2 * .pi / 180
    public static let defaultPitchPeriod: Float = 6

    public var secondsPerTurn: Float
    /// Seconds over which the speed rises from 0 to full (smoothstep). 0 starts at full speed.
    public var easeIn: Float
    public var pitchAmplitude: Float
    public var pitchPeriod: Float

    public init(secondsPerTurn: Float = defaultSecondsPerTurn, easeIn: Float = defaultEaseIn,
                pitchAmplitude: Float = defaultPitchAmplitude, pitchPeriod: Float = defaultPitchPeriod) {
        self.secondsPerTurn = max(0.1, secondsPerTurn)
        self.easeIn = max(0, easeIn)
        self.pitchAmplitude = pitchAmplitude
        self.pitchPeriod = pitchPeriod
    }

    /// Radians per second at full speed.
    public var omega: Float { 2 * .pi / secondsPerTurn }

    /// Rotation in radians at `time`: the integral of omega * smoothstep(t / easeIn).
    public func angle(at time: Float) -> Float {
        let t = max(0, time)
        guard easeIn > 0 else { return omega * t }
        if t >= easeIn { return omega * (easeIn / 2 + (t - easeIn)) }
        let u = t / easeIn
        return omega * easeIn * (u * u * u - u * u * u * u / 2)
    }

    /// Camera pitch offset in radians; grows in over the same ease so the first frame is undisturbed.
    public func pitchWobble(at time: Float) -> Float {
        guard pitchPeriod > 0, pitchAmplitude != 0 else { return 0 }
        let t = max(0, time)
        let grow = easeIn > 0 ? min(1, t / easeIn) : 1
        return pitchAmplitude * sin(2 * .pi * t / pitchPeriod) * grow * grow * (3 - 2 * grow)
    }
}
