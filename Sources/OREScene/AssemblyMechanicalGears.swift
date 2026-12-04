import Foundation

extension AssemblyCatalog {
    static let gearTrainInfo = AssemblyInfo(
        name: "gear_train",
        summary: "Three spur gears of different sizes meshing on a base plate, each on its own shaft, with a hand crank on the large driver gear; the tooth counts give the speed ratios (a gear with half the teeth turns twice as fast).",
        parameters: ["teeth (36): teeth on the large driver gear, 18 to 60; the small gear gets a third and the medium gear two thirds of that"],
        partNames: ["gear_large", "gear_small", "gear_medium", "shaft_large", "shaft_small", "shaft_medium", "handle", "base_plate"])

    /// Gears in the xy plane (shafts along z), viewer on +z. The medium gear sits up and to the right of the small one.
    static func buildGearTrain(_ params: [String: Double]) -> [StagePartMotion] {
        var b = AssemblyBuilder(params)
        let big = max(6, (b.int("teeth", 36, 18...60) / 6) * 6)
        let counts = [big, big / 3, big * 2 / 3]
        let module = 2.45 / Double(big)                               // pitch diameter of the large gear is 2.45
        let pitch = counts.map { Double($0) * module / 2 }              // pitch radius of each gear
        // Layout: small gear to the right of the large one, medium gear up the right. The small gear needs a gap toward both
        // neighbours, so the direction to the medium gear is snapped to a whole number of its tooth steps from straight back.
        let smallStep = 2 * Double.pi / Double(counts[1])
        let wanted = 60.0 * .pi / 180
        let m = ((wanted - .pi) / smallStep).rounded()
        let toMedium = .pi + m * smallStep
        let c1 = (x: 0.0, y: 0.0)
        let c2 = (x: c1.x + pitch[0] + pitch[1], y: c1.y)
        let c3 = (x: c2.x + (pitch[1] + pitch[2]) * cos(toMedium), y: c2.y + (pitch[1] + pitch[2]) * sin(toMedium))
        // World tooth-centre angle of gear k is rho - step * (k + 0.35) (the generator's first tooth is 0.35 steps in, and turning y to z mirrors it).
        func phase(_ n: Int, toothAt angle: Double) -> Double {
            let step = 2 * Double.pi / Double(n)
            return angle + 0.35 * step
        }
        let rho = [phase(counts[0], toothAt: 0),
                   phase(counts[1], toothAt: .pi + smallStep / 2),                   // a gap facing the large gear
                   phase(counts[2], toothAt: toMedium + .pi)]                       // a tooth facing the small gear
        let centres = [c1, c2, c3]
        // Centre everything on the origin.
        let minX = min(c1.x - pitch[0], c2.x - pitch[1], c3.x - pitch[2]) - 0.15
        let maxX = max(c1.x + pitch[0], c2.x + pitch[1], c3.x + pitch[2]) + 0.15
        let minY = min(c1.y - pitch[0], c2.y - pitch[1], c3.y - pitch[2]) - 0.15
        let maxY = max(c1.y + pitch[0], c2.y + pitch[1], c3.y + pitch[2]) + 0.15
        let ox = (minX + maxX) / 2, oy = (minY + maxY) / 2
        func at(_ i: Int, _ z: Double) -> [Double] { [centres[i].x - ox, centres[i].y - oy, z] }

        b.add("box", "base_plate", "iron", at: [0, 0, -0.32]) { $0.size = [Float(maxX - minX + 0.5), Float(maxY - minY + 0.5), 0.1]; $0.bevel = 0.03 }
        let names = ["large", "small", "medium"]
        let mats = ["steel", "brass", "copper"]
        let shaftR = [0.13, 0.1, 0.11]
        for i in 0..<3 {
            let depth = 2.25 * module
            let outer = pitch[i] + module
            let rim = outer - depth
            let deg = (rho[i] * 180 / .pi).truncatingRemainder(dividingBy: 360)
            if i == 0 {
                // The large gear is a toothed rim on a thin web with a hub, as real ones are.
                b.add("gear", "gear_\(names[i])", mats[i], at: at(i, 0), rot: [0, 0, deg]) {
                    $0.teeth = counts[i]; $0.r = Float(outer); $0.tooth = Float(depth); $0.w = 0.28; $0.hole = Float(rim * 0.78); $0.axis = [0, 0, 1]
                }
                b.add("cyl", "gear_web_large", mats[i], at: at(i, 0)) { $0.r = Float(rim * 0.78 + 0.02); $0.h = 0.1; $0.bevel = 0.01; $0.axis = [0, 0, 1] }
                b.add("cyl", "gear_hub_large", mats[i], at: at(i, 0)) { $0.r = 0.27; $0.h = 0.36; $0.bevel = 0.02; $0.axis = [0, 0, 1] }
            } else {
                b.add("gear", "gear_\(names[i])", mats[i], at: at(i, 0), rot: [0, 0, deg]) {
                    $0.teeth = counts[i]; $0.r = Float(outer); $0.tooth = Float(depth); $0.w = 0.28
                    $0.hole = Float(min(0.1, rim * 0.4)); $0.axis = [0, 0, 1]
                }
            }
            b.add("cyl", "shaft_\(names[i])", "chrome", at: at(i, 0.06)) { $0.r = Float(shaftR[i]); $0.h = 1.05; $0.bevel = 0.012; $0.axis = [0, 0, 1] }
        }
        // Hand crank on the large gear's shaft.
        let hx = centres[0].x - ox, hy = centres[0].y - oy
        b.add("box", "handle", "steel", at: [hx + 0.32, hy, 0.62], rot: [0, 0, 0]) { $0.size = [0.7, 0.1, 0.08]; $0.bevel = 0.025 }
        b.add("cyl", "handle_grip", "wood", at: [hx + 0.62, hy, 0.72]) { $0.r = 0.065; $0.h = 0.32; $0.bevel = 0.02; $0.axis = [0, 0, 1] }
        return b.parts
    }
}
