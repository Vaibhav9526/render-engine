import Foundation

extension AssemblyCatalog {
    static let extraEntries: [Entry] = [
        extraEntry("bicycle", "A diamond-frame bicycle drives the rear wheel through a chain and sprockets.",
              ["front_tire", "down_tube", "fork", "saddle", "chainring", "chain", "rear_sprocket"], [], buildBicycle),
        extraEntry("four_cylinder_engine", "An inline-four cutaway shows four pistons on a common crankshaft and the overhead valve train.",
              ["cylinder_liner_1", "piston_1", "connecting_rod_1", "crankshaft", "camshaft", "valve_springs_1", "timing_chain"],
              ["crank_angle (45): crankshaft phase in degrees"], buildInlineFour),
        extraEntry("rocket", "A Saturn V cutaway shows its three stages, propellant tanks, engine clusters and Apollo spacecraft.",
              ["first_stage", "second_stage", "third_stage", "first_stage_fuel_tank", "first_stage_oxidizer_tank",
               "first_stage_engines", "command_module", "escape_tower"],
              ["section (1): set to 0 for the exterior"], buildRocket),
        extraEntry("human_eye", "A sagittal section of the eye traces light through the cornea and lens to the retina beside the optic nerve.",
              ["sclera", "cornea", "iris", "lens", "vitreous", "retina", "fovea", "optic_nerve"], [], buildEye),
        extraEntry("lungs", "The trachea divides into branching bronchi that feed the three right lung lobes and two left lung lobes.",
              ["trachea", "carina", "right_main_bronchus", "left_main_bronchus", "right_upper_lobe", "left_lower_lobe"],
              ["inflation (0.5): lobe expansion from 0 to 1"], buildLungs),
        extraEntry("plant_cell", "A cutaway plant cell shows a rigid cellulose wall, central vacuole, nucleus and chloroplasts.",
              ["cell_wall", "cell_membrane", "central_vacuole", "nucleus", "chloroplast_1", "grana_1"], [], buildPlantCell),
        extraEntry("microscope", "A compound microscope uses interchangeable objective lenses above a specimen stage and an eyepiece.",
              ["eyepiece", "nosepiece", "objective_4x", "objective_10x", "objective_40x", "stage", "condenser", "focus_knob"],
              ["focus (0.5): stage height from 0 to 1"], buildMicroscope),
        extraEntry("suspension_bridge", "Main cables carry the deck through vertical hangers and transfer the load to towers and anchorages.",
              ["road_deck", "main_cable_near", "hanger_pair_1", "tower_leg_near", "anchorage_left"], [], buildBridge),
        extraEntry("camera", "A DSLR cutaway exposes the lens, reflex mirror, pentaprism, focal-plane shutter and sensor.",
              ["lens_barrel", "front_element", "aperture", "reflex_mirror", "pentaprism", "shutter", "sensor"],
              ["mirror_up (0): set to 1 for the exposure position"], buildCamera),
        extraEntry("steam_engine", "A stationary steam engine uses a boiler and slide valve to drive a piston, flywheel and centrifugal governor.",
              ["boiler", "firebox", "steam_pipe", "slide_valve", "cylinder", "piston", "flywheel", "governor_spindle"],
              ["crank_angle (40): flywheel phase in degrees"], buildSteamEngine)
    ]

    private static func extraEntry(_ name: String, _ summary: String, _ names: [String], _ parameters: [String],
                              _ build: @escaping ([String: Double]) -> [StagePartMotion]) -> Entry {
        Entry(info: AssemblyInfo(name: name, summary: summary, parameters: parameters, partNames: names), build: build)
    }
}

private extension AssemblyBuilder {
    mutating func box(_ name: String, _ mat: String, _ pos: [Double], _ size: [Float], bevel: Float = 0.025, rot: [Double]? = nil) {
        add("box", name, mat, at: pos, rot: rot) { $0.size = size; $0.bevel = bevel }
    }

    mutating func rod(_ name: String, _ mat: String, _ from: [Float], _ to: [Float], _ radius: Float, tip: Float? = nil) {
        add(tip == nil ? "cyl" : "frustum", name, mat) {
            $0.from = from; $0.to = to; $0.r = radius; $0.top = tip; $0.seg = 24; $0.bevel = 0.012
        }
    }

    mutating func pipe(_ name: String, _ mat: String, _ points: [[Float]], _ radius: Float) {
        add("pipe", name, mat) { $0.points = points; $0.r = radius; $0.seg = 12 }
    }

    mutating func ball(_ name: String, _ mat: String, _ pos: [Double], _ radii: [Float], rot: [Double]? = nil) {
        add("sphere", name, mat, at: pos, rot: rot) { $0.r = 1; $0.stretch = radii; $0.seg = 36 }
    }

    mutating func collar(_ name: String, _ mat: String, _ pos: [Double], _ radius: Float, _ inner: Float, _ length: Float,
                         axis: [Float] = [0, 1, 0], section: Float? = nil) {
        add("tube", name, mat, at: pos) {
            $0.r = radius; $0.inner = inner; $0.h = length; $0.axis = axis
            $0.bevel = 0.015; $0.cut = section; $0.cutAt = section == nil ? nil : 90
        }
    }
}

private let alongX: [Float] = [1, 0, 0]
private let alongZ: [Float] = [0, 0, 1]

/// Samples a curved revolved outline between the authored silhouette points.
private func smoothProfile(_ outline: [[Float]]) -> [[Float]] {
    let points = outline.map { SIMD2($0[0], $0[1]) }
    var result: [[Float]] = []
    for i in 0..<(points.count - 1) {
        let start = points[i], end = points[i + 1]
        let before = i == 0 ? 2 * start - end : points[i - 1]
        let after = i + 2 == points.count ? 2 * end - start : points[i + 2]
        let m0 = (end - before) / 2, m1 = (after - start) / 2
        for step in 0..<4 {
            let t = Float(step) / 4, u = 1 - t
            let point = u * u * ((1 + 2 * t) * start + t * m0) + t * t * ((3 - 2 * t) * end - u * m1)
            result.append([max(0, point.x), point.y])
        }
    }
    return result + [outline[outline.count - 1]]
}

