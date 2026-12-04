import Foundation

extension AssemblyCatalog {
    // MARK: Lever

    static let leverInfo = AssemblyInfo(
        name: "lever",
        summary: "A seesaw lever: a beam resting on a wedge fulcrum with a weight on each side; it balances when weight times arm length is equal on both sides, otherwise the side with the larger turning effect goes down.",
        parameters: ["left_weight (4): left load, 0.5 to 10", "right_weight (2): right load, 0.5 to 10",
                     "left_arm (1): distance from fulcrum to the left load, 0.4 to 2.4", "right_arm (2): distance from fulcrum to the right load, 0.4 to 2.4"],
        partNames: ["beam", "fulcrum", "pivot", "weight_left", "weight_right", "base"])

    /// Beam along x with the fulcrum at the origin, viewer on +z.
    static func buildLever(_ params: [String: Double]) -> [StagePartMotion] {
        var b = AssemblyBuilder(params)
        let lw = b.number("left_weight", 4, 0.5...10), rw = b.number("right_weight", 2, 0.5...10)
        let la = b.number("left_arm", 1, 0.4...2.4), ra = b.number("right_arm", 2, 0.4...2.4)
        let left = lw * la, right = rw * ra
        // Tilt: left side down is a positive turn about z. Equal turning effects stay level.
        let tilt = 16.0 * (left - right) / (left + right)
        let angle = tilt * .pi / 180
        func onBeam(_ along: Double, _ up: Double) -> [Double] {
            [along * cos(angle) - up * sin(angle), along * sin(angle) + up * cos(angle), 0]
        }
        let length = la + ra + 0.9, beamCentre = (ra - la) / 2
        b.add("box", "base", "iron", at: [0, -0.74, 0]) { $0.size = [Float(max(length, 4.4) + 0.6), 0.12, 1.3]; $0.bevel = 0.04 }
        // Fulcrum: a triangular prism (a three-sided cylinder lying along z).
        b.add("cyl", "fulcrum", "iron", at: [0, -0.45, 0], rot: [0, 0, 90]) { $0.r = 0.45; $0.top = 0.45; $0.h = 0.8; $0.seg = 3; $0.bevel = 0.02; $0.axis = [0, 0, 1] }
        b.add("box", "beam", "wood", at: onBeam(beamCentre, 0.09), rot: [0, 0, tilt]) { $0.size = [Float(length), 0.14, 0.55]; $0.bevel = 0.025 }
        b.add("cyl", "pivot", "chrome", at: onBeam(0, 0.09)) { $0.r = 0.065; $0.h = 0.8; $0.bevel = 0.01; $0.axis = [0, 0, 1] }
        for (side, w, arm, sign) in [("left", lw, la, -1.0), ("right", rw, ra, 1.0)] {
            let s = 0.24 * pow(w, 1.0 / 3.0)                      // heavier loads are visibly larger
            b.add("box", "weight_\(side)", "paint", at: onBeam(sign * arm, 0.16 + s / 2), rot: [0, 0, tilt], color: side == "left" ? "red" : "blue") { $0.size = [Float(s), Float(s), Float(s * 0.9)]; $0.bevel = 0.03 }
        }
        return b.parts
    }

    // MARK: Pulley

    static let pulleyInfo = AssemblyInfo(
        name: "pulley",
        summary: "A block and tackle: a fixed pulley hung from a beam, a moving pulley carrying a weight, and one rope that runs from the fixed block down round the moving pulley, up and over the fixed pulley to the hand; two rope strands share the load, so the pull is half the weight.",
        parameters: ["lift (0.3): how far the weight is raised, 0 to 1"],
        partNames: ["ceiling", "pulley_fixed", "pulley_moving", "block_fixed", "block_moving", "rope", "weight", "hook"])

