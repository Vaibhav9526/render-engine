import Foundation

extension AssemblyCatalog {
    static let turbofanInfo = AssemblyInfo(
        name: "turbofan",
        summary: "A two-spool turbofan jet engine cut in half lengthwise: a big front fan, stacked compressor stages, a glowing combustor, turbine stages and an exhaust cone, air flowing left to right.",
        parameters: ["blades (20): number of fan blades, 8 to 36", "stages (7): number of compressor stages, 3 to 9"],
        partNames: ["nacelle", "spinner", "fan", "stator", "core_casing", "compressor", "combustor", "turbine", "shaft", "nozzle", "exhaust_cone"])

    /// Axis along x, intake on the left (-x), cut open toward the viewer (+z). About 4 long and 2 across.
    static func buildTurbofan(_ params: [String: Double]) -> [StagePartMotion] {
        var b = AssemblyBuilder(params)
        let blades = b.int("blades", 20, 8...36)
        let stages = b.int("stages", 7, 3...9)
        let turbineStages = max(2, (stages + 1) / 2 - 1)
        let step = min(0.17, 1.0 / Double(stages))
        let cutOpen: (inout StageShape) -> Void = { $0.cut = 180; $0.cutAt = 90; $0.seg = 72 }

        // Test stand under the engine.
        b.add("box", "stand_front", "iron", at: [-1.2, -1.17, 0]) { $0.size = [0.3, 0.3, 0.9]; $0.bevel = 0.03 }
        b.add("box", "stand_rear", "iron", at: [1.0, -1.17, 0]) { $0.size = [0.3, 0.3, 0.9]; $0.bevel = 0.03 }
        // Outer shell: intake lip to the start of the nozzle, half cut away.
        b.add("lathe", "nacelle", "alu") {
            $0.axis = [1, 0, 0]
            $0.profile = [[0.88, -2.0], [0.97, -1.93], [1.03, -1.7], [1.04, -1.4], [1.02, -0.6], [0.98, 0.4], [0.93, 0.95]]
            $0.thick = 0.045
            cutOpen(&$0)
        }
        b.add("lathe", "nozzle", "titanium") {
            $0.axis = [1, 0, 0]
            $0.profile = [[0.93, 0.95], [0.86, 1.4], [0.76, 1.8], [0.7, 2.0]]
            $0.thick = 0.04
            cutOpen(&$0)
        }
        // Inner core casing around the compressor, combustor and turbine.
        b.add("lathe", "core_casing", "steel") {
            $0.axis = [1, 0, 0]
            $0.profile = [[0.55, -1.2], [0.55, -0.15], [0.74, 0.17], [0.74, 0.93], [0.56, 1.1], [0.5, 1.45], [0.4, 1.8]]
            $0.thick = 0.03
            cutOpen(&$0)
        }
        // Fan: spinner, hub, blades, then the straightening vanes behind it.
        b.add("lathe", "spinner", "alu", at: [-1.99, 0, 0]) {
            $0.axis = [1, 0, 0]
            $0.profile = [[0, -0.01], [0.14, 0.07], [0.3, 0.28], [0.42, 0.5], [0.46, 0.62], [0, 0.62]]
            $0.seg = 48
        }
        b.add("cyl", "fan_hub", "titanium", at: [-1.45, 0, 0]) { $0.axis = [1, 0, 0]; $0.r = 0.47; $0.h = 0.16; $0.bevel = 0.02 }
        b.add("loft", "fan", "titanium", at: [-1.5, 0, 0]) {
            $0.sections = bladeSections([
                (0.44, 0.23, 0.19, 38, 0), (0.57, 0.31, 0.14, 34, 0.025),
                (0.72, 0.32, 0.11, 28, 0.075), (0.86, 0.29, 0.09, 22, 0.13),
                (0.98, 0.23, 0.07, 16, 0.19)
            ])
            $0.around = aroundX(blades, offset: 0, twist: 0)
        }
        b.add("loft", "stator", "alu", at: [-1.08, 0, 0]) {
            $0.sections = bladeSections([(0.47, 0.14, 0.16, -47, 0), (0.7, 0.16, 0.12, -53, 0.02), (0.95, 0.1, 0.09, -60, 0.04)])
            $0.around = aroundX(18, offset: 0, twist: 0)
        }
        // Spool: shaft, compressor discs and blades, turbine discs and blades.
        b.add("cyl", "shaft", "chrome", at: [-0.1, 0, 0]) { $0.axis = [1, 0, 0]; $0.r = 0.085; $0.h = 3.5; $0.bevel = 0.015 }
        b.add("cyl", "compressor_discs", "steel", at: [-0.95, 0, 0]) {
            $0.axis = [1, 0, 0]; $0.r = 0.4; $0.h = 0.05; $0.bevel = 0.01
            $0.copies = copiesX(stages, step)
        }
        b.add("loft", "compressor", "titanium", at: [-0.95, 0, 0]) {
            $0.sections = bladeSections([(0.39, 0.1, 0.19, 34, 0), (0.45, 0.093, 0.13, 28, 0.007), (0.52, 0.07, 0.09, 20, 0.02)])
            $0.around = aroundX(26, offset: 0, twist: 0)
            $0.copies = copiesX(stages, step)
        }
        // Combustor: the casing and the glowing flame ring.
        b.add("cyl", "combustor_liner", "titanium", at: [0.55, 0, 0]) {
            $0.axis = [1, 0, 0]; $0.r = 0.66; $0.inner = 0.62; $0.h = 0.7; $0.bevel = 0.01
            cutOpen(&$0)
        }
        b.add("glowring", "combustor", "glow:orange", at: [0.55, 0, 0]) { $0.axis = [1, 0, 0]; $0.r = 0.5; $0.tube = 0.09 }
        b.add("cyl", "turbine_discs", "iron", at: [1.02, 0, 0]) {
            $0.axis = [1, 0, 0]; $0.r = 0.46; $0.h = 0.05; $0.bevel = 0.01
            $0.copies = copiesX(turbineStages, 0.16)
        }
        b.add("loft", "turbine", "copper", at: [1.02, 0, 0]) {
            $0.sections = bladeSections([(0.45, 0.11, 0.2, -28, 0), (0.52, 0.102, 0.14, -24, 0.012), (0.598, 0.073, 0.1, -17, 0.025)])
            $0.around = aroundX(30, offset: 0, twist: 0)
            $0.copies = copiesX(turbineStages, 0.16)
        }
        b.add("lathe", "exhaust_cone", "titanium", at: [1.5, 0, 0]) {
            $0.axis = [1, 0, 0]
            $0.profile = [[0, 0], [0.34, 0], [0.31, 0.25], [0.2, 0.55], [0.09, 0.8], [0, 0.98]]
            $0.seg = 48
        }
        return b.parts
    }
}