private func buildBicycle(_ params: [String: Double]) -> [StagePartMotion] {
    var b = AssemblyBuilder(params)
    let frame = "paint:#226c71"
    let axleY: Float = -0.76
    for (name, x) in [("rear", -1.63), ("front", 1.63)] {
        b.add("lathe", "\(name)_tire", "rubber", at: [x, Double(axleY), 0]) {
            $0.axis = alongZ
            $0.profile = [[0.898, -0.05], [0.94, -0.069], [0.977, -0.057], [0.999, -0.03],
                          [1.006, 0], [0.999, 0.03], [0.977, 0.057], [0.94, 0.069], [0.898, 0.05], [0.898, -0.05]]
        }
        b.collar("\(name)_rim", "alu", [x, Double(axleY), 0], 0.922, 0.865, 0.095, axis: alongZ)
        b.rod("\(name)_hub", "steel", [Float(x), axleY, -0.19], [Float(x), axleY, 0.19], 0.076)
        for (side, z) in [("near", Float(0.13)), ("far", -0.13)] {
            b.add("pipe", "\(name)_spokes_\(side)", "steel", at: [x, Double(axleY), 0]) {
                // A straight spoke runs tangentially from each hub flange to the rim.
                $0.points = [[0, 0.062, z], [side == "near" ? 0.24 : -0.24, 0.847, z * 0.15]]
                $0.repaired = true
                $0.r = 0.008; $0.seg = 6
                $0.around = StageAround(n: 16, axis: alongZ, offset: nil, twist: nil)
            }
        }
    }
    let crank: [Float] = [-0.43, -0.72, 0]
    let seat: [Float] = [-0.98, 0.94, 0]
    let headTop: [Float] = [0.91, 0.99, 0]
    let headBottom: [Float] = [1.04, 0.57, 0]
    b.rod("top_tube", frame, seat, headTop, 0.064)
    b.rod("down_tube", frame, crank, headBottom, 0.092, tip: 0.074)
    b.rod("seat_tube", frame, crank, seat, 0.067)
    b.rod("head_tube", frame, headBottom, headTop, 0.088)
    b.rod("seatpost", "chrome", seat, [-1.08, 1.30, 0], 0.039)
    b.box("saddle", "rubber", [-1.09, 1.35, 0], [0.49, 0.095, 0.25], bevel: 0.044)
    for (side, z) in [("near", Float(0.16)), ("far", -0.16)] {
        let rear: [Float] = [-1.63, axleY, z]
        b.rod("seatstay_\(side)", frame, seat, rear, 0.039)
        b.rod("chainstay_\(side)", frame, [-0.43, -0.72, z], rear, 0.046)
        b.pipe(side == "near" ? "fork" : "fork_far", frame, [[1.04, 0.58, z * 0.8], [1.17, 0.0, z], [1.35, -0.51, z], [1.63, axleY, z]], 0.048)
    }
    b.rod("stem", "alu", headTop, [0.93, 1.34, 0], 0.048)
    b.pipe("handlebar", "alu", [[0.94, 1.34, -0.53], [1.06, 1.39, -0.26], [0.93, 1.34, 0],
                              [1.06, 1.39, 0.26], [0.94, 1.34, 0.53]], 0.035)
    for (side, z) in [("near", Float(1)), ("far", -1)] {
        b.rod("grip_\(side)", "rubber", [0.94, 1.34, z * 0.54], [1.02, 1.375, z * 0.39], 0.045)
        b.rod("crank_arm_\(side)", "alu", [-0.43, -0.72, z * 0.22], [-0.43 + z * 0.25, -0.72 + z * 0.22, z * 0.24], 0.037)
        b.box("pedal_\(side)", "rubber", [-0.43 + Double(z) * 0.25, -0.72 + Double(z) * 0.22, Double(z) * 0.34], [0.21, 0.07, 0.22])
    }
    for (name, x, y, radius, teeth) in [("chainring", -0.43, -0.72, Float(0.33), 42), ("rear_sprocket", -1.63, Double(axleY), 0.15, 18)] {
        b.add("gear", name, "steel", at: [x, y, 0.23]) {
            $0.axis = alongZ; $0.r = radius; $0.hole = radius * 0.42; $0.w = 0.04; $0.tooth = 0.022; $0.teeth = teeth
        }
    }
    b.pipe("chain", "iron", [[-1.65, -0.62, 0.23], [-0.48, -0.39, 0.23], [-0.18, -0.52, 0.23],
                           [-0.12, -0.77, 0.23], [-0.32, -1.02, 0.23], [-0.48, -1.04, 0.23],
                           [-1.65, -0.9, 0.23], [-1.78, -0.83, 0.23], [-1.78, -0.7, 0.23], [-1.65, -0.62, 0.23]], 0.023)
    return b.parts
}

