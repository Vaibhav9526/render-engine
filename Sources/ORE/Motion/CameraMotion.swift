import simd

private struct CameraTween<Value> {
    let from: Value
    let to: Value
    let start: Float
    let duration: Float

    init(_ value: Value) {
        from = value
        to = value
        start = 0
        duration = 1
    }

    private init(from: Value, to: Value, at age: Float, duration: Float) {
        self.from = from
        self.to = to
        start = age
        self.duration = duration
    }

    func value(at age: Float, mix: (Value, Value, Float) -> Value) -> Value {
        mix(from, to, stageFraction(age - start, duration))
    }

    mutating func set(_ value: Value, at age: Float, duration: Float, mix: (Value, Value, Float) -> Value) {
        self = CameraTween(from: self.value(at: age, mix: mix), to: value, at: age, duration: duration)
    }
}

struct StageView {
    let eye: StageVector
    let viewProjection: float4x4
    /// Unit vector from the eye toward the look-at point, and the orbit angle: both feed the studio's lighting.
    let forward: StageVector
    let yaw: Float
}

struct CameraMotion {
    private let distance: Float
    private var turn = CameraTween<Float>(0)
    private var tilt: CameraTween<Float>
    private var fov: CameraTween<Float>
    private var zoom = CameraTween<Float>(1)
    private var target = CameraTween(StageVector(0, 0.1, 0))
    private var spin: Float
    private var spinStart: Float = 0

    init(_ camera: Camera3D) {
        distance = max(0.1, stageScalar(camera.distance) ?? 3.2)
        let height = stageScalar(camera.height) ?? 1.1
        tilt = CameraTween(atan2(height - 0.1, distance))
        fov = CameraTween(min(150, max(5, stageScalar(camera.fov) ?? 38)))
        spin = stageScalar(camera.orbit) ?? 0.35
    }

    mutating func apply(_ event: StageMark, at age: Float) {
        guard let motion = event.mark.motion else { return }
        let duration = event.action.duration(event.mark)
        let rotation = stageScalar(motion.turn)
        let speed = stageScalar(motion.spin)
        if rotation != nil || speed != nil {
            let current = angle(at: age)
            turn = CameraTween(current)
            if let rotation {
                let delta = rotation * stageDegrees - current
                turn.set(current + atan2(sin(delta), cos(delta)), at: age, duration: duration, mix: cameraMix)
            }
            spin = (speed ?? 0) * stageDegrees
            spinStart = rotation == nil ? age : age + duration
        }
        if let value = stageScalar(motion.tilt) {
            tilt.set(min(85, max(-85, value)) * stageDegrees, at: age, duration: duration, mix: cameraMix)
        }
        if let value = stageScalar(motion.fov) {
            fov.set(min(150, max(5, value)), at: age, duration: duration, mix: cameraMix)
        }
        if let value = stageScalar(motion.zoom) {
            zoom.set(min(20, max(0.05, value)), at: age, duration: duration, mix: cameraMix)
        }
        if let value = stageVector(motion.target) {
            target.set(value, at: age, duration: duration, mix: cameraMix)
        }
    }

    func view(at age: Float, aspect: Float) -> StageView {
        let center = target.value(at: age, mix: cameraMix)
        let yaw = angle(at: age)
        let pitch = tilt.value(at: age, mix: cameraMix)
        let radius = distance / zoom.value(at: age, mix: cameraMix)
        let eye = center + StageVector(sin(yaw) * radius, tan(pitch) * radius, cos(yaw) * radius)
        let view = Mat.lookAt(eye: eye, target: center, up: StageVector(0, 1, 0))
        let projection = Mat.perspective(fovY: fov.value(at: age, mix: cameraMix) * stageDegrees,
                                         aspect: aspect, near: 0.1, far: 50)
        return StageView(eye: eye, viewProjection: projection * view, forward: simd_normalize(center - eye), yaw: yaw)
    }

    private func angle(at age: Float) -> Float {
        turn.value(at: age, mix: cameraMix) + max(0, age - spinStart) * spin
    }
}

private func cameraMix(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * t }
private func cameraMix(_ a: StageVector, _ b: StageVector, _ t: Float) -> StageVector { a + (b - a) * t }