func aroundX(_ n: Int, offset: Float, twist: Float) -> StageAround { StageAround(n: n, axis: [1, 0, 0], offset: [0, offset, 0], twist: twist) }
func copiesX(_ n: Int, _ step: Double) -> StageCopies { StageCopies(n: n, step: [Float(step), 0, 0]) }

extension StageAround {
    init(n: Int, axis: [Float]?, offset: [Float]?, twist: Float?) { self.n = n; self.axis = axis; self.offset = offset; self.twist = twist }
}

extension StageCopies {
    init(n: Int, step: [Float]) { self.n = n; self.step = step }
}

/// Cambered foil sections in the xz plane, sampled tightly near the leading and trailing edges.
/// Span, chord, thickness-to-chord ratio, pitch in degrees and sweep are in each station.
func bladeSections(_ stations: [(span: Float, chord: Float, thickness: Float, pitch: Float, sweep: Float)]) -> [[[Float]]] {
    let samples = 14
    return stations.map { station in
        let pitch = station.pitch * .pi / 180
        return (0..<(2 * samples)).map { i in
            let t = (1 - cos(Float(i) * .pi / Float(samples))) / 2
            let half = 5 * station.thickness * (0.2969 * sqrt(t) - 0.126 * t - 0.3516 * t * t
                + 0.2843 * t * t * t - 0.1036 * t * t * t * t)
            let camber = 0.18 * t * (1 - t)
            let x = station.chord * (t - 0.35)
            let z = station.chord * (camber + (i < samples ? half : -half))
            return [x * cos(pitch) + z * sin(pitch) + station.sweep, station.span, -x * sin(pitch) + z * cos(pitch)]
        }
    }
}