private func buildInlineFour(_ params: [String: Double]) -> [StagePartMotion] {
    var b = AssemblyBuilder(params)
    let phase = b.number("crank_angle", 45, 0...360) * .pi / 180
    b.box("oil_pan", "iron", [0, -1.72, -0.14], [4.22, 0.27, 1.34], bevel: 0.12)
    b.box("cylinder_block", "alu", [0, -0.08, -0.69], [4.2, 1.30, 0.26], bevel: 0.09)
    b.box("cylinder_head", "alu", [0, 0.70, -0.30], [4.27, 0.25, 1.0], bevel: 0.065)
    b.rod("crankshaft", "chrome", [-2.31, -1.21, 0], [2.47, -1.21, 0], 0.11)
    b.add("cyl", "camshaft", "chrome", at: [0.11, 1.40, -0.36]) {
        $0.axis = alongX; $0.r = 0.072; $0.h = 4.56
        $0.copies = StageCopies(n: 2, step: [0, 0, 0.44])
    }
    for (name, z, phaseOffset) in [("intake_cam_lobes", 0.08, 22.0), ("exhaust_cam_lobes", -0.36, -31.0)] {
        b.add("loft", name, "steel", at: [-1.53, 1.4, z], rot: [90 + phase * 90 / .pi + phaseOffset, 0, 0]) {
            $0.sections = camLobeSections(width: 0.15)
            $0.axis = alongX
            $0.copies = StageCopies(n: 4, step: [1.02, 0, 0])
        }
    }
    for (index, x) in [-1.53, -0.51, 0.51, 1.53].enumerated() {
        let n = index + 1
        let sign = index == 0 || index == 3 ? 1.0 : -1.0
        let pinY = -1.21 + 0.24 * cos(phase) * sign
        let z = 0.24 * sin(phase) * sign
        let piston = pinY + sqrt(0.98 * 0.98 - z * z)
        let zPin = Float(z)
        let xPin = Float(x)
        b.collar("cylinder_liner_\(n)", "titanium", [x, 0, 0], 0.49, 0.427, 1.37, section: 180)
        b.add("lathe", "piston_\(n)", "alu", at: [x, piston, 0]) {
            $0.profile = [[0, 0.22], [0.38, 0.22], [0.42, 0.19], [0.42, 0.10], [0.403, 0.10], [0.403, 0.069],
                          [0.42, 0.069], [0.42, 0.044], [0.403, 0.044], [0.403, 0.018], [0.42, 0.018],
                          [0.42, -0.24], [0.37, -0.29], [0.36, 0.16], [0, 0.16], [0, 0.22]]
        }
        if index < 2 {
            b.add("torus", "compression_rings_\(n)", "iron", at: [x, piston + 0.148, 0]) {
                $0.r = 0.419; $0.tube = 0.013
                $0.copies = StageCopies(n: 2, step: [index == 0 ? 3.06 : 1.02, 0, 0])
            }
        }
        b.rod("connecting_rod_\(n)", "steel", [xPin, Float(pinY), zPin], [xPin, Float(piston), 0], 0.067, tip: 0.049)
        b.rod("crankpin_\(n)", "chrome", [xPin - 0.27, Float(pinY), zPin], [xPin + 0.27, Float(pinY), zPin], 0.105)
        b.add("cyl", "crank_webs_\(n)", "iron", at: [x - 0.28, -1.21 + (pinY + 1.21) * 0.3, z * 0.3]) {
            $0.r = 0.34; $0.h = 0.13; $0.axis = alongX; $0.bevel = 0.026
            $0.copies = StageCopies(n: 2, step: [0.56, 0, 0])
        }
        b.add("lathe", "poppet_valves_\(n)", "chrome", at: [x, 0.93, 0.08]) {
            $0.profile = [[0, -0.38], [0.097, -0.38], [0.097, -0.354], [0.033, -0.30], [0.033, 0.31], [0, 0.31]]
            $0.seg = 24; $0.copies = StageCopies(n: 2, step: [0, 0, -0.44])
        }
        b.add("spring", "valve_springs_\(n)", "steel", at: [x, 1.08, 0.08]) {
            $0.r = 0.078; $0.wire = 0.017; $0.h = 0.29; $0.coils = 5
            $0.copies = StageCopies(n: 2, step: [0, 0, -0.44])
        }
    }
    for (name, centre, radius, teeth) in [("cam_sprocket", 1.43, Float(0.34), 28), ("crank_sprocket", -1.21, 0.23, 14)] {
        b.add("gear", name, "steel", at: [2.36, centre, 0.08]) {
            $0.r = radius; $0.w = 0.085; $0.axis = alongX; $0.teeth = teeth; $0.hole = 0.1
        }
    }
    b.pipe("timing_chain", "iron", [[2.36, 1.43, 0.42], [2.36, 1.75, 0.18], [2.36, 1.67, -0.16],
                                   [2.36, 1.41, -0.25], [2.36, -1.21, -0.15], [2.36, -1.45, 0.05],
                                   [2.36, -1.24, 0.3], [2.36, 0.06, 0.36], [2.36, 1.43, 0.42]], 0.036)
    return b.parts
}

private func buildRocket(_ params: [String: Double]) -> [StagePartMotion] {
    var b = AssemblyBuilder(params)
    let section = b.number("section", 1, 0...1) >= 0.5
    let cut: Float? = section ? 150 : nil
    // The horizontal museum display preserves the long first stage and the narrow Apollo stack.
    func shell(_ name: String, _ mat: String, _ profile: [[Float]], thickness: Float) {
        b.add("lathe", name, mat) {
            $0.axis = alongX; $0.profile = profile; $0.thick = thickness; $0.cut = cut; $0.cutAt = 90
        }
    }
    shell("first_stage", "ceramic", [[0.32, -2.65], [0.33, -2.5], [0.29, -2.34], [0.29, -0.73]], thickness: 0.024)
    shell("second_stage", "ceramic", [[0.29, -0.73], [0.29, 0.65]], thickness: 0.025)
    shell("second_stage_interstage", "iron", [[0.295, -0.77], [0.295, -0.67]], thickness: 0.022)
    shell("third_stage_adapter", "ceramic", [[0.29, 0.65], [0.188, 0.94]], thickness: 0.024)
    shell("third_stage", "ceramic", [[0.188, 0.94], [0.188, 1.63]], thickness: 0.022)
    shell("spacecraft_adapter", "ceramic", [[0.188, 1.63], [0.125, 1.98]], thickness: 0.02)
    shell("service_module", "alu", [[0.126, 1.98], [0.126, 2.22]], thickness: 0.018)
    shell("command_module", "ceramic", [[0.127, 2.22], [0.044, 2.42], [0.026, 2.43]], thickness: 0.016)
    b.rod("escape_tower", "ceramic", [2.41, 0, 0], [2.85, 0, 0], 0.029, tip: 0.009)
    b.collar("escape_rocket", "iron", [2.73, 0, 0], 0.034, 0.025, 0.09, axis: alongX)
    for (i, x) in [-2.25, -0.44, 0.98, 1.53].enumerated() {
        b.collar("stringer_band_\(i + 1)", "iron", [x, 0, 0], i < 2 ? 0.296 : 0.193, i < 2 ? 0.278 : 0.177, 0.10, axis: alongX, section: cut)
    }
    for (i, x) in [-1.74, 0.97].enumerated() {
        b.box("display_plinth_\(i + 1)", "iron", [x, -0.51, 0], [0.16, 0.09, 0.76])
        b.add("tube", "display_cradle_\(i + 1)", "steel", at: [x, 0, 0]) {
            $0.axis = alongX; $0.r = i == 0 ? 0.315 : 0.21; $0.inner = i == 0 ? 0.289 : 0.186
            $0.h = 0.075; $0.cut = 250; $0.cutAt = 180
        }
        b.box("display_riser_\(i + 1)", "iron", [x, i == 0 ? -0.37 : -0.32, 0], [0.11, i == 0 ? 0.24 : 0.32, 0.29])
    }
    if section {
        for (name, mat, x, length, radius) in [
            ("first_stage_fuel_tank", "copper", -1.95, Float(0.67), Float(0.254)),
            ("first_stage_oxidizer_tank", "metal:#87abb7", -1.23, 0.71, 0.253),
            ("second_stage_oxidizer_tank", "metal:#87abb7", -0.31, 0.49, 0.248),
            ("second_stage_hydrogen_tank", "metal:#c9a56b", 0.29, 0.67, 0.248),
            ("third_stage_oxidizer_tank", "metal:#87abb7", 1.16, 0.29, 0.152),
            ("third_stage_hydrogen_tank", "metal:#c9a56b", 1.43, 0.25, 0.151)
        ] {
            b.add("lathe", name, mat, at: [x, 0, 0]) {
                let end = length / 2
                $0.axis = alongX
                $0.profile = [[0, -end], [radius * 0.76, -end + 0.021], [radius, -end + 0.059],
                              [radius, end - 0.059], [radius * 0.76, end - 0.021], [0, end]]
            }
        }
        b.ball("lunar_module_ascent_stage", "gold", [1.78, 0, 0], [0.12, 0.09, 0.095])
    }
    for (name, x, radius, count) in [
        ("first_stage_engines", -2.65, Float(0.095), 4),
        ("second_stage_engines", -0.72, 0.068, 4),
        ("third_stage_engine", 0.92, 0.088, 1)
    ] {
        guard section || name == "first_stage_engines" else { continue }
        b.add("lathe", name, "titanium", at: [x, 0, 0]) {
            $0.axis = alongX; $0.thick = 0.012
            $0.profile = [[radius, -0.18], [radius * 0.77, -0.11], [radius * 0.42, 0], [radius * 0.49, 0.065]]
            if count > 1 { $0.around = StageAround(n: count, axis: alongX, offset: [0, 0.13, 0], twist: nil) }
        }
        if count > 1 {
            b.add("lathe", "\(name)_centre", "titanium", at: [x, 0, 0]) {
                $0.axis = alongX; $0.thick = 0.012
                $0.profile = [[radius, -0.18], [radius * 0.70, -0.09], [radius * 0.42, 0], [radius * 0.49, 0.065]]
            }
        }
    }
    return b.parts
}

