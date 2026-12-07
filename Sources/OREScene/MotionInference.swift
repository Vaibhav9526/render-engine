import Foundation
import simd

/// Generic motion for any model, in or out of the library. A part with a working name (wheel, gear, fan, rotor, shaft, piston ...)
/// turns or slides without the model having to say so, about the axis the part itself is built on. It only fills in a stage where
/// nothing was animated, so an author's own loops, poses and parents are always trusted, and it never needs a per-object table.
public enum MotionInference {
    /// Live app switch. Off elsewhere so fixtures and eval answers stay exactly as authored.
    nonisolated(unsafe) public static var enabled = false

    private static let spinWords: Set<String> = ["wheel", "gear", "cog", "sprocket", "fan", "rotor", "propeller", "impeller", "turbine",
                                                 "flywheel", "pulley", "shaft", "crankshaft", "camshaft", "axle", "spindle", "drum",
                                                 "reel", "hub", "blade", "blades", "crank", "cam", "lobe", "compressor", "spinner",
                                                 "commutator", "windmill", "rotary", "gyroscope"]
    private static let slideWords: Set<String> = ["piston", "plunger", "ram", "slider", "pushrod", "needle"]

    static func words(_ name: String?) -> [String] {
        guard let name else { return [] }
        var spaced = ""
        for ch in name { if ch.isUppercase, !spaced.isEmpty { spaced.append(" ") }; spaced.append(ch) }
        return spaced.lowercased().split(whereSeparator: { !$0.isLetter }).map(String.init)
    }

    /// The part's own long axis in the world: its shape axis (default y) turned by its rotation in degrees.
    static func worldAxis(_ part: StagePartMotion) -> [Double] {
        var axis = SIMD3<Float>(0, 1, 0)
        if let a = part.shape?.axis, a.count == 3, simd_length(SIMD3<Float>(a[0], a[1], a[2])) > 1e-4 {
            axis = simd_normalize(SIMD3<Float>(a[0], a[1], a[2]))
        }
        if let r = part.rot, r.count == 3 {
            let d = Float.pi / 180
            let q = simd_quatf(angle: Float(r[2]) * d, axis: SIMD3(0, 0, 1)) * simd_quatf(angle: Float(r[1]) * d, axis: SIMD3(0, 1, 0))
                * simd_quatf(angle: Float(r[0]) * d, axis: SIMD3(1, 0, 0))
            axis = q.act(axis)
        }
        return [Double(axis.x), Double(axis.y), Double(axis.z)]
    }

    /// Loops for every part that should move, by index; empty when the stage already moves or nothing matches.
    public static func loops(for parts: [StagePartMotion]) -> [Int: [StagePartLoop]] {
        guard enabled else { return [:] }
        let animated = parts.contains { $0.loop?.isEmpty == false || $0.pose?.isEmpty == false || ($0.spin?.isEmpty == false) || ($0.bob ?? 0) != 0 }
        guard !animated else { return [:] }
        var result: [Int: [StagePartLoop]] = [:]
        var gearSign = -1.0
        for (i, part) in parts.enumerated() {
            let w = words(part.name)
            guard !w.isEmpty, part.parent == nil, part.parentName == nil else { continue }
            let axis = worldAxis(part)
            if w.contains(where: slideWords.contains) {
                let extent = Double(part.shape?.h ?? part.shape?.size?.max() ?? 0.8)
                result[i] = [StagePartLoop(type: "bob", axis: axis, period: 2, amp: min(max(extent * 0.3, 0.05), 3))]
            } else if w.contains(where: spinWords.contains) {
                var period = 3.0
                var sign = 1.0
                if let teeth = part.shape?.teeth, teeth > 0 {
                    // Gears: speed inverse to tooth count, neighbours in the list turn opposite ways.
                    period = min(max(Double(teeth) * 0.12, 0.5), 30)
                    gearSign = -gearSign
                    sign = gearSign
                }
                result[i] = [StagePartLoop(type: "spin", axis: axis.map { $0 * sign }, period: period)]
            }
        }
        return result
    }
}
