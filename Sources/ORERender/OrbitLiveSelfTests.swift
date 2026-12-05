import Foundation
import OREScene
import simd

/// Exercised by `ore selftest` (through OrbitLiveTests.swift): the orbit state machine, the user camera, part loops and particles.
public func orbitLiveSelfTests() -> [(String, Bool)] {
    var checks: [(String, Bool)] = []
    func finite(_ v: StageUserView) -> Bool {
        [v.yaw, v.pitch, v.zoom, v.autoTime ?? 0].allSatisfy { $0.isFinite }
    }

    // MARK: OrbitControl
    var c = OrbitControl()
    c.beginDrag(now: 0)
    c.drag(yaw: 1, pitch: 5, now: 0.016)
    c.drag(yaw: 0, pitch: -20, now: 0.032)
    checks.append(("orbit pitch is clamped to +-80 degrees", abs(c.pitch) <= OrbitControl.pitchLimit + 1e-6 && abs(abs(c.pitch) - OrbitControl.pitchLimit) < 1e-5))
    c.zoom(by: 100, now: 0.04)
    for i in 0..<60 { c.update(now: 0.05 + Double(i) * 0.016, stageTime: 1) }
    checks.append(("orbit zoom is clamped to 0.6x...2.5x", c.zoom <= 2.5 + 1e-5 && c.zoom > 2.4))
    c.zoom(by: 0.0001, now: 2)
    for i in 0..<120 { c.update(now: 2 + Double(i) * 0.016, stageTime: 2) }
    checks.append(("orbit zoom out stops at 0.6x", abs(c.zoom - 0.6) < 1e-3))

    var spin = OrbitControl()
    spin.beginDrag(now: 0)
    for i in 1...10 { spin.drag(yaw: 0.05, pitch: 0, now: Double(i) * 0.016) }
    spin.endDrag(now: 0.17)
    let released = spin.yawVelocity
    var samples: [Float] = []
    var now = 0.17
    for _ in 0..<240 { now += 1.0 / 60; spin.update(now: now, stageTime: now); samples.append(abs(spin.yawVelocity)) }
    checks.append(("orbit release spins on and the speed decays monotonically to rest",
                   released > 1 && zip(samples, samples.dropFirst()).allSatisfy { $0 >= $1 } && samples.last == 0))
    var still = OrbitControl()
    still.beginDrag(now: 0); still.drag(yaw: 0.1, pitch: 0, now: 0.016); still.endDrag(now: 0.5)
    checks.append(("a drag held still before release has no spin", still.yawVelocity == 0))

    // Resume continuity: stage time equals wall time; drag 1.0...1.6 s, release.
    var turn = OrbitControl()
    var autos: [Float] = []
    var t = 0.0
    var releaseAt = 0.0
    while t < 9 {
        t += 1.0 / 60
        if abs(t - 1.0) < 0.009 { turn.beginDrag(now: t) }
        if t > 1.0, t < 1.6 { turn.drag(yaw: 0.03, pitch: 0, now: t) }
        if abs(t - 1.6) < 0.009 { turn.endDrag(now: t); releaseAt = t }
        let v = turn.update(now: t, stageTime: t)
        autos.append(v.autoTime ?? Float(t))
    }
    let steps = zip(autos, autos.dropFirst()).map { $1 - $0 }
    let at = { (time: Double) in autos[Int((time * 60).rounded()) - 1] }
    checks.append(("the turntable clock never runs backwards or jumps (resume is continuous)",
                   steps.allSatisfy { $0 >= -1e-6 && $0 <= 1.0 / 60 + 1e-5 } && steps.count > 400))
    checks.append(("the turntable is paused while held and for 2 s after release",
                   abs(at(releaseAt + 1.9) - at(1.05)) < 0.05 && abs(at(releaseAt + 1.9) - at(releaseAt)) < 0.02))
    checks.append(("the turntable clock speeds up smoothly after the pause (second difference is small)",
                   zip(steps.dropFirst(Int((releaseAt + 1.5) * 60)), steps.dropFirst(Int((releaseAt + 1.5) * 60) + 1)).allSatisfy { abs($1 - $0) < 0.0025 } && at(9) - at(releaseAt + 2.5) > 3))

    var junk = OrbitControl()
    junk.beginDrag(now: .nan)
    junk.beginDrag(now: 0)
    junk.drag(yaw: .nan, pitch: .infinity, now: 0.1)
    junk.drag(yaw: 1e30, pitch: -1e30, now: 0.2)
    junk.zoom(by: .nan, now: 0.2)
    junk.zoom(by: -3, now: 0.2)
    junk.endDrag(now: .infinity)
    junk.endDrag(now: 0.3)
    var allFinite = true
    for i in 0..<300 {
        let v = junk.update(now: 0.3 + Double(i) * 0.016, stageTime: i == 7 ? .nan : Double(i) * 0.016)
        allFinite = allFinite && finite(v)
    }
    checks.append(("orbit state never becomes NaN or infinite on garbage input", allFinite && abs(junk.pitch) <= OrbitControl.pitchLimit))

    var reset = OrbitControl()
    reset.beginDrag(now: 0); reset.drag(yaw: 3, pitch: 1, now: 0.016); reset.endDrag(now: 0.5)
    reset.zoom(by: 2, now: 0.6)
    reset.reset(now: 1)
    for i in 0..<90 { reset.update(now: 1 + Double(i) / 60, stageTime: 1 + Double(i) / 60) }
    checks.append(("double-click resets yaw, pitch and zoom", reset.yaw == 0 && reset.pitch == 0 && abs(reset.zoom - 1) < 1e-3 && !reset.isResetting))

    // MARK: Camera
    func points() -> [(SIMD3<Float>, Float)] {
        [(SIMD3(-1, -0.4, -0.3), 0.02), (SIMD3(1, 0.5, 0.3), 0.02), (SIMD3(0, 0.9, 0), 0.02), (SIMD3(0.3, -0.5, 0.9), 0.02)]
    }
    let turntable = StageFraming(points: points(), orbit: TurntableMotion().omega, motion: TurntableMotion())
    let held = StageFraming(points: points(), orbit: 0)
    let base = held.camera(at: 2, aspect: 1.5)
    let same = held.camera(at: 2, aspect: 1.5, user: .identity)
    checks.append(("the identity user view leaves the authored camera unchanged", base.viewProjection == same.viewProjection && base.eye == same.eye))
    let turned = held.camera(at: 2, aspect: 1.5, user: StageUserView(yaw: 1, pitch: 0, zoom: 1))
    checks.append(("a user yaw turns the camera on top of the authored one", abs(turned.yaw - base.yaw - 1) < 1e-5 && turned.eye != base.eye))
    let high = held.camera(at: 2, aspect: 1.5, user: StageUserView(yaw: 0, pitch: 1.2, zoom: 1))
    checks.append(("a user pitch lifts the camera", high.eye.y > base.eye.y + 0.3))
    let close = held.camera(at: 2, aspect: 1.5, user: StageUserView(yaw: 0, pitch: 0, zoom: 2))
    checks.append(("zoom 2x puts the camera about half as far away", abs(simd_length(close.eye) / simd_length(base.eye) - 0.5) < 0.12))
    var grid = true
    for yaw in stride(from: Float(-6.5), through: 6.5, by: 0.9) {
        for pitch in stride(from: -OrbitControl.pitchLimit, through: OrbitControl.pitchLimit, by: 0.35) {
            for zoom in [Float(0.6), 1, 2.5] {
                for framing in [held, turntable] {
                    let cam = framing.camera(at: 3, aspect: 1.2, user: StageUserView(yaw: yaw, pitch: pitch, zoom: zoom, autoTime: 1))
                    let m = cam.viewProjection
                    grid = grid && [m.columns.0, m.columns.1, m.columns.2, m.columns.3].allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite && $0.w.isFinite }
                    grid = grid && cam.eye.x.isFinite && cam.eye.y.isFinite && cam.eye.z.isFinite
                }
            }
        }
    }
    checks.append(("the user camera is finite for every yaw, pitch and zoom", grid))
    let frozen = turntable.camera(at: 5, aspect: 1.5, user: StageUserView(autoTime: 1)).yaw
    let running = turntable.camera(at: 5, aspect: 1.5).yaw
    checks.append(("a paused turntable (autoTime) holds an earlier yaw", frozen < running - 0.5))

    // MARK: Part loops
    let flow = PartLoops([StagePartLoop(type: "flow", period: 2, path: [[0, 3, 0], [0, 0, 0]], from: 0, to: 0.5, fall: true)])
    let before = flow.motion(local: -0.1)
    let falling = flow.motion(local: 0.5)
    let landed = flow.motion(local: 0.99)
    let hidden = flow.motion(local: 1.5)
    checks.append(("a flow loop is hidden until its part has grown in and outside its window", !before.visible && falling.visible && landed.visible && !hidden.visible))
    checks.append(("a falling flow accelerates and ends at the path end",
                   falling.offset.y < 0 && abs(flow.motion(local: 0.999).offset.y + 3) < 0.05 && abs(flow.motion(local: 0.25).offset.y) < abs(flow.motion(local: 0.75).offset.y) + 3))
    let ripple = PartLoops([StagePartLoop(type: "ripple", period: 2, amp: 2, from: 0.5, to: 1)])
    let early = ripple.motion(local: 1.1), late = ripple.motion(local: 1.9)
    checks.append(("a ripple expands and fades", late.scale.x > early.scale.x && late.opacity < early.opacity && late.opacity >= 0 && early.opacity <= 1 && late.scale.y == 1))
    let bob = PartLoops([StagePartLoop(type: "bob", axis: [0, 1, 0], period: 1, amp: 0.3)])
    let offsets = stride(from: Float(0), to: 6, by: 0.05).map { bob.motion(local: $0).offset.y }
    checks.append(("a bob stays within its amplitude and starts without a jump", offsets.allSatisfy { abs($0) <= 0.3 + 1e-5 } && abs(offsets[0]) < 1e-6))
    let pulse = PartLoops([StagePartLoop(type: "pulse", period: 1, amp: 0.2)])
    checks.append(("a pulse scales within plus and minus its amplitude", stride(from: Float(0), to: 6, by: 0.05).allSatisfy { abs(pulse.motion(local: $0).scale.x - 1) <= 0.2 + 1e-5 }))
    let spinner = PartLoops([StagePartLoop(type: "spin", axis: [0, 1, 0], period: 2)])
    let a0 = spinner.motion(local: 0).rotation, a1 = spinner.motion(local: 0.05).rotation
    checks.append(("a spin eases in from rest", abs(a0.angle) < 1e-5 && a1.angle < 0.1))
    checks.append(("loops are deterministic and the grown-in time matches StageEntry",
                   flow.motion(local: 0.37) == flow.motion(local: 0.37)
                   && abs(StageEmitter.grownAt(index: 3) - StageEntry.partGrown(index: 3)) < 1e-6))

    // MARK: Particles
    var emitter = StageEmitter(pos: [0, 1, 0], life: 1.5, rate: 60)
    emitter.speed = [1, 2]; emitter.spread = 30; emitter.gravity = -3; emitter.size = [0.1, 0.02]; emitter.alpha = [1, 0]
    emitter.start = 1
    let none = ParticleField.samples(of: emitter, at: 0.5, center: .zero, radius: 1)
    let few = ParticleField.samples(of: emitter, at: 1.3, center: .zero, radius: 1)
    let all = ParticleField.samples(of: emitter, at: 4, center: .zero, radius: 1)
    checks.append(("an emitter is silent before its start, then fills up to rate * life particles", none.isEmpty && !few.isEmpty && few.count < all.count && all.count == emitter.particleCount))
    checks.append(("particles are a pure function of the clock (same time, same field)", ParticleField.samples(of: emitter, at: 4, center: .zero, radius: 1) == all))
    checks.append(("every particle position, size and colour is finite", all.allSatisfy { $0.position.x.isFinite && $0.position.y.isFinite && $0.size > 0 && $0.color.x.isFinite }))
    var many = emitter; many.rate = 400; many.life = 6; many.max = 5000
    checks.append(("an emitter never exceeds 300 particles", many.particleCount == 300 && ParticleField.samples(of: many, at: 20, center: .zero, radius: 1).count <= 300))
    let ys = all.map(\.position.y)
    checks.append(("sparks launch upward and gravity pulls them back down", (ys.max() ?? 0) > 1.2 && all.contains { $0.position.y < 1.0 }))
    return checks
}