private func buildEye(_ params: [String: Double]) -> [StagePartMotion] {
    var b = AssemblyBuilder(params)
    // Optical axis points toward the cornea at -x; the sagittal cut exposes the posterior coats.
    func coat(_ name: String, _ mat: String, _ thickness: Float, _ profile: [[Float]]) {
        b.add("lathe", name, mat) {
            $0.axis = alongX; $0.profile = smoothProfile(profile); $0.thick = thickness
            $0.cut = 175; $0.cutAt = 90; $0.seg = 72
        }
    }
    coat("sclera", "ceramic:#f5ecdf", 0.083, [[0.76, -1.11], [1.04, -0.87], [1.23, -0.55],
        [1.33, -0.16], [1.36, 0.19], [1.27, 0.60], [1.07, 0.96], [0.74, 1.23], [0.39, 1.37], [0, 1.42]])
    coat("choroid", "matte:#69392f", 0.038, [[0.97, -0.86], [1.15, -0.54], [1.24, -0.15], [1.27, 0.19],
        [1.18, 0.59], [0.99, 0.92], [0.68, 1.16], [0.36, 1.28], [0, 1.33]])
    coat("retina", "gloss:#de8061", 0.033, [[1.105, -0.49], [1.20, -0.15], [1.23, 0.19],
        [1.14, 0.58], [0.95, 0.90], [0.65, 1.13], [0.33, 1.26], [0, 1.30]])
    coat("cornea", "water:#a9d3da", 0.045, [[0, -1.62], [0.25, -1.59], [0.45, -1.51], [0.63, -1.37], [0.75, -1.22], [0.76, -1.11]])
    b.add("sphere", "vitreous", "glass", at: [0.22, 0, 0], color: "#d3c4aa") {
        $0.r = 1; $0.stretch = [1.02, 1.14, 1.14]; $0.cut = 175; $0.cutAt = 90; $0.seg = 64
    }
    b.collar("iris", "gloss:#536b58", [-1.04, 0, 0], 0.78, 0.29, 0.065, axis: alongX, section: 175)
    b.collar("pupillary_margin", "gloss:#293d32", [-1.084, 0, 0], 0.312, 0.282, 0.034, axis: alongX, section: 175)
    b.ball("lens", "water:#bddee2", [-0.83, 0, 0], [0.24, 0.48, 0.48])
    coat("ciliary_body", "gloss:#934b47", 0.14, [[0.86, -0.96], [0.99, -0.81], [1.04, -0.67], [1.11, -0.57]])
    for i in 1...11 {
        let angle = Float(i) * .pi / 12
        let y = cos(angle), z = -sin(angle)
        b.rod("zonular_fibre_\(i)", "ceramic:#e4c7ac", [-0.86, 0.46 * y, 0.46 * z], [-0.76, 0.87 * y, 0.87 * z], 0.009)
    }
    b.pipe("optic_nerve", "soft:#e2b977", [[1.16, -0.30, -0.18], [1.51, -0.36, -0.23], [1.83, -0.45, -0.36], [2.08, -0.40, -0.51]], 0.18)
    b.ball("optic_disc", "gloss:#f4b373", [1.20, -0.30, -0.23], [0.07, 0.16, 0.14])
    b.ball("fovea", "gloss:#963f30", [1.267, 0.09, -0.12], [0.035, 0.078, 0.074])
    b.pipe("retinal_arteriole", "gloss:#ac5346", [[1.21, -0.3, -0.22], [1.18, -0.14, -0.42], [1.05, 0.08, -0.61], [0.92, 0.30, -0.78]], 0.021)
    return b.parts
}

