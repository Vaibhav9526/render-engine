import Foundation

extension AssemblyCatalog {
    static let pistonEngineInfo = AssemblyInfo(
        name: "piston_engine",
        summary: "A single-cylinder four-stroke petrol engine cut open: the piston with rings moves in a finned cylinder, a connecting rod turns the counterweighted crankshaft, and two cam-driven valves with springs and a spark plug sit in the head.",
        parameters: ["animate (1): 1 runs the engine (crank turns, piston slides, rod swings, cams turn); 0 holds the crank_angle pose",
                     "period (3): seconds per crankshaft turn when animated",
                     "crank_angle (55): crankshaft angle in degrees from top dead centre, 0 to 360, only used when animate is 0"],
        partNames: ["cylinder", "piston", "piston_rings", "rod", "crankshaft", "counterweight", "flywheel", "valve", "valve_spring", "spark_plug", "camshaft", "head", "crankcase", "intake", "exhaust"])

    /// Crankshaft along z at the origin, cylinder straight up, cut open toward the viewer (+z). About 3.9 high and 2.6 wide.
    static func buildPistonEngine(_ params: [String: Double]) -> [StagePartMotion] {
        var b = AssemblyBuilder(params)
        b.shift = [0, -1.2, 0]
        let animate = b.number("animate", 1, 0...1) >= 0.5
        let period = b.number("period", 3, 0.5...20)
        // Animated engines are built with the crank at 90 degrees (pin level with the axis) so the motion is a zero-mean sinusoid.
        let theta = (animate ? 90 : b.number("crank_angle", 55, 0...360)) * .pi / 180
        let crankR = 0.25, rodLength = 1.0
        // Crank pin position (x right, y up) and the piston pin straight above the axis, joined by the rod.
        let pin = (x: crankR * sin(theta), y: crankR * cos(theta))
        let pistonPinY = pin.y + (rodLength * rodLength - pin.x * pin.x).squareRoot()
        let open: (inout StageShape) -> Void = { $0.cut = 180; $0.cutAt = 90; $0.seg = 64 }

        b.add("box", "base", "iron", at: [0, -0.74, 0]) { $0.size = [2.5, 0.08, 1.7]; $0.bevel = 0.03 }
        // Crankcase: a half-cut bowl, with the oil sitting in it.
        b.add("lathe", "crankcase", "alu") {
            $0.profile = [[0.5, 0.3], [0.95, 0.26], [0.97, -0.15], [0.9, -0.48], [0.6, -0.66], [0, -0.66]]
            $0.thick = 0.05
            open(&$0)
        }
        b.add("cyl", "oil", "water", at: [0, -0.5, 0], color: "orange") { $0.r = 0.84; $0.h = 0.28; open(&$0) }
        // Crankshaft: main journal, two webs, counterweights opposite the pin, the crank pin.
        let away = atan2(-cos(theta), sin(theta)) * 180 / .pi
        b.add("cyl", "crankshaft", "chrome", rot: [90, 0, 0]) { $0.r = 0.1; $0.h = 1.9; $0.bevel = 0.01 }
        for (side, z) in [("front", 0.27), ("rear", -0.27)] {
            b.add("cyl", "crank_web_\(side)", "steel", at: [pin.x / 2, pin.y / 2, z], rot: [90, 0, 0]) { $0.r = 0.23; $0.h = 0.09; $0.bevel = 0.01 }
            b.add("cyl", "counterweight_\(side)", "iron", at: [0, 0, z], rot: [90, 0, 0]) {
                $0.r = 0.42; $0.h = 0.09; $0.bevel = 0.01; $0.cut = 180; $0.cutAt = Float(away); $0.seg = 40
            }
        }
        b.add("cyl", "crank_pin", "chrome", at: [pin.x, pin.y, 0], rot: [90, 0, 0]) { $0.r = 0.075; $0.h = 0.6; $0.bevel = 0.008 }
        // Flywheel on the rear end of the crankshaft.
        b.add("tube", "flywheel", "iron", at: [0, 0, -1.02], rot: [90, 0, 0]) { $0.r = 0.66; $0.inner = 0.5; $0.h = 0.13; $0.bevel = 0.015 }
        b.add("cyl", "flywheel_hub", "steel", at: [0, 0, -1.02], rot: [90, 0, 0]) { $0.r = 0.15; $0.h = 0.16; $0.bevel = 0.015 }
        b.add("box", "flywheel_spokes", "iron", at: [0, 0, -1.02]) {
            $0.size = [0.4, 0.07, 0.07]; $0.bevel = 0.012
            $0.around = StageAround(n: 5, axis: [0, 0, 1], offset: [0.32, 0, 0], twist: nil)
        }
        // Connecting rod: big end on the crank pin, small end on the piston pin.
        // Animated: the rod is built plumb under the piston pin and swings (the swing loop supplies all of its tilt).
        b.add("frustum", "rod", "steel") {
            $0.from = animate ? [0, Float(pistonPinY - rodLength), 0] : [Float(pin.x), Float(pin.y), 0]; $0.to = [0, Float(pistonPinY), 0]
            $0.r = 0.065; $0.top = 0.042; $0.bevel = 0.01
        }
        b.add("tube", "rod_big_end", "steel", at: [pin.x, pin.y, 0], rot: [90, 0, 0]) { $0.r = 0.13; $0.inner = 0.078; $0.h = 0.2; $0.bevel = 0.01 }
        b.add("tube", "rod_small_end", "steel", at: [0, pistonPinY, 0], rot: [90, 0, 0]) { $0.r = 0.075; $0.inner = 0.04; $0.h = 0.2; $0.bevel = 0.008 }
        // Piston with three rings and the gudgeon pin.
        let crown = pistonPinY + 0.3
        b.add("lathe", "piston", "alu", at: [0, 0, 0]) {
            $0.profile = [[0, crown], [0.38, crown - 0.02], [0.4, crown - 0.05], [0.4, crown - 0.62], [0.34, crown - 0.62], [0.34, crown - 0.15], [0, crown - 0.15]].map { $0.map(Float.init) }
            $0.seg = 56
        }
        b.add("torus", "piston_rings", "iron", at: [0, crown - 0.1, 0]) { $0.r = 0.4; $0.tube = 0.016 }
        b.add("torus", "piston_ring_2", "iron", at: [0, crown - 0.17, 0]) { $0.r = 0.4; $0.tube = 0.016 }
        b.add("torus", "piston_ring_oil", "steel", at: [0, crown - 0.24, 0]) { $0.r = 0.4; $0.tube = 0.016 }
        b.add("cyl", "gudgeon_pin", "chrome", at: [0, pistonPinY, 0], rot: [90, 0, 0]) { $0.r = 0.045; $0.h = 0.74; $0.bevel = 0.006 }
        // Cylinder: finned wall and head, half cut.
        b.add("tube", "cylinder", "steel", at: [0, 1.125, 0]) { $0.r = 0.5; $0.inner = 0.405; $0.h = 1.65; open(&$0) }
        b.add("tube", "cooling_fins", "alu", at: [0.0, 0.52, 0]) {
            $0.r = 0.66; $0.inner = 0.49; $0.h = 0.045; $0.bevel = 0.008
            $0.copies = StageCopies(n: 8, step: [0, 0.17, 0]); open(&$0)
        }
        b.add("lathe", "head", "alu") {
            $0.profile = [[0.5, 1.95], [0.58, 2.03], [0.58, 2.3], [0.34, 2.5], [0, 2.54]]
            $0.thick = 0.07
            open(&$0)
        }
        // Valves: stem, head, spring and retainer, one intake (left) and one exhaust (right).
        for (name, x, mat) in [("intake", -0.22, "chrome"), ("exhaust", 0.22, "copper")] {
            b.add("cyl", "valve_\(name)", mat, at: [x, 2.72, 0]) { $0.r = 0.022; $0.h = 0.62; $0.bevel = 0.004 }
            b.add("frustum", "valve_\(name)_head", mat, at: [x, 2.37, 0]) { $0.r = 0.045; $0.top = 0.14; $0.h = 0.06; $0.bevel = 0.006; $0.axis = [0, -1, 0] }
            b.add("spring", "valve_spring_\(name)", "steel", at: [x, 2.78, 0]) { $0.r = 0.075; $0.wire = 0.014; $0.h = 0.3; $0.coils = 7 }
            b.add("cyl", "valve_retainer_\(name)", "brass", at: [x, 2.95, 0]) { $0.r = 0.1; $0.h = 0.03; $0.bevel = 0.006 }
        }
        // Two overhead camshafts with egg-shaped lobes right above the valve stems.
        for (name, x, lobeAngle) in [("camshaft", -0.22, 26.0), ("camshaft_exhaust", 0.22, -38.0)] {
            b.add("cyl", name, "chrome", at: [x, 3.12, 0], rot: [90, 0, 0]) { $0.r = 0.05; $0.h = 0.95; $0.bevel = 0.006 }
            b.add("loft", "\(name)_lobe", "steel", at: [x, 3.12, 0], rot: [0, 0, lobeAngle]) {
                $0.sections = camLobeSections(width: 0.14)
                $0.axis = [0, 0, 1]
            }
        }
        // Spark plug between the valves, and the spark.
        b.add("cyl", "spark_plug", "ceramic", at: [0, 2.85, 0.0]) { $0.r = 0.048; $0.h = 0.5; $0.bevel = 0.01 }
        b.add("cyl", "spark_plug_nut", "steel", at: [0, 2.58, 0]) { $0.r = 0.075; $0.h = 0.07; $0.seg = 6; $0.bevel = 0.004 }
        b.add("cyl", "spark_plug_cap", "chrome", at: [0, 3.14, 0]) { $0.r = 0.03; $0.h = 0.1; $0.bevel = 0.005 }
        b.add("sphere", "spark", "glow:orange", at: [0, 2.4, 0]) { $0.r = 0.05 }
        // Manifolds: intake on the left, exhaust on the right.
        b.add("pipe", "intake", "alu") {
            $0.points = [[-0.2, 2.38, 0.0], [-0.55, 2.55, 0], [-0.95, 2.4, 0], [-1.15, 2.05, 0]]; $0.r = 0.1
        }
        b.add("pipe", "exhaust", "copper") {
            $0.points = [[0.2, 2.38, 0.0], [0.55, 2.5, 0], [0.95, 2.35, 0], [1.15, 1.95, 0]]; $0.r = 0.1
        }
        if animate { addEngineMotion(&b, period: period, crankR: crankR, rodLength: rodLength) }
        return b.parts
    }

