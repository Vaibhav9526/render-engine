import Foundation
import OREScene
import simd

/// What a part's looping motions do at one instant. All values are relative to the part at rest; `offset` is in world units.
struct PartLoopMotion: Equatable {
    var offset = SIMD3<Float>.zero
    var scale = SIMD3<Float>(repeating: 1)
    var rotation = simd_quatf(angle: 0, axis: SIMD3(0, 1, 0))
    var opacity: Float = 1
    /// False while a flow or ripple is outside its window of the cycle: the part is not drawn.
    var visible = true

    static let identity = PartLoopMotion()
}

/// The ambient motion of one part: spin, bob, pulse, flow along a path, expanding ripple. A pure function of `local`, the stage
/// seconds since the part finished growing in (so motion starts the moment the part has grown, not when everything is done, and
/// it follows the one stage clock that the audio timeline drives). Amplitudes ease in over `rampIn` seconds so nothing pops.
struct PartLoops {
    static let rampIn: Float = 0.4
    let loops: [StagePartLoop]
    let hasRipple: Bool
    let spins: Bool

    init(_ loops: [StagePartLoop]?) {
        let valid = Array((loops ?? []).filter { $0.problem == nil }.prefix(StagePartLoop.maxPerPart))
        self.loops = valid
        hasRipple = valid.contains { $0.type == "ripple" }
        spins = valid.contains { $0.type == "spin" }
    }

    var isEmpty: Bool { loops.isEmpty }

    /// Extra room the framing must leave around a point `reach` away from the part centre.
    func margin(reach: Float) -> Float {
        var m: Float = 0
        for loop in loops {
            let amp = Float(loop.amp ?? 0)
            switch loop.type {
            case "bob": m += abs(amp == 0 ? 0.1 : amp)
            case "pulse": m += abs(amp == 0 ? 0.1 : amp) * reach
            case "ripple": m += max(0, (amp == 0 ? 1 : amp) - 1) * reach
            case "spin": m += 2 * reach
            case "swing": m += 2 * reach * sin(min(abs(amp), 90) * .pi / 360)
            default: break
            }
        }
        return m
    }

    static func smooth(_ x: Float) -> Float { let t = min(1, max(0, x)); return t * t * (3 - 2 * t) }

    func motion(local: Float) -> PartLoopMotion {
        var out = PartLoopMotion.identity
        guard !loops.isEmpty else { return out }
        let ramp = Self.smooth(local / Self.rampIn)
        for loop in loops {
            let period = Float(loop.period ?? Self.defaultPeriod(loop.type))
            let phase = Float(loop.phase ?? 0)
            let amp = Float(loop.amp ?? Self.defaultAmp(loop.type))
            let axis = Self.unit(loop.axis) ?? SIMD3(0, 1, 0)
            switch loop.type {
            case "spin":
                let omega = 2 * Float.pi / period
                // Integral of a speed that rises linearly to full over rampIn: no jerk at the start.
                let t = max(0, local)
                let turned = t < Self.rampIn ? t * t / (2 * Self.rampIn) : t - Self.rampIn / 2
                let angle = (omega * turned + 2 * .pi * phase).truncatingRemainder(dividingBy: 2 * .pi)
                out.rotation = out.rotation * simd_quatf(angle: angle, axis: axis)
            case "swing":
                // Rocks about the part's own centre, peak `amp` degrees either side of rest (a connecting rod about its small end,
                // a pendulum, a rocker arm). Ride other parts on it with "parent".
                let angle = amp * .pi / 180 * sin(2 * .pi * (max(0, local) / period + phase)) * ramp
                out.rotation = out.rotation * simd_quatf(angle: angle, axis: axis)
            case "bob":
                out.offset += axis * (amp * sin(2 * .pi * (max(0, local) / period + phase)) * ramp)
            case "pulse":
                let s = 1 + amp * sin(2 * .pi * (max(0, local) / period + phase)) * ramp
                out.scale *= max(0.05, s)
            case "flow", "ripple":
                guard local >= 0 else { out.visible = false; continue }
                let lo = Float(loop.from ?? 0), hi = Float(loop.to ?? 1)
                var f = (local / period + phase).truncatingRemainder(dividingBy: 1)
                if f < 0 { f += 1 }
                guard f >= lo, f <= hi else { out.visible = false; continue }
                let u = (f - lo) / max(hi - lo, 0.001)
                if loop.type == "flow" {
                    let e = loop.fall == true ? u * u : u
                    out.offset += Self.point(on: loop.path ?? [], at: e)
                    // Appears and disappears by growing and shrinking, so a drop does not pop in or out.
                    let edge = min(1, min(u / 0.08, (1 - u) / 0.08))
                    out.scale *= max(0.001, Self.smooth(edge))
                } else {
                    let radius = 0.12 + (amp - 0.12) * (1 - pow(1 - u, 2.2))
                    out.scale *= SIMD3(max(0.02, radius), 1, max(0.02, radius))
                    out.opacity *= pow(1 - u, 1.4) * min(1, u / 0.06)
                }
            default: break
            }
        }
        return out
    }

    /// Position on a polyline at fraction `u` of its length, minus the path's first point (offset from where the part rests).
    static func point(on path: [[Double]], at u: Float) -> SIMD3<Float> {
        let pts = path.compactMap { $0.count == 3 ? SIMD3<Float>(Float($0[0]), Float($0[1]), Float($0[2])) : nil }
        guard let first = pts.first, pts.count > 1 else { return .zero }
        var lengths: [Float] = [0]
        for (a, b) in zip(pts, pts.dropFirst()) { lengths.append(lengths.last! + simd_distance(a, b)) }
        let total = lengths.last!
        guard total > 1e-6 else { return .zero }
        let target = min(max(u, 0), 1) * total
        let i = min(lengths.lastIndex { $0 <= target } ?? 0, pts.count - 2)
        let t = (target - lengths[i]) / max(lengths[i + 1] - lengths[i], 1e-6)
        return pts[i] + (pts[i + 1] - pts[i]) * t - first
    }

    private static func unit(_ v: [Double]?) -> SIMD3<Float>? {
        guard let v, v.count == 3 else { return nil }
        let a = SIMD3(Float(v[0]), Float(v[1]), Float(v[2]))
        let l = simd_length(a)
        return l.isFinite && l > 1e-4 ? a / l : nil
    }

    private static func defaultPeriod(_ type: String) -> Double {
        switch type { case "spin": return 4; case "bob": return 2; case "pulse": return 1.2; case "ripple": return 2.4; default: return 2.5 }
    }

    private static func defaultAmp(_ type: String) -> Double {
        switch type { case "bob": return 0.1; case "pulse": return 0.1; case "ripple": return 1; case "swing": return 15; default: return 0 }
    }
}