private func buildLungs(_ params: [String: Double]) -> [StagePartMotion] {
    var b = AssemblyBuilder(params)
    let expansion = Float(0.86 + b.number("inflation", 0.5, 0...1) * 0.18)
    // Each row records height, medial-lateral centre, depth centre, and the two section radii.
    func lobe(_ name: String, _ mat: String, _ side: Float, _ stations: [[Float]]) {
        b.add("loft", name, mat) {
            $0.sections = stations.map { s in
                (0..<36).map { j in
                    let t = 2 * Float.pi * Float(j) / 36
                    let x = side * (s[1] + s[3] * cos(t) * expansion)
                    let z = s[2] + s[4] * sin(t) * expansion
                    return [x, s[0] + 0.16 * cos(t) * s[3], z]
                }
            }
        }
    }
    let upper: [[Float]] = [[-0.30, 1.13, -0.14, 0.64, 0.45], [-0.13, 1.10, -0.17, 0.72, 0.56],
        [0.17, 1.08, -0.13, 0.69, 0.59], [0.49, 1.04, -0.16, 0.59, 0.56], [0.79, 0.98, -0.22, 0.49, 0.48],
        [1.06, 0.91, -0.26, 0.36, 0.35], [1.27, 0.84, -0.31, 0.21, 0.21], [1.40, 0.82, -0.33, 0.04, 0.04]]
    let lower: [[Float]] = [[-1.83, 1.31, -0.20, 0.48, 0.40], [-1.73, 1.25, -0.21, 0.70, 0.55],
        [-1.54, 1.21, -0.23, 0.79, 0.64], [-1.25, 1.19, -0.25, 0.78, 0.66], [-0.96, 1.18, -0.29, 0.72, 0.65],
        [-0.73, 1.17, -0.38, 0.67, 0.56], [-0.54, 1.14, -0.51, 0.52, 0.38], [-0.37, 1.16, -0.57, 0.33, 0.22]]
    lobe("right_upper_lobe", "soft:#ce8589", -1, upper.enumerated().map { index, s in
        [index < 2 ? s[0] - 0.06 : s[0], s[1], s[2], s[3], s[4]]
    })
    lobe("left_upper_lobe", "soft:#cd8488", 1, [[-0.96, 1.42, -0.02, 0.29, 0.24], [-0.76, 1.30, -0.04, 0.60, 0.46],
        [-0.50, 1.23, -0.12, 0.68, 0.54]] + upper.map { [$0[0], $0[1] + 0.10, $0[2], $0[3] * 0.92, $0[4]] })
    lobe("right_lower_lobe", "soft:#b76b76", -1, lower)
    lobe("left_lower_lobe", "soft:#b76c75", 1, lower.map { [$0[0], $0[1] + 0.025, $0[2] - 0.14, $0[3] * 0.91, $0[4]] })
    lobe("right_middle_lobe", "soft:#c87880", -1, [[-0.97, 1.30, 0.20, 0.43, 0.25], [-0.8, 1.20, 0.11, 0.60, 0.35],
        [-0.57, 1.17, 0.06, 0.67, 0.39], [-0.30, 1.14, 0.02, 0.62, 0.42]])
    let airway = "soft:#e8bf9e"
    b.collar("trachea", airway, [0, 1.23, 0.40], 0.20, 0.147, 1.29)
    b.add("torus", "tracheal_cartilage", "ceramic:#e7cbb4", at: [0, 0.65, 0.40]) {
        $0.r = 0.20; $0.tube = 0.023; $0.arc = 285; $0.copies = StageCopies(n: 10, step: [0, 0.13, 0])
    }
    b.ball("carina", airway, [0, 0.59, 0.4], [0.17, 0.135, 0.145])
    for (name, side) in [("right", Float(-1)), ("left", 1)] {
        b.pipe("\(name)_main_bronchus", airway, [[0, 0.63, 0.4], [side * 0.22, 0.40, 0.43],
            [side * 0.52, 0.19, 0.44], [side * 0.79, -0.02, 0.43]], 0.123)
        b.pipe("\(name)_upper_lobar_bronchus", airway, [[side * 0.57, 0.15, 0.45],
            [side * 0.83, 0.21, 0.47], [side * 1.07, 0.53, 0.36], [side * 1.16, 0.74, 0.05]], 0.067)
        b.pipe("\(name)_lower_lobar_bronchus", airway, [[side * 0.73, 0.03, 0.44],
            [side * 0.91, -0.40, 0.53], [side * 1.12, -0.77, 0.49], [side * 1.26, -1.30, 0.23]], 0.078)
        b.pipe("\(name)_basal_bronchus", airway, [[side * 1.09, -0.71, 0.55],
            [side * 1.40, -0.89, 0.48], [side * 1.62, -1.12, 0.22]], 0.041)
    }
    b.pipe("right_middle_lobar_bronchus", airway, [[-0.83, -0.26, 0.49], [-1.18, -0.41, 0.52], [-1.57, -0.48, 0.38]], 0.054)
    return b.parts
}

private func buildPlantCell(_ params: [String: Double]) -> [StagePartMotion] {
    var b = AssemblyBuilder(params)
    let wall = "matte:#9ba65f"
    let lining = "soft:#c3d38d"
    // The cell face is cut open, leaving a continuous polygonal wall around the organelles.
    let outline: [[Float]] = [[-2.25, -0.77], [-1.67, -1.40], [1.47, -1.38], [2.22, -0.70],
                             [2.19, 0.77], [1.58, 1.40], [-1.65, 1.39], [-2.22, 0.76]]
    b.add("loft", "cell_wall_back", wall, rot: [90, 0, 0]) {
        $0.sections = [-1.08, -0.92].map { y in outline.map { [$0[0], y, -$0[1]] } }
    }
    for i in outline.indices {
        let p = outline[i], q = outline[(i + 1) % outline.count]
        let dx = q[0] - p[0], dy = q[1] - p[1]
        let length = hypot(dx, dy)
        let turn = Double(atan2(dy, dx)) * 180 / .pi
        let x = Double((p[0] + q[0]) / 2), y = Double((p[1] + q[1]) / 2)
        b.box(i == 0 ? "cell_wall" : "cell_wall_\(i + 1)", wall, [x, y, -0.30], [length + 0.12, 0.15, 1.57], bevel: 0.06, rot: [0, 0, turn])
        b.box(i == 0 ? "cell_membrane" : "cell_membrane_\(i + 1)", lining, [x * 0.955, y * 0.94, -0.32],
              [length * 0.97, 0.04, 1.48], bevel: 0.017, rot: [0, 0, turn])
    }
    b.ball("central_vacuole", "water:#8fc3ad", [0.42, -0.05, -0.27], [1.40, 0.91, 0.63])
    b.ball("nucleus", "gloss:#a386ab", [-1.42, 0.13, -0.10], [0.53, 0.51, 0.47])
    b.ball("nucleolus", "gloss:#77557e", [-1.37, 0.23, 0.28], [0.19, 0.17, 0.12])
    for (i, site) in [(-1.45, 0.88, -0.05, 64.0), (-0.54, 0.98, -0.08, 80), (0.49, 0.95, 0.01, 100),
                      (1.50, 0.81, 0.08, 49), (1.63, -0.76, 0.06, 119), (0.66, -0.99, 0.14, 88),
                      (-0.43, -0.95, 0.10, 79), (-1.41, -0.72, 0.16, 114)].enumerated() {
        let angle = site.3 * .pi / 180
        b.add("sphere", "chloroplast_\(i + 1)", "gloss:#51863f", at: [site.0, site.1, site.2], rot: [0, 0, site.3]) {
            $0.r = 1; $0.stretch = [0.21, 0.37, 0.16]; $0.cut = 180; $0.cutAt = 90; $0.seg = 40
        }
        b.add("cyl", "grana_\(i + 1)", "gloss:#b1cb59",
              at: [site.0 + 0.22 * sin(angle), site.1 - 0.22 * cos(angle), site.2 + 0.012], rot: [0, 0, site.3]) {
            $0.r = 0.115; $0.h = 0.023; $0.stretch = [1, 1, 0.58]
            $0.copies = StageCopies(n: 7, step: [0, 0.065, 0])
        }
    }
    b.ball("mitochondrion", "gloss:#c87654", [-0.76, -0.47, 0.30], [0.21, 0.14, 0.14], rot: [0, 0, -24])
    b.pipe("endoplasmic_reticulum", "gloss:#7774a4", [[-1.07, 0.4, 0.04], [-0.85, 0.33, 0.10],
          [-1.0, 0.19, 0.17], [-0.75, 0.08, 0.17], [-0.91, -0.08, 0.13], [-0.67, -0.19, 0.09]], 0.044)
    return b.parts
}