    /// Real crank-slider kinematics from loops and parents: the crank parts ride the crankshaft's spin, the piston slides up and
    /// down by the crank radius, and the connecting rod rides the gudgeon pin, which slides with the piston and rocks by
    /// asin(radius / rod length) so the rod's lower end follows the crank pin around its circle.
    private static func addEngineMotion(_ b: inout AssemblyBuilder, period: Double, crankR: Double, rodLength: Double) {
        // Spin ramps in over 0.4 s, so after that it is 0.2 s behind a plain sine: phase everything else the same amount.
        func phase(_ extra: Double = 0, _ cycle: Double = 1) -> Double {
            var p = (1 - 0.2 / (period * cycle) + extra).truncatingRemainder(dividingBy: 1)
            if p < 0 { p += 1 }
            return p
        }
        func edit(_ name: String, parent: String? = nil, loops: [StagePartLoop]? = nil) {
            guard let i = b.parts.firstIndex(where: { $0.name == name }) else { return }
            if let parent { b.parts[i].parentName = parent }
            if let loops { b.parts[i].loop = loops }
        }
        edit("crankshaft", loops: [StagePartLoop(type: "spin", axis: [0, 0, -1], period: period)])
        for name in ["crank_web_front", "crank_web_rear", "counterweight_front", "counterweight_rear", "crank_pin",
                     "flywheel", "flywheel_hub", "flywheel_spokes"] { edit(name, parent: "crankshaft") }
        edit("rod_big_end", parent: "crank_pin")
        let slide = StagePartLoop(type: "bob", axis: [0, 1, 0], period: period, amp: -crankR, phase: phase())
        for name in ["piston", "piston_rings", "piston_ring_2", "piston_ring_oil"] { edit(name, loops: [slide]) }
        let rock = StagePartLoop(type: "swing", axis: [0, 0, 1], period: period, amp: asin(crankR / rodLength) * 180 / .pi, phase: phase(0.25))
        edit("gudgeon_pin", loops: [slide, rock])
        edit("rod", parent: "gudgeon_pin")
        edit("rod_small_end", parent: "gudgeon_pin")
        // Cams turn at half the crankshaft speed.
        for name in ["camshaft", "camshaft_lobe", "camshaft_exhaust", "camshaft_exhaust_lobe"] {
            edit(name, loops: [StagePartLoop(type: "spin", axis: [0, 0, -1], period: period * 2)])
        }
    }
}

/// An asymmetric cam profile with a round base circle and smoothly blended rise to a narrow nose.
func camLobeSections(width: Float) -> [[[Float]]] {
    [(-0.5, 0.91), (-0.40, 1), (0.40, 1), (0.5, 0.91)].map { (axial: Float, scale: Float) in
        (0..<40).map { i in
            let angle = 2 * Float.pi * Float(i) / 40
            let lift = pow(max(cos(angle), 0), 3) * 0.103
            let radius = (0.093 + lift) * scale
            return [radius * sin(angle), axial * width, radius * cos(angle)]
        }
    }
}
