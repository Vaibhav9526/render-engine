import simd

private struct VectorTween {
    let from: StageVector
    let to: StageVector
    let start: Float
    let duration: Float

    func value(at age: Float) -> StageVector {
        from + (to - from) * stageFraction(age - start, duration)
    }
}

private enum Travel {
    case fixed(StageVector)
    case tween(VectorTween)
    case path([StageVector], start: Float, period: Float, loop: Bool)

    func position(at age: Float) -> StageVector {
        switch self {
        case .fixed(let position):
            return position
        case .tween(let tween):
            return tween.value(at: age)
        case .path(let points, let start, let period, let loop):
            let turns = max(0, age - start) / period
            let phase = loop ? turns - floor(turns) : min(1, turns)
            let coordinate = phase * Float(loop ? points.count : points.count - 1)
            let index = min(Int(coordinate), points.count - 1)
            let next = loop ? (index + 1) % points.count : min(index + 1, points.count - 1)
            return points[index] + (points[next] - points[index]) * (coordinate - Float(index))
        }
    }
}

private struct Cycle {
    let start: Float
    let period: Float
    let axis: StageVector
    var center = StageVector.zero
    var amplitude: Float = 0

    func phase(at age: Float) -> Float { (age - start) * (2 * .pi / period) }
    func rotation(at age: Float) -> simd_quatf { simd_quatf(angle: phase(at: age), axis: axis) }
}

struct PartPose {
    var position: StageVector
    var rotation: float4x4
    var scale: StageVector
    var tint: RGBA
    var glow: Float
    var visible: Bool
}

struct PartMotion {
    let delay: Float
    let isGroup: Bool
    private let legacySpin: StageVector
    private let legacyBob: Float
    private let bobPhase: Float
    private var travel: Travel
    private var rotation: StageVector
    private var turning: VectorTween?
    private var spinBase = matrix_identity_float4x4
    private var spin: Cycle?
    private var orbit: Cycle?
    private var bob: Cycle?
    private var pulse: Cycle?
    private var scale: StageVector
    private var tint: RGBA
    private var visible = true
    private var glow: Float = 0

    init(_ part: Part3D) {
        let position = stageVector(part.pos) ?? .zero
        travel = .fixed(position)
        rotation = stageVector(part.rot) ?? .zero
        scale = stageVector(part.scale) ?? StageVector(repeating: 1)
        legacySpin = stageVector(part.spin) ?? .zero
        legacyBob = stageScalar(part.bob) ?? 0
        bobPhase = position.x
        delay = stageScalar(part.delay) ?? 0
        isGroup = part.kind == "group"
        tint = RGBA(hex: part.color, fallback: RGBA(r: 0.45, g: 0.6, b: 0.95, a: 1))
    }

    mutating func apply(_ event: StageMark, at age: Float) {
        let motion = event.mark.motion ?? Motion3D()
        let duration = event.action.duration(event.mark)
        switch event.action {
        case .pose, .move:
            if let position = stageVector(motion.position) {
                travel = .tween(VectorTween(from: travel.position(at: age), to: position, start: age, duration: duration))
            }
            if event.action == .pose {
                if let angles = stageVector(motion.rotation) {
                    turning = VectorTween(from: turning?.value(at: age) ?? rotation,
                                          to: angles * stageDegrees, start: age, duration: duration)
                }
                if let value = stageScalar(motion.scale) { scale = StageVector(repeating: max(0.001, value)) }
                if let value = motion.visible { visible = value }
                if let value = stageScalar(motion.glow) { glow = min(1, max(0, value)) }
                if let value = stageColor(motion.color) { tint = value }
            }
        case .spin:
            spinBase = spinTransform(at: age)
            spin = cycle(motion, since: age, period: 6)
        case .bob:
            bob = cycle(motion, since: age, period: 3, amplitude: 0.1)
        case .orbit:
            orbit = cycle(motion, since: age, period: 8)
        case .path:
            let points = (motion.points ?? []).compactMap { stageVector($0) }
            guard points.count >= 2 else { return }
            travel = .path(points, start: age, period: max(0.05, stageScalar(motion.period) ?? 6), loop: motion.loop ?? true)
        case .pulse:
            pulse = cycle(motion, since: age, period: 1, amplitude: 0.08)
        default: break
        }
    }

    mutating func apply(_ record: TickPose) {
        if let value = record.position { travel = .fixed(value) }
        if let value = record.rotation {
            turning = nil
            rotation = value * stageDegrees
        }
        if let value = record.scale { scale = StageVector(repeating: max(0.001, value)) }
        if let value = record.visible { visible = value }
        if let value = record.glow { glow = min(1, max(0, value)) }
        if let value = record.color { tint = value }
    }

    func pose(at age: Float) -> PartPose {
        var position = travel.position(at: age)
        if let orbit {
            position = orbit.center + orbit.rotation(at: age).act(position - orbit.center)
        }
        if let bob {
            position += bob.axis * (bob.amplitude * sin(bob.phase(at: age)))
        } else {
            position.y += legacyBob * sin(age * 2 + bobPhase)
        }
        let scaleFactor = pulse.map { 1 + $0.amplitude * sin($0.phase(at: age)) } ?? 1
        let angles = turning?.value(at: age) ?? rotation
        // Preserve the Euler convention used by static scenes and add arbitrary-axis spins on demand.
        let orientation = spin == nil ? Mat.rotation(angles + legacySpin * age) : Mat.rotation(angles) * spinTransform(at: age)
        return PartPose(position: position, rotation: orientation, scale: scale * scaleFactor,
                        tint: tint, glow: glow, visible: visible)
    }

    private func spinTransform(at age: Float) -> float4x4 {
        guard let spin else { return Mat.rotation(legacySpin * age) }
        return spinBase * float4x4(spin.rotation(at: age))
    }

    private func cycle(_ motion: Motion3D, since age: Float, period: Float, amplitude: Float = 0) -> Cycle {
        let axis = stageVector(motion.axis) ?? StageVector(0, 1, 0)
        let norm = simd_length(axis)
        return Cycle(start: age, period: max(0.05, stageScalar(motion.period) ?? period),
                     axis: norm.isFinite && norm > 1e-5 ? axis / norm : StageVector(0, 1, 0),
                     center: stageVector(motion.center) ?? .zero,
                     amplitude: min(0.5, max(-0.5, stageScalar(motion.amplitude) ?? amplitude)))
    }
}
