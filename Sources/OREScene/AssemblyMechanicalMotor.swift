import Foundation

extension AssemblyCatalog {
    static let electricMotorInfo = AssemblyInfo(
        name: "electric_motor",
        summary: "A brushed DC electric motor cut open: copper-wound stator poles inside a steel housing, a rotor with its own copper windings on a shaft, and a commutator with two carbon brushes that feed current to the rotor.",
        parameters: ["rotor_slots (8): copper windings around the rotor, 4 to 12"],
        partNames: ["housing", "stator", "winding", "stator_pole", "rotor", "rotor_windings", "shaft", "commutator", "brush", "end_cap"])

    /// Shaft along x (output on the left), cut open toward the viewer (+z). About 3.6 long, 2 across.
    static func buildElectricMotor(_ params: [String: Double]) -> [StagePartMotion] {
        var b = AssemblyBuilder(params)
        let slots = b.int("rotor_slots", 8, 4...12)
        let open: (inout StageShape) -> Void = { $0.cut = 180; $0.cutAt = 90; $0.seg = 64 }
        /// A point at `radius` from the shaft, `deg` turned from straight up toward the viewer.
        func radial(_ x: Double, _ deg: Double, _ radius: Double) -> [Double] {
            [x, radius * cos(deg * .pi / 180), radius * sin(deg * .pi / 180)]
        }
        b.add("box", "mount_foot", "iron", at: [0, -1.02, 0]) { $0.size = [2.2, 0.12, 1.2]; $0.bevel = 0.03 }
        // Outer can and the two end caps with bearing bosses.
        b.add("tube", "housing", "steel") { $0.r = 0.95; $0.inner = 0.9; $0.h = 2.4; $0.axis = [1, 0, 0]; $0.bevel = 0.01; open(&$0) }
        b.add("cyl", "end_cap", "alu", at: [-1.27, 0, 0]) { $0.r = 0.95; $0.h = 0.14; $0.axis = [1, 0, 0]; $0.bevel = 0.03; open(&$0) }
        b.add("cyl", "end_cap_rear", "alu", at: [1.27, 0, 0]) { $0.r = 0.95; $0.h = 0.14; $0.axis = [1, 0, 0]; $0.bevel = 0.03; open(&$0) }
        b.add("cyl", "bearing_front", "chrome", at: [-1.42, 0, 0]) { $0.r = 0.22; $0.h = 0.16; $0.axis = [1, 0, 0]; $0.bevel = 0.03 }
        // Stator: laminated iron yoke, three visible poles (the fourth is in the removed half), each with a copper coil.
        b.add("tube", "stator", "iron", at: [-0.1, 0, 0]) { $0.r = 0.89; $0.inner = 0.74; $0.h = 1.6; $0.axis = [1, 0, 0]; open(&$0) }
        for (name, deg) in [("top", 0.0), ("bottom", 180.0), ("back", 270.0)] {
            b.add("box", "stator_pole_\(name)", "iron", at: radial(-0.1, deg, 0.6), rot: [deg, 0, 0]) { $0.size = [1.4, 0.36, 0.3]; $0.bevel = 0.015 }
            b.add("loft", "pole_shoe_\(name)", "iron", at: [-0.1, 0, 0], rot: [deg, 0, -90]) {
                $0.sections = [Float(-0.7), -0.66, 0.66, 0.7].map { y in
                    let inner: Float = abs(y) > 0.68 ? 0.414 : 0.401
                    let outer: Float = abs(y) > 0.68 ? 0.48 : 0.495
                    let angles = (0...12).map { Float($0) * 0.112 - 0.672 }
                    let back: [[Float]] = angles.reversed().map { [-outer * cos($0), y, outer * sin($0)] }
                    return angles.map { [-inner * cos($0), y, inner * sin($0)] } + back
                }
            }
            b.add("pipe", "winding_\(name)", "copper", at: radial(-0.1, deg, 0.52), rot: [deg, 0, 0]) {
                $0.points = [[-0.42, 0, 0.224], [-0.61, 0, 0.196], [-0.68, 0, 0], [-0.61, 0, -0.196],
                             [-0.42, 0, -0.224], [0.42, 0, -0.224], [0.61, 0, -0.196], [0.68, 0, 0],
                             [0.61, 0, 0.196], [0.42, 0, 0.224], [-0.42, 0, 0.224]]
                $0.repaired = true
                $0.r = 0.019; $0.seg = 8
                $0.copies = StageCopies(n: 7, step: [0, 0.035, 0])
            }
        }
        // Rotor: laminated core, copper windings in its slots, and the shaft through everything.
        b.add("cyl", "rotor", "steel", at: [-0.1, 0, 0]) { $0.r = 0.33; $0.h = 1.1; $0.axis = [1, 0, 0]; $0.bevel = 0.01 }
        b.add("box", "rotor_windings", "copper", at: [-0.1, 0, 0]) {
            $0.size = [1.3, 0.09, 0.15]; $0.bevel = 0.03
            $0.around = StageAround(n: slots, axis: [1, 0, 0], offset: [0, 0.34, 0], twist: nil)
        }
        b.add("cyl", "shaft", "chrome", at: [0, 0, 0]) { $0.r = 0.09; $0.h = 3.3; $0.axis = [1, 0, 0]; $0.bevel = 0.012 }
        // Commutator: a ring of copper bars with insulating gaps, and the two carbon brushes pressed on it by springs.
        b.add("cyl", "commutator", "copper", at: [0.88, 0, 0]) { $0.r = 0.2; $0.h = 0.36; $0.axis = [1, 0, 0]; $0.bevel = 0.012 }
        b.add("box", "commutator_gaps", "black", at: [0.88, 0, 0]) {
            $0.size = [0.36, 0.03, 0.02]
            $0.around = StageAround(n: 12, axis: [1, 0, 0], offset: [0, 0.2, 0], twist: nil)
        }
        for (name, sign) in [("top", 1.0), ("bottom", -1.0)] {
            b.add("box", "brush_\(name)", "black", at: [0.88, sign * 0.3, 0]) { $0.size = [0.2, 0.2, 0.16]; $0.bevel = 0.015 }
            b.add("box", "brush_holder_\(name)", "brass", at: [0.88, sign * 0.5, 0]) { $0.size = [0.3, 0.05, 0.24]; $0.bevel = 0.012 }
            b.add("spring", "brush_spring_\(name)", "steel", at: [0.88, sign * 0.41, 0]) { $0.r = 0.045; $0.wire = 0.01; $0.h = 0.12; $0.coils = 5 }
            b.add("cyl", "terminal_\(name)", "brass", at: [1.42, sign * 0.5, 0]) { $0.r = 0.045; $0.h = 0.2; $0.axis = [1, 0, 0]; $0.bevel = 0.008 }
        }
        return b.parts
    }

