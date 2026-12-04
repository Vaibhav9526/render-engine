import OREScene
import simd

/// Resolves authored actions once so sampling only has to look up the current movement and cycles.
struct StudioPartAnimation {
    /// Pose keyframes have an authored viewpoint by default, so a return to the same pose
    /// returns to the same screen positions. The turntable still applies to unkeyed models.
    static func defaultOrbit(for parts: [StagePart]) -> Float {
        let hasChangingPose = parts.contains { part in
            guard let keys = part.pose, let first = keys.first else { return false }
            return keys.dropFirst().contains { $0.rotation != first.rotation }
        }
        return hasChangingPose ? 0 : StageFraming.radiansPerSecond
    }

    private struct Cycle {
        let start: Float
        let axis: SIMD3<Float>
        let period: Float
        var amplitude: Float = 0

        func phase(at time: Float) -> Float {
            (time - start).truncatingRemainder(dividingBy: period) * (2 * .pi / period)
        }
    }

    private struct Travel {
        let start: Float
        let duration: Float
        let from: SIMD3<Float>
        let to: SIMD3<Float>

        func value(at time: Float) -> SIMD3<Float> {
            let t = duration > 0 ? min(1, max(0, (time - start) / duration)) : 1
            return from + (to - from) * (t * t * (3 - 2 * t))
        }
    }

    private let rest: SIMD3<Float>
    private var spins: [Cycle] = []
    private var bobs: [Cycle] = []
    private var moves: [Travel] = []
    var spinsContinuously: Bool { !spins.isEmpty }
    private(set) var displacement: Float = 0

    init(rest: SIMD3<Float>, actions: [StagePartAction]) {
        self.rest = rest
        for action in actions.prefix(256) {
            switch action {
            case .spin(let start, let direction, let period):
                if let axis = Self.unit(direction), start.isFinite, period.isFinite, period >= 0.15 {
                    spins.append(Cycle(start: start, axis: axis, period: period))
                }
            case .bob(let start, let direction, let period, let amplitude):
                if let axis = Self.unit(direction), start.isFinite, period.isFinite, period >= 0.15,
                   (-10_000...10_000).contains(amplitude) {
                    bobs.append(Cycle(start: start, axis: axis, period: period, amplitude: amplitude))
                }
            case .move(let start, let to, let duration):
                guard [to.x, to.y, to.z].allSatisfy({ (-10_000...10_000).contains($0) }),
                      start.isFinite, (0...3_600).contains(duration) else { continue }
                let from = moves.last?.value(at: start) ?? rest
                moves.append(Travel(start: start, duration: duration, from: from, to: to))
            }
        }
        displacement = (moves.map { simd_distance($0.to, rest) }.max() ?? 0) + (bobs.map { abs($0.amplitude) }.max() ?? 0)
    }

    func translation(at time: Float) -> SIMD3<Float> {
        var offset = (moves.last { $0.start <= time }?.value(at: time) ?? rest) - rest
        if let bob = bobs.last(where: { $0.start <= time }) {
            offset += bob.axis * (bob.amplitude * sin(bob.phase(at: time)))
        }
        return offset
    }

    func rotation(at time: Float) -> float4x4 {
        var value = simd_quatf(angle: 0, axis: SIMD3(0, 1, 0))
        for (index, spin) in spins.enumerated() where spin.start <= time {
            let end = index + 1 < spins.count ? min(time, spins[index + 1].start) : time
            value *= simd_quatf(angle: spin.phase(at: end), axis: spin.axis)
        }
        return float4x4(value)
    }

    private static func unit(_ direction: SIMD3<Float>) -> SIMD3<Float>? {
        let length = simd_length(direction)
        return length.isFinite && length > 0.0001 ? direction / length : nil
    }
}