private func buildMicroscope(_ params: [String: Double]) -> [StagePartMotion] {
    var b = AssemblyBuilder(params)
    let stage = b.number("focus", 0.5, 0...1) * 0.32 - 0.71
    let enamel = "paint:#e6e3d7"
    b.box("base", enamel, [0, -1.7, 0.05], [1.83, 0.35, 1.50], bevel: 0.14)
    b.box("base_pad", "rubber", [0, -1.87, 0.05], [1.70, 0.10, 1.34], bevel: 0.04)
    b.pipe("arm", enamel, [[0.52, -1.6, -0.30], [0.75, -1.22, -0.30], [0.78, -0.42, -0.30],
                          [0.71, 0.35, -0.30], [0.47, 0.70, -0.22], [0.04, 0.82, -0.10]], 0.25)
    b.box("stage_carriage", "alu", [0.60, stage - 0.08, 0], [0.34, 0.42, 0.37], bevel: 0.05)
    b.box("stage", "black", [-0.10, stage, 0], [1.32, 0.12, 1.07], bevel: 0.045)
    b.box("specimen_slide", "glass:#9fcec9", [-0.20, stage + 0.067, 0], [0.70, 0.03, 0.30], bevel: 0.01)
    b.ball("specimen", "gloss:#a35b72", [-0.23, stage + 0.083, 0.02], [0.076, 0.017, 0.049])
    for (side, z) in [("near", 0.23), ("far", -0.23)] {
        b.box("stage_clip_\(side)", "chrome", [-0.10, stage + 0.08, z], [0.63, 0.035, 0.061])
    }
    b.collar("condenser", "black", [-0.24, stage - 0.18, 0], 0.235, 0.119, 0.22)
    b.ball("condenser_lens", "water:#88aeb7", [-0.24, stage - 0.14, 0], [0.123, 0.049, 0.123])
    b.rod("illuminator", "black", [-0.24, -1.59, 0], [-0.24, -1.36, 0], 0.26, tip: 0.19)
    b.ball("illuminator_lens", "glass:#f3deb7", [-0.24, -1.34, 0], [0.174, 0.042, 0.174])
    b.rod("head", enamel, [-0.23, 0.30, -0.04], [-0.15, 0.85, -0.07], 0.35, tip: 0.32)
    b.rod("eyepiece_tube", enamel, [-0.16, 0.79, -0.07], [-0.65, 1.53, -0.07], 0.194, tip: 0.154)
    b.rod("eyepiece", "black", [-0.60, 1.45, -0.07], [-0.83, 1.77, -0.07], 0.153, tip: 0.187)
    b.add("sphere", "ocular_lens", "water", at: [-0.835, 1.773, -0.07], rot: [0, 0, 35]) {
        $0.r = 1; $0.stretch = [0.141, 0.044, 0.141]
    }
    b.rod("nosepiece", "black", [-0.23, 0.36, 0], [-0.24, 0.23, 0], 0.35, tip: 0.30)
    let objectives: [(String, [Float], [Float], String)] = [
        ("4x", [Float(-0.45), 0.24, -0.02], [-0.63, -0.04, 0], "#a44e41"),
        ("10x", [-0.23, 0.24, 0.13], [-0.23, -0.21, 0.13], "#b9a14d"),
        ("40x", [-0.04, 0.26, -0.11], [0.16, -0.10, -0.26], "#456782")
    ]
    for (name, start, end, band) in objectives {
        let shoulder = zip(start, end).map { $0 * 0.26 + $1 * 0.74 }
        b.rod("objective_\(name)", "chrome", start, shoulder, 0.105, tip: 0.084)
        b.rod("objective_band_\(name)", "paint:\(band)", shoulder, end, 0.084, tip: 0.062)
    }
    for (side, z) in [("near", Float(1)), ("far", -1)] {
        b.rod(side == "near" ? "focus_knob" : "focus_knob_far", "rubber", [0.65, -0.71, z * 0.20], [0.65, -0.71, z * 0.58], 0.215)
        b.rod("fine_focus_\(side)", "black", [0.65, -0.71, z * 0.56], [0.65, -0.71, z * 0.67], 0.119)
    }
    return b.parts
}