    // MARK: Hydraulic jack

    static let hydraulicJackInfo = AssemblyInfo(
        name: "hydraulic_jack",
        summary: "A hydraulic jack: a small pump cylinder worked by a lever handle pushes oil through a check valve into a large ram cylinder, and because the ram has a much bigger area the same pressure lifts a heavy load.",
        parameters: ["lift (0.4): how far the load has been raised, 0 to 1"],
        partNames: ["ram_cylinder", "ram_piston", "pump_cylinder", "pump_piston", "oil", "pipe", "check_valve", "handle", "pivot", "platform", "load", "base"])

    /// Large ram on the left, small pump on the right, both cut open toward the viewer (+z).
    static func buildHydraulicJack(_ params: [String: Double]) -> [StagePartMotion] {
        var b = AssemblyBuilder(params)
        let lift = b.number("lift", 0.4, 0...1)
        let open: (inout StageShape) -> Void = { $0.cut = 180; $0.cutAt = 90; $0.seg = 64 }
        let ramX = -1.4, pumpX = 1.0
        let pistonY = -0.6 + 0.5 * lift                                 // centre of the ram piston
        b.add("box", "base", "iron", at: [0.4, -1.67, 0]) { $0.size = [5.9, 0.14, 1.7]; $0.bevel = 0.04 }
        // Ram: wall, oil below the piston, piston and rod, platform and load.
        b.add("tube", "ram_cylinder", "steel", at: [ramX, -0.6, 0]) { $0.r = 0.95; $0.inner = 0.85; $0.h = 2.0; $0.bevel = 0.015; open(&$0) }
        let oilTop = pistonY - 0.15
        b.add("cyl", "oil", "water", at: [ramX, (oilTop - 1.55) / 2, 0], color: "orange") { $0.r = 0.84; $0.h = Float(oilTop + 1.55); open(&$0) }
        b.add("cyl", "ram_piston", "alu", at: [ramX, pistonY, 0]) { $0.r = 0.845; $0.h = 0.3; $0.bevel = 0.03 }
        b.add("torus", "ram_piston_seal", "rubber", at: [ramX, pistonY - 0.05, 0]) { $0.r = 0.845; $0.tube = 0.025 }
        let platformY = pistonY + 1.55
        b.add("cyl", "ram_rod", "chrome", at: [ramX, (pistonY + 0.15 + platformY) / 2, 0]) { $0.r = 0.2; $0.h = Float(platformY - pistonY - 0.15); $0.bevel = 0.012 }
        b.add("box", "platform", "steel", at: [ramX, platformY, 0]) { $0.size = [2.2, 0.16, 1.4]; $0.bevel = 0.03 }
        b.add("box", "load", "paint:red", at: [ramX, platformY + 0.08 + 0.4, 0]) { $0.size = [1.5, 0.8, 1.0]; $0.bevel = 0.07 }
        // Pump: small bore, oil, piston and a rod up to the handle.
        b.add("tube", "pump_cylinder", "steel", at: [pumpX, -0.6, 0]) { $0.r = 0.36; $0.inner = 0.28; $0.h = 2.0; $0.bevel = 0.012; open(&$0) }
        let pumpPistonY = 0.1
        b.add("cyl", "oil_pump", "water", at: [pumpX, (pumpPistonY - 0.1 - 1.55) / 2, 0], color: "orange") { $0.r = 0.275; $0.h = Float(pumpPistonY - 0.1 + 1.55); open(&$0) }
        b.add("cyl", "pump_piston", "alu", at: [pumpX, pumpPistonY, 0]) { $0.r = 0.278; $0.h = 0.2; $0.bevel = 0.02 }
        // Handle: pivots on a post; the pump rod hangs from its short arm, the grip is at the end of the long arm.
        let tilt = 8.0, pivotX = 1.75, pivotY = 1.2
        let a = tilt * .pi / 180
        func onHandle(_ s: Double) -> [Double] { [pivotX + s * cos(a), pivotY - s * sin(a), 0] }
        let rodAttach = onHandle(pumpX - pivotX)
        b.add("cyl", "pump_rod", "chrome", at: [pumpX, (pumpPistonY + 0.1 + rodAttach[1]) / 2, 0]) { $0.r = 0.06; $0.h = Float(rodAttach[1] - pumpPistonY - 0.1); $0.bevel = 0.008 }
        b.add("box", "handle", "steel", at: onHandle(0.15), rot: [0, 0, -tilt]) { $0.size = [2.3, 0.12, 0.2]; $0.bevel = 0.03 }
        b.add("cyl", "handle_grip", "rubber", at: onHandle(1.0), rot: [0, 0, -tilt]) { $0.r = 0.075; $0.h = 0.6; $0.axis = [1, 0, 0]; $0.bevel = 0.03 }
        b.add("box", "pivot_post", "iron", at: [pivotX, (-1.6 + pivotY) / 2, 0]) { $0.size = [0.22, Float(pivotY + 1.6), 0.4]; $0.bevel = 0.03 }
        b.add("cyl", "pivot", "chrome", at: [pivotX, pivotY, 0]) { $0.r = 0.07; $0.h = 0.5; $0.axis = [0, 0, 1]; $0.bevel = 0.01 }
        b.add("cyl", "pump_pin", "chrome", at: [pumpX, rodAttach[1], 0]) { $0.r = 0.045; $0.h = 0.34; $0.axis = [0, 0, 1]; $0.bevel = 0.008 }
        // Oil line between the two cylinders, with a check valve.
        b.add("pipe", "pipe", "brass") { $0.points = [[-0.5, -1.4, 0], [0.0, -1.4, 0], [0.64, -1.4, 0]]; $0.r = 0.1 }
        b.add("sphere", "check_valve", "chrome", at: [0.1, -1.4, 0]) { $0.r = 0.17 }
        b.add("cyl", "check_valve_nut", "brass", at: [0.1, -1.18, 0]) { $0.r = 0.1; $0.h = 0.12; $0.seg = 6; $0.bevel = 0.01 }
        return b.parts
    }
}