    /// Rope strands in the xy plane, viewer on +z; the pulling end comes forward a little.
    static func buildPulley(_ params: [String: Double]) -> [StagePartMotion] {
        var b = AssemblyBuilder(params)
        let lift = b.number("lift", 0.3, 0...1)
        let upperY = 1.2, upperR = 0.3, upperX = -0.1
        let lowerR = 0.4, lowerY = -0.45 + 0.5 * lift
        let sheave: (Double) -> [[Float]] = { r in
            [[0.06, -0.085], [r, -0.085], [r, -0.06], [r - 0.045, -0.025], [r - 0.045, 0.025], [r, 0.06], [r, 0.085], [0.06, 0.085]].map { $0.map { Float($0) } }
        }
        // A block: a solid back cheek and a front frame of four bars, so the sheave stays visible.
        func frame(_ name: String, x: Double, y: Double, width: Double, height: Double) {
            var n = 0
            b.add("box", name, "alu", at: [x, y, -0.14]) { $0.size = [Float(width), Float(height), 0.04]; $0.bevel = 0.015 }
            for sx in [-1.0, 1.0] {
                n += 1; b.add("box", "\(name)_side_\(n)", "alu", at: [x + sx * (width / 2 - 0.03), y, 0.14]) { $0.size = [0.06, Float(height), 0.04]; $0.bevel = 0.012 }
            }
            for sy in [-1.0, 1.0] {
                n += 1; b.add("box", "\(name)_bar_\(n)", "alu", at: [x, y + sy * (height / 2 - 0.03), 0.14]) { $0.size = [Float(width), 0.06, 0.04]; $0.bevel = 0.012 }
            }
        }
        b.add("box", "ceiling", "wood", at: [0, 1.92, 0]) { $0.size = [2.6, 0.2, 0.9]; $0.bevel = 0.03 }
        // Fixed block: sheave, side plates, axle, eye bolt to the ceiling.
        b.add("lathe", "pulley_fixed", "steel", at: [upperX, upperY, 0]) { $0.profile = sheave(upperR); $0.axis = [0, 0, 1]; $0.seg = 48 }
        frame("block_fixed", x: upperX, y: upperY, width: 0.7, height: 0.9)
        b.add("cyl", "axle_fixed", "chrome", at: [upperX, upperY, 0]) { $0.r = 0.04; $0.h = 0.4; $0.axis = [0, 0, 1] }
        b.add("torus", "eye_fixed", "steel", at: [upperX, 1.64, 0], rot: [90, 0, 0]) { $0.r = 0.09; $0.tube = 0.025 }
        // Moving block.
        b.add("lathe", "pulley_moving", "steel", at: [0, lowerY, 0]) { $0.profile = sheave(lowerR); $0.axis = [0, 0, 1]; $0.seg = 48 }
        frame("block_moving", x: 0, y: lowerY, width: 0.95, height: 1.05)
        b.add("cyl", "axle_moving", "chrome", at: [0, lowerY, 0]) { $0.r = 0.05; $0.h = 0.4; $0.axis = [0, 0, 1] }
        let hookTop = lowerY - 0.55
        b.add("cyl", "hook", "steel", at: [0, hookTop - 0.17, 0]) { $0.r = 0.035; $0.h = 0.34; $0.bevel = 0.01 }
        let weightTop = hookTop - 0.4
        b.add("torus", "hook_eye", "steel", at: [0, weightTop + 0.05, 0], rot: [90, 0, 0]) { $0.r = 0.1; $0.tube = 0.026 }
        b.add("box", "weight", "iron", at: [0, weightTop - 0.37, 0]) { $0.size = [0.9, 0.74, 0.7]; $0.bevel = 0.05 }
        // Rope: anchored under the fixed block, down round the moving pulley, up and over the fixed pulley, then forward to the hand.
        var pts: [[Float]] = []
        func p(_ x: Double, _ y: Double, _ z: Double = 0) { pts.append([Float(x), Float(y), Float(z)]) }
        let anchorY = upperY - 0.45
        p(lowerR, anchorY)
        p(lowerR, (anchorY + lowerY) / 2)
        p(lowerR, lowerY)
        for k in 1..<8 { let a = Double.pi * Double(k) / 8; p(lowerR * cos(a), lowerY - lowerR * sin(a)) }
        p(-lowerR, lowerY)
        p(-lowerR, (lowerY + upperY) / 2)
        p(upperX - upperR, upperY)
        for k in 1..<8 { let a = Double.pi * Double(k) / 8; p(upperX - upperR * cos(a), upperY + upperR * sin(a)) }
        p(upperX + upperR, upperY)
        p(upperX + upperR, upperY - 0.3, 0.08)
        p(upperX + upperR, upperY - 0.9, 0.3)
        p(upperX + upperR, -1.2, 0.34)
        p(upperX + upperR, -1.7, 0.34)
        b.add("pipe", "rope", "soft", color: "tan") { $0.points = pts; $0.r = 0.028; $0.seg = 10 }
        b.add("cyl", "rope_handle", "wood", at: [upperX + upperR, -1.78, 0.34]) { $0.r = 0.06; $0.h = 0.3; $0.bevel = 0.02 }
        b.add("sphere", "rope_anchor", "steel", at: [lowerR, anchorY, 0]) { $0.r = 0.045 }
        return b.parts
    }