private func buildBridge(_ params: [String: Double]) -> [StagePartMotion] {
    var b = AssemblyBuilder(params)
    let tower = "paint:#ad543e"
    let cable = "steel:#626c72"
    let deckY: Float = -0.60
    let towerX: Float = 1.52
    let cableZ: Float = 0.53
    func cableY(_ x: Float) -> Float { -0.22 + 1.91 * (x / towerX) * (x / towerX) }
    b.box("road_deck", "matte:#4c5158", [0, Double(deckY), 0], [5.78, 0.085, 1.13])
    b.box("centreline", "matte:#d9bd75", [0, Double(deckY) + 0.044, 0], [5.70, 0.008, 0.023], bevel: 0)
    for (sign, name) in [(Float(-1), "left"), (1, "right")] {
        b.box("anchorage_\(name)", "ceramic:#aaa59c", [Double(sign) * 2.69, -0.88, 0], [0.59, 0.56, 1.54], bevel: 0.07)
        for (side, z) in [("near", cableZ), ("far", -cableZ)] {
            let name = sign < 0 ? "tower_leg_\(side)" : "tower_leg_right_\(side)"
            b.rod(name, tower, [sign * towerX, -1.67, z], [sign * towerX, 1.70, z], 0.128, tip: 0.093)
            b.box("pier_\(sign < 0 ? "left" : "right")_\(side)", "ceramic:#a9a49a",
                  [Double(sign * towerX), -1.68, Double(z)], [0.38, 0.22, 0.36], bevel: 0.04)
        }
    }
    for (i, y) in [-1.17, 0.18, 0.91, 1.44].enumerated() {
        b.add("box", "tower_crossbeams_\(i + 1)", tower, at: [Double(-towerX), y, 0]) {
            $0.size = [0.15, 0.11, 1.08]; $0.bevel = 0.025
            $0.copies = StageCopies(n: 2, step: [2 * towerX, 0, 0])
        }
    }
    for (side, z) in [("near", cableZ), ("far", -cableZ)] {
        b.add("box", "stiffening_girder_\(side)", tower, at: [0, -0.657, Double(z)]) {
            $0.size = [5.35, 0.065, 0.085]; $0.bevel = 0.012
            $0.copies = StageCopies(n: 2, step: [0, -0.24, 0])
        }
        b.box("guardrail_\(side)", "steel", [0, -0.44, Double(z)], [5.67, 0.03, 0.035])
        for (diagonal, tilt) in [("rise", 49.0), ("fall", -49.0)] {
            let x = diagonal == "rise" ? -2.43 : -2.61
            b.add("cyl", "deck_truss_\(side)_\(diagonal)", tower, at: [x, -0.777, Double(z)], rot: [0, 0, tilt]) {
                // Counter-rotate the copy step so the braces are arrayed along the deck after the part rotates.
                let a = tilt * .pi / 180
                $0.r = 0.022; $0.h = 0.301; $0.seg = 10
                $0.copies = StageCopies(n: 15, step: [Float(0.36 * cos(a)), Float(-0.36 * sin(a)), 0])
            }
        }
        let main = (0...12).map { -towerX + 2 * towerX * Float($0) / 12 }
        let span = main.map { [$0, cableY($0), z] }
        let end: [[Float]] = [[2.80, -0.63, z], [2.4, 0.12, z], [1.93, 1.02, z]]
        b.pipe("main_cable_\(side)", cable, end.map { [-$0[0], $0[1], $0[2]] } + span + end.reversed(), 0.035)
    }
    for (i, x) in [-2.38, -2.03, -1.72, -1.28, -0.96, -0.64, -0.32, 0.32, 0.64, 0.96, 1.28, 1.72, 2.03, 2.38].enumerated() {
        let x = Float(x)
        let top = abs(x) <= towerX ? cableY(x) : 1.69 - (abs(x) - towerX) * 1.84
        b.add("cyl", "hanger_pair_\(i + 1)", cable, at: [Double(x), Double((top + deckY) / 2), Double(-cableZ)]) {
            $0.r = 0.013; $0.h = top - deckY; $0.seg = 10
            $0.copies = StageCopies(n: 2, step: [0, 0, 2 * cableZ])
        }
    }
    return b.parts
}

private func buildCamera(_ params: [String: Double]) -> [StagePartMotion] {
    var b = AssemblyBuilder(params)
    let mirrorUp = b.number("mirror_up", 0, 0...1) >= 0.5
    let body = "black:#393c42"
    let front = "black:#3c4147"
    b.box("body_back", body, [1.10, 0, -0.58], [1.79, 1.69, 0.28], bevel: 0.10)
    b.box("body_floor", body, [1.06, -0.82, 0], [1.86, 0.17, 1.36], bevel: 0.07)
    b.box("body_rear", body, [1.94, -0.04, 0], [0.25, 1.58, 1.40], bevel: 0.1)
    b.box("handgrip", "rubber:#333740", [0.69, -0.07, -0.78], [0.89, 1.65, 0.42], bevel: 0.19)
    b.box("top_cover", body, [1.18, 0.79, -0.36], [1.74, 0.16, 0.88], bevel: 0.07)
    b.collar("lens_mount", "chrome", [0.30, -0.11, 0], 0.68, 0.50, 0.11, axis: alongX, section: 172)
    b.add("lathe", "lens_barrel", front, at: [0, -0.11, 0]) {
        $0.axis = alongX; $0.cut = 172; $0.cutAt = 90; $0.thick = 0.075
        $0.profile = [[0.72, -1.92], [0.73, -1.81], [0.70, -1.70], [0.70, -1.38], [0.65, -1.25],
                      [0.66, -0.32], [0.61, -0.19], [0.60, 0.26]]
    }
    b.collar("focus_ring", "rubber", [-1.51, -0.11, 0], 0.727, 0.687, 0.26, axis: alongX, section: 172)
    b.collar("zoom_ring", "rubber", [-0.72, -0.11, 0], 0.685, 0.65, 0.29, axis: alongX, section: 172)
    for (name, x, radius, depth) in [
        ("front_element", -1.78, Float(0.62), Float(0.13)), ("zoom_group", -1.11, 0.49, 0.12), ("rear_element", -0.22, 0.44, 0.10)
    ] {
        b.ball(name, "water:#779aab", [x, -0.11, 0], [depth, radius, radius])
        b.collar("\(name)_retainer", "alu", [x + 0.07, -0.11, 0], radius + 0.035, radius - 0.025, 0.047, axis: alongX)
    }
    b.collar("aperture", "iron", [-0.69, -0.11, 0], 0.52, 0.24, 0.034, axis: alongX)
    b.add("box", "diaphragm_blades", "black", at: [-0.71, -0.11, 0]) {
        $0.size = [0.025, 0.42, 0.22]; $0.bevel = 0.01
        $0.around = StageAround(n: 7, axis: alongX, offset: [0, 0.37, 0], twist: nil)
    }
    b.box("reflex_mirror", "chrome", mirrorUp ? [0.78, 0.30, 0] : [0.91, -0.01, 0],
          [0.87, 0.038, 0.80], bevel: 0.012, rot: [0, 0, mirrorUp ? 0 : 45])
    b.rod("mirror_hinge", "steel", [1.22, 0.30, -0.43], [1.22, 0.30, 0.43], 0.035)
    b.box("focusing_screen", "glass:#b7c7bd", [0.93, 0.53, 0], [0.91, 0.035, 0.82])
    let prism: [[Float]] = [[0.58, 0.60], [1.38, 0.60], [1.49, 0.94], [1.04, 1.27], [0.59, 1.03]]
    b.add("loft", "pentaprism", "water:#9eaba8", rot: [90, 0, 0]) {
        $0.sections = [-0.36, 0.36].map { z in prism.map { [$0[0], z, -$0[1]] } }
    }
    b.collar("viewfinder", "rubber", [1.72, 0.71, 0], 0.21, 0.15, 0.23, axis: alongX)
    b.box("sensor", "gloss:#86728d", [1.65, -0.08, 0], [0.068, 0.62, 0.84], bevel: 0.015)
    b.box("sensor_frame", "brass", [1.71, -0.08, 0], [0.071, 0.75, 0.99], bevel: 0.02)
    // The closed shutter is sectioned across its width so the sensor behind it remains visible.
    b.box("shutter", "iron", [1.51, mirrorUp ? 0.35 : 0.083, mirrorUp ? 0 : -0.25],
          [0.042, mirrorUp ? 0.12 : 0.34, mirrorUp ? 0.91 : 0.41], bevel: 0.009)
    b.box("shutter_lower_blades", "iron", [1.51, mirrorUp ? -0.52 : -0.244, mirrorUp ? 0 : -0.25],
          [0.042, mirrorUp ? 0.23 : 0.32, mirrorUp ? 0.91 : 0.41], bevel: 0.01)
    b.rod("mode_dial", "rubber", [1.58, 0.83, -0.42], [1.58, 0.95, -0.42], 0.20)
    b.rod("release_button", "chrome", [0.56, 0.70, -0.76], [0.56, 0.82, -0.76], 0.072)
    return b.parts
}

private func buildSteamEngine(_ params: [String: Double]) -> [StagePartMotion] {
    var b = AssemblyBuilder(params)
    let angle = b.number("crank_angle", 40, 0...360) * .pi / 180
    let cast = "paint:#455c50"
    b.box("bedplate", "iron", [0, -1.28, 0], [5.78, 0.22, 1.61], bevel: 0.06)
    b.box("firebox", "iron", [-2.00, -0.94, 0], [1.20, 0.51, 1.27], bevel: 0.09)
    b.box("firedoor", "black", [-2.00, -0.96, 0.64], [0.44, 0.29, 0.06], bevel: 0.055)
    b.add("lathe", "boiler", "paint:#50534c", at: [-1.73, -0.24, 0]) {
        $0.axis = alongX; $0.thick = 0.055
        $0.profile = [[0, -1.0], [0.45, -0.98], [0.55, -0.87], [0.57, -0.75], [0.57, 0.71],
                      [0.53, 0.81], [0.44, 0.88], [0, 0.90]]
    }
    for (i, x) in [-2.44, -1.90, -1.35, -1.01].enumerated() {
        b.collar("boiler_band_\(i + 1)", "steel", [x, -0.24, 0], 0.584, 0.562, 0.07, axis: alongX)
    }
    b.rod("chimney", "iron", [-2.34, 0.26, 0], [-2.34, 1.38, 0], 0.16, tip: 0.10)
    b.collar("chimney_cap", "iron", [-2.34, 1.39, 0], 0.16, 0.078, 0.085)
    b.ball("steam_dome", "brass", [-1.43, 0.31, 0], [0.23, 0.25, 0.24])
    b.rod("safety_valve", "brass", [-1.43, 0.44, 0], [-1.43, 0.75, 0], 0.073)
    b.pipe("steam_pipe", "copper", [[-1.24, 0.41, 0.05], [-0.95, 0.43, 0.14], [-0.64, 0.35, 0.19],
                                  [-0.47, 0.10, 0.19], [-0.43, -0.12, 0.18]], 0.07)
    b.box("cylinder_bed", cast, [-0.37, -0.97, 0], [0.99, 0.44, 0.82], bevel: 0.07)
    b.collar("cylinder", cast, [-0.38, -0.58, 0], 0.33, 0.259, 1.03, axis: alongX, section: 156)
    b.collar("gland", "brass", [0.19, -0.58, 0], 0.165, 0.07, 0.12, axis: alongX)
    b.box("slide_valve", "brass", [-0.39, -0.17, 0.02], [0.72, 0.24, 0.42], bevel: 0.056)
    b.rod("exhaust_pipe", "iron", [-0.39, -0.15, -0.17], [-0.39, -0.15, -0.75], 0.088)
    let wheelX = 1.90, wheelY = -0.24
    let crankX = wheelX + 0.24 * cos(angle), crankY = wheelY + 0.24 * sin(angle)
    let dy = crankY + 0.58
    let crosshead = crankX - sqrt(1.51 * 1.51 - dy * dy)
    let pistonX = crosshead - 0.92
    b.rod("piston", "alu", [Float(pistonX - 0.09), -0.58, 0], [Float(pistonX + 0.02), -0.58, 0], 0.239)
    b.rod("piston_rod", "chrome", [Float(pistonX), -0.58, 0], [Float(crosshead), -0.58, 0], 0.054)
    b.box("crosshead", "steel", [crosshead, -0.58, 0], [0.23, 0.19, 0.24], bevel: 0.045)
    b.rod("connecting_rod", "steel", [Float(crosshead), -0.58, 0.14], [Float(crankX), Float(crankY), 0.14], 0.067, tip: 0.083)
    b.rod("crank_web", "iron", [Float(wheelX), Float(wheelY), 0.11], [Float(crankX), Float(crankY), 0.11], 0.10)
    b.rod("crankshaft", "chrome", [Float(wheelX), Float(wheelY), -0.65], [Float(wheelX), Float(wheelY), 0.57], 0.112)
    b.collar("flywheel", cast, [wheelX, wheelY, 0.43], 0.91, 0.78, 0.20, axis: alongZ)
    b.rod("flywheel_hub", "iron", [Float(wheelX), Float(wheelY), 0.31], [Float(wheelX), Float(wheelY), 0.56], 0.20)
    b.add("box", "flywheel_spokes", cast, at: [wheelX, wheelY, 0.43], rot: [0, 0, angle * 180 / .pi]) {
        $0.size = [0.115, 0.68, 0.105]; $0.bevel = 0.04
        $0.around = StageAround(n: 6, axis: alongZ, offset: [0, 0.47, 0], twist: nil)
    }
    b.box("bearing_stand", cast, [wheelX, -0.77, -0.37], [0.48, 0.78, 0.35], bevel: 0.09)
    b.rod("governor_spindle", "brass", [0.58, -0.99, -0.39], [0.58, 1.0, -0.39], 0.047)
    b.collar("governor_collar", "brass", [0.58, 0.42, -0.39], 0.12, 0.047, 0.11)
    for (name, x) in [("left", Float(0.32)), ("right", 0.84)] {
        b.rod("governor_arm_\(name)", "brass", [0.58, 0.95, -0.39], [x, 0.62, -0.39], 0.023)
        b.rod("governor_link_\(name)", "brass", [0.58, 0.42, -0.39], [x, 0.62, -0.39], 0.018)
        b.ball("governor_weight_\(name)", "brass", [Double(x), 0.62, -0.39], [0.092, 0.105, 0.092])
    }
    return b.parts
}