    // MARK: Wind turbine

    static let windTurbineInfo = AssemblyInfo(
        name: "wind_turbine",
        summary: "A horizontal-axis wind turbine: a tapered tower, a nacelle housing the generator, a nose cone hub and slim twisted blades that turn the rotor when wind hits them head on.",
        parameters: ["blades (3): number of rotor blades, 2 to 5"],
        partNames: ["tower", "nacelle", "hub", "blade", "ground"])

    /// Rotor faces +z (toward the viewer); tower along y with the ground at the bottom.
    static func buildWindTurbine(_ params: [String: Double]) -> [StagePartMotion] {
        var b = AssemblyBuilder(params)
        let blades = b.int("blades", 3, 2...5)
        let hubY = 0.4
        b.add("cyl", "ground", "matte", at: [0, -1.92, 0], color: "leaf") { $0.r = 1.5; $0.h = 0.06; $0.bevel = 0.02 }
        b.add("cyl", "foundation", "ceramic", at: [0, -1.85, 0], color: "grey") { $0.r = 0.42; $0.h = 0.1; $0.bevel = 0.02 }
        b.add("frustum", "tower", "gloss", at: [0, (hubY - 0.25 - 1.8) / 2, 0], color: "white") { $0.r = 0.24; $0.top = 0.12; $0.h = Float(hubY - 0.25 + 1.8); $0.bevel = 0.012 }
        b.add("frustum", "tower_band", "gloss", at: [0, -1.5, 0], color: "red") { $0.r = 0.236; $0.top = 0.226; $0.h = 0.18 }
        // Nacelle: a rounded housing behind the hub, with a darker rear and a small vent.
        b.add("box", "nacelle", "gloss", at: [0, hubY, -0.3], color: "white") { $0.size = [0.36, 0.38, 1.1]; $0.bevel = 0.11 }
        b.add("box", "nacelle_rear", "gloss", at: [0, hubY + 0.03, -0.84], color: "grey") { $0.size = [0.3, 0.3, 0.1]; $0.bevel = 0.05 }
        // Hub with its nose cone.
        b.add("lathe", "hub", "gloss", at: [0, hubY, 0.2], color: "white") {
            $0.profile = [[0, 0.0], [0.16, 0.02], [0.2, 0.14], [0.17, 0.3], [0.1, 0.43], [0.02, 0.5], [0, 0.5]]
            $0.axis = [0, 0, 1]; $0.seg = 48
        }
        // Blades: five slices, each pitched a little less than the one nearer the hub, so the blade twists and tapers.
        let rootR = 0.25, tipR = 1.33
        let slices = 5
        let startAngle = 18.0
        for k in 0..<slices {
            let t0 = Double(k) / Double(slices), t1 = Double(k + 1) / Double(slices)
            let y0 = rootR + (tipR - rootR) * t0, y1 = rootR + (tipR - rootR) * t1
            func chord(_ t: Double) -> Double { 0.17 * (1 - t) + 0.045 * t }
            let twist = 26.0 * (1 - (t0 + t1) / 2) + 4
            let name = k == 0 ? "blade" : "blade_\(k + 1)"
            b.add("frustum", name, "gloss", at: [0, hubY, 0.2], rot: [0, 0, startAngle], color: "white") {
                $0.r = Float(chord(t0)); $0.top = Float(chord(t1)); $0.h = Float(y1 - y0 + 0.05)
                $0.stretch = [1, 1, 0.3]
                $0.around = StageAround(n: blades, axis: [0, 0, 1], offset: [0, Float((y0 + y1) / 2), 0], twist: Float(twist))
            }
        }
        return b.parts
    }
}
