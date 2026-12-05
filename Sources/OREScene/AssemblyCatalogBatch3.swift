import Foundation
import simd

extension AssemblyCatalog {
    static let batch3Entries: [Entry] = [
        batch3Entry("wristwatch_movement", "A mainspring drives a wheel train metered by a lever escapement and balance.",
                    ["mainspring_barrel", "center_wheel", "escape_wheel", "pallet_fork", "balance_wheel", "hairspring", "winding_stem"], [], buildWatch),
        batch3Entry("grand_piano_action", "A grand piano key throws a felt hammer upward through a double-escapement action.",
                    ["key", "capstan", "jack", "repetition_lever", "hammer_felt", "strings", "damper_felt"], [], buildPiano),
        batch3Entry("lighthouse", "Stepped Fresnel prisms concentrate light from the lamp inside the lantern room.",
                    ["tower", "gallery_rail", "lantern_roof", "fresnel_lens", "lamp"], [], buildLighthouse),
        batch3Entry("stirling_engine", "A gamma Stirling engine shuttles sealed gas between hot and cold ends to drive its power piston.",
                    ["hot_cap", "displacer", "cooling_fins", "transfer_pipe", "power_piston", "flywheel"],
                    ["crank_angle (40): shaft phase in degrees"], buildStirling),
        batch3Entry("human_ear", "A cutaway follows sound from the pinna through three ossicles to the spiral cochlea.",
                    ["pinna", "ear_canal", "eardrum", "malleus", "incus", "stapes", "cochlea", "superior_canal", "eustachian_tube"], [], buildEar),
        batch3Entry("skeleton_hand", "Eight carpals support five metacarpals and fourteen phalanges in the hand.",
                    ["radius", "scaphoid", "capitate", "thumb_metacarpal", "index_proximal_phalanx", "middle_distal_phalanx"], [], buildHand),
        batch3Entry("tower_crane", "A trolley carries the hoist along a lattice jib balanced by a counterjib.",
                    ["mast", "working_jib", "counterjib", "counterweights", "trolley", "hook"],
                    ["trolley_position (0.7): travel from 0 to 1"], buildCrane),
        batch3Entry("hydroelectric_dam", "A penstock feeds the powerhouse turbine and a draft tube returns water downstream.",
                    ["reservoir", "dam_body", "spillway", "penstock", "turbine_runner", "generator", "draft_tube"], [], buildDam)
    ]

    private static func batch3Entry(_ name: String, _ summary: String, _ names: [String], _ parameters: [String],
                                    _ build: @escaping ([String: Double]) -> [StagePartMotion]) -> Entry {
        Entry(info: AssemblyInfo(name: name, summary: summary, parameters: parameters, partNames: names), build: build)
    }
}

private typealias Point = SIMD3<Float>
private let xAxis: [Float] = [1, 0, 0]
private let zAxis: [Float] = [0, 0, 1]

private extension Point {
    var floats: [Float] { [x, y, z] }
    var doubles: [Double] { [Double(x), Double(y), Double(z)] }
}

private extension AssemblyBuilder {
    mutating func block(_ name: String, _ material: String, _ center: Point, _ size: Point,
                        bevel: Float = 0.025, angle: Float = 0, copies: StageCopies? = nil) {
        add("box", name, material, at: center.doubles, rot: angle == 0 ? nil : [0, 0, Double(angle)]) {
            $0.size = size.floats; $0.bevel = bevel; $0.copies = copies
        }
    }

    mutating func bar(_ name: String, _ material: String, _ start: Point, _ end: Point, _ radius: Float,
                      tip: Float? = nil) {
        add(tip == nil ? "cyl" : "frustum", name, material) {
            $0.from = start.floats; $0.to = end.floats; $0.r = radius; $0.top = tip; $0.seg = 24
        }
    }

    mutating func curve(_ name: String, _ material: String, _ points: [Point], _ radius: Float) {
        add("pipe", name, material) { $0.points = points.map(\.floats); $0.r = radius; $0.seg = 16 }
    }

    mutating func oval(_ name: String, _ material: String, _ center: Point, _ radii: Point) {
        add("sphere", name, material, at: center.doubles) { $0.r = 1; $0.stretch = radii.floats; $0.seg = 32 }
    }

    mutating func annulus(_ name: String, _ material: String, _ center: Point, _ outer: Float, _ inner: Float,
                          _ height: Float, axis: [Float]? = nil, cut: Float? = nil) {
        add("tube", name, material, at: center.doubles) {
            $0.r = outer; $0.inner = inner; $0.h = height; $0.axis = axis; $0.seg = 80
            $0.cut = cut; $0.cutAt = cut == nil ? nil : 90
        }
    }

    mutating func prism(_ name: String, _ material: String, _ outline: [[Float]], depth: ClosedRange<Float>) {
        // Turn loft sections normal to z so the outline is authored in the viewing plane.
        add("loft", name, material, rot: [90, 0, 0]) {
            $0.sections = [depth.lowerBound, depth.upperBound].map { z in outline.map { [$0[0], z, -$0[1]] } }
        }
    }
}

private func buildWatch(_ params: [String: Double]) -> [StagePartMotion] {
    var b = AssemblyBuilder(params)
    let nickel = "alu:#bfc4c8"
    let gold = "brass:#c29b55"
    let polished = "chrome:#a7adb5"
    let ruby = "gloss:#aa3155"
    b.bar("mainplate", nickel, [0, 0, -0.31], [0, 0, -0.04], 1.84)
    b.annulus("movement_ring", "steel:#747e89", [0, 0, -0.04], 1.89, 1.79, 0.20, axis: zAxis)
    b.annulus("mainspring_barrel", gold, [-0.77, 0.74, 0.16], 0.67, 0.60, 0.33, axis: zAxis)
    b.bar("barrel_arbor", polished, [-0.77, 0.74, 0.04], [-0.77, 0.74, 0.47], 0.083)
    let wheels: [(String, Point, Float, Int)] = [
        ("barrel_wheel", [-0.77, 0.74, 0.10], 0.73, 65),
        ("center_wheel", [0.21, 0.53, 0.13], 0.54, 54),
        ("third_wheel", [0.87, 0.09, 0.23], 0.37, 46),
        ("fourth_wheel", [0.34, -0.32, 0.31], 0.41, 48),
        ("escape_wheel", [-0.17, -0.28, 0.43], 0.25, 15),
        ("crown_wheel", [0.97, 0.85, 0.41], 0.29, 28),
        ("ratchet_wheel", [0.44, 1.31, 0.42], 0.42, 32)
    ]
    for (name, center, radius, teeth) in wheels {
        let winding = name == "crown_wheel" || name == "ratchet_wheel"
        let spoked = !winding && name != "barrel_wheel"
        b.add("gear", name, winding ? polished : gold, at: center.doubles) {
            $0.axis = zAxis; $0.r = radius; $0.w = 0.065; $0.teeth = teeth; $0.tooth = radius * 0.11
            $0.hole = radius * (spoked ? 0.71 : 0.16)
        }
        if spoked {
            b.add("box", "\(name)_spokes", gold, at: center.doubles) {
                $0.size = [radius * 0.13, radius * 0.80, 0.06]; $0.bevel = 0.012
                $0.around = StageAround(n: name == "escape_wheel" ? 4 : 5, axis: zAxis,
                                       offset: [0, radius * 0.46, 0], twist: nil)
            }
        }
        if name != "barrel_wheel" {
            b.oval("\(name)_jewel", ruby, center + [0, 0, 0.066], [0.064, 0.064, 0.032])
        }
    }
    // Each driven pinion runs in the plane of the preceding wheel, underneath its own wheel.
    for i in 1..<5 {
        let (name, center, _, teeth) = wheels[i]
        let (_, driver, driverRadius, _) = wheels[i - 1]
        let offset = SIMD2(center.x - driver.x, center.y - driver.y)
        let radius = simd_length(offset) - driverRadius + 0.021
        b.add("gear", "\(name)_pinion", polished, at: [Double(center.x), Double(center.y), Double(driver.z)]) {
            $0.axis = zAxis; $0.r = radius; $0.w = 0.072; $0.teeth = teeth > 20 ? 12 : 9
            $0.tooth = radius * 0.16
        }
    }
    let spring = (0...132).map { i -> Point in
        let t = Float(i) / 132
        let theta = t * 10 * Float.pi
        let r = 0.095 + t * 0.485
        return [-0.77 + r * cos(theta), 0.74 + r * sin(theta), 0.27]
    }
    b.curve("mainspring", "steel:#738295", spring, 0.016)
    b.prism("train_bridge", nickel, [[0.56, -1.30], [1.12, -0.93], [1.54, -0.20], [1.54, 0.60],
            [1.36, 0.85], [1.17, 0.59], [1.15, -0.28], [0.78, -0.90]], depth: 0.11...0.34)
    b.prism("barrel_bridge", nickel, [[-0.14, 1.65], [0.40, 1.72], [1.15, 1.31], [1.39, 0.85],
            [0.88, 0.68], [0.64, 0.94], [0.15, 1.05]], depth: 0.17...0.36)
    let balance: Point = [-0.77, -0.91, 0.50]
    b.annulus("balance_wheel", gold, balance, 0.66, 0.566, 0.13, axis: zAxis)
    b.add("box", "balance_arms", gold, at: balance.doubles) {
        $0.size = [0.08, 0.55, 0.09]; $0.bevel = 0.02
        $0.around = StageAround(n: 3, axis: zAxis, offset: [0, 0.315, 0], twist: nil)
    }
    b.add("sphere", "balance_screws", polished, at: balance.doubles) {
        $0.r = 0.033; $0.around = StageAround(n: 16, axis: zAxis, offset: [0, 0.645, 0.064], twist: nil)
    }
    b.curve("hairspring", "steel:#557b9b", (0...143).map { i in
        let t = Float(i) / 143
        let angle = t * 12 * Float.pi
        let radius = 0.063 + t * 0.457
        return balance + [radius * cos(angle), radius * sin(angle), 0.12]
    }, 0.012)
    b.bar("balance_staff", polished, balance - [0, 0, 0.17], balance + [0, 0, 0.20], 0.061)
    b.oval("balance_jewel", ruby, balance + [0, 0, 0.20], [0.070, 0.070, 0.034])
    b.curve("pallet_fork", polished, [[-0.09, -0.55, 0.46], [-0.39, -0.55, 0.46],
                                     [-0.53, -0.68, 0.46], [-0.70, -0.71, 0.46]], 0.038)
    b.oval("entry_pallet", ruby, [-0.11, -0.52, 0.46], [0.045, 0.055, 0.032])
    b.oval("exit_pallet", ruby, [-0.37, -0.42, 0.46], [0.04, 0.054, 0.032])
    b.bar("winding_stem", polished, [1.37, 0.25, 0.07], [2.15, 0.25, 0.07], 0.048)
    b.add("gear", "winding_crown", "steel", at: [2.13, 0.25, 0.07]) {
        $0.r = 0.22; $0.w = 0.17; $0.teeth = 26; $0.tooth = 0.018; $0.axis = xAxis
    }
    b.bar("bridge_screw", polished, [1.27, -0.54, 0.34], [1.27, -0.54, 0.42], 0.084)
    return b.parts
}

private func buildPiano(_ params: [String: Double]) -> [StagePartMotion] {
    var b = AssemblyBuilder(params)
    let maple = "matte:#c59a63"
    let spruce = "matte:#dfbd85"
    let felt = "soft:#a43c44"
    let cream = "ceramic:#f0e4cf"
    b.block("keyframe", "matte:#6f4c35", [-0.02, -1.42, 0], [5.38, 0.17, 1.46], bevel: 0.045)
    b.block("front_rail", maple, [-1.85, -1.22, 0], [0.25, 0.27, 1.37])
    b.block("balance_rail", maple, [-0.56, -1.22, 0], [0.29, 0.28, 1.37])
    b.block("back_rail", maple, [1.82, -1.26, 0], [0.34, 0.22, 1.37])
    b.prism("key", spruce, [[-2.63, -1.02], [-1.39, -0.95], [0.44, -0.86], [1.87, -0.78],
            [1.88, -0.98], [-0.52, -1.10], [-2.63, -1.19]], depth: -0.20...0.20)
    b.block("keytop", cream, [-2.02, -0.96, 0], [1.24, 0.068, 0.43], angle: 3)
    b.block("neighboring_keytops", cream, [-2.03, -0.96, -0.49], [1.20, 0.067, 0.39], angle: 3,
            copies: StageCopies(n: 2, step: [0, 0, 0.98]))
    b.block("sharp_keytop", "black:#38353a", [-1.08, -0.89, -0.25], [0.92, 0.20, 0.23], bevel: 0.045, angle: 3)
    b.bar("balance_pin", "steel", [-0.57, -1.15, 0], [-0.57, -0.86, 0], 0.045)
    b.bar("capstan", "brass", [0.73, -0.87, 0], [0.73, -0.57, 0], 0.062)
    b.oval("capstan_head", "brass", [0.73, -0.57, 0], [0.104, 0.045, 0.090])
    b.block("action_rail", "steel:#87817d", [1.59, -0.45, -0.08], [0.27, 0.28, 1.42], bevel: 0.045)
    b.prism("action_bracket", "iron:#676664", [[1.40, -1.28], [1.70, -1.28], [1.94, 0.37],
            [1.65, 0.51], [1.55, -0.37]], depth: -0.59 ... -0.44)
    b.prism("wippen", maple, [[0.58, -0.58], [0.76, -0.38], [1.48, -0.29], [1.62, -0.38],
            [1.49, -0.52], [0.82, -0.51], [0.73, -0.62]], depth: -0.096...0.096)
    b.oval("wippen_center_pin", "steel", [1.47, -0.38, 0.10], [0.055, 0.055, 0.027])
    b.prism("jack", spruce, [[0.57, -0.45], [0.69, -0.33], [0.70, 0.26], [0.60, 0.29],
            [0.56, -0.31], [0.36, -0.34], [0.38, -0.44]], depth: -0.065...0.065)
    b.prism("repetition_lever", spruce, [[0.39, 0.17], [0.74, 0.20], [1.15, 0.29], [1.32, 0.19],
            [1.12, 0.15], [0.75, 0.12], [0.42, 0.08]], depth: -0.14...0.14)
    b.block("repetition_lever_pivot", maple, [1.19, -0.08, 0], [0.13, 0.51, 0.18], bevel: 0.035, angle: -15)
    b.curve("repetition_spring", "brass", [[0.92, -0.41, 0.11], [0.99, -0.15, 0.11], [0.87, 0.01, 0.11], [0.78, 0.12, 0.11]], 0.018)
    b.bar("let_off_screw", "brass", [0.40, -0.36, 0], [0.40, 0.04, 0], 0.028)
    b.oval("let_off_button", felt, [0.40, -0.22, 0], [0.076, 0.038, 0.073])
    b.block("hammer_flange", maple, [1.47, 0.47, 0], [0.44, 0.15, 0.22], bevel: 0.05)
    b.bar("hammer_shank", spruce, [1.35, 0.47, 0], [-0.94, 0.57, 0], 0.065, tip: 0.049)
    b.oval("knuckle", "soft:#a88354", [0.67, 0.36, 0], [0.12, 0.105, 0.113])
    b.oval("hammer_felt", cream, [-0.97, 0.77, 0], [0.26, 0.40, 0.218])
    b.oval("hammer_molding", maple, [-0.94, 0.69, 0.155], [0.127, 0.25, 0.074])
    b.bar("backcheck_wire", "steel", [0.04, -0.92, 0], [-0.36, -0.19, 0], 0.036)
    b.block("backcheck", felt, [-0.42, -0.11, 0], [0.30, 0.29, 0.24], bevel: 0.055, angle: -21)
    let strings: [Float] = [-0.14, 0, 0.14]
    for (index, z) in strings.enumerated() {
        b.bar(index == 0 ? "strings" : "unison_string_\(index + 1)", "steel:#967954",
              [-1.59, 1.28, z], [2.55, 1.28, z], 0.019)
    }
    b.block("damper_head", "black:#433533", [0.12, 1.50, 0], [0.37, 0.16, 0.50], bevel: 0.043)
    b.block("damper_felt", cream, [0.12, 1.38, 0], [0.31, 0.16, 0.44], bevel: 0.038)
    b.curve("damper_wire", "steel", [[0.12, 1.52, 0], [0.23, 1.15, 0], [0.99, 0.93, 0], [1.83, 0.67, 0], [1.83, -0.53, 0]], 0.026)
    b.block("damper_underlever", maple, [1.92, -0.65, 0], [0.61, 0.106, 0.20], angle: 8)
    b.block("string_bridge", maple, [2.37, 1.18, 0], [0.19, 0.19, 0.85], bevel: 0.035)
    return b.parts
}

private func buildLighthouse(_ params: [String: Double]) -> [StagePartMotion] {
    var b = AssemblyBuilder(params)
    let plaster = "ceramic:#ede3cb"
    let crimson = "paint:#aa4539"
    let metal = "iron:#3a4247"
    let bronze = "brass:#a78a5d"
    b.add("lathe", "foundation", "ceramic:#9c9c8c") {
        $0.profile = [[0, -1.94], [0.81, -1.94], [0.85, -1.90], [0.85, -1.82], [0.76, -1.75], [0, -1.75]]
    }
    let courses: [(String, String, [[Float]])] = [
        ("tower", plaster, [[0.64, -1.77], [0.62, -1.60], [0.56, -1.07]]),
        ("lower_daymark", crimson, [[0.56, -1.07], [0.49, -0.41]]),
        ("upper_tower", plaster, [[0.49, -0.41], [0.43, 0.27]]),
        ("upper_daymark", crimson, [[0.43, 0.27], [0.403, 0.68]])
    ]
    for (name, material, outline) in courses {
        b.add("lathe", name, material) { $0.profile = outline; $0.thick = 0.08; $0.seg = 72 }
    }
    b.block("entrance_door", metal, [0, -1.50, 0.612], [0.215, 0.40, 0.070], bevel: 0.045)
    b.block("door_threshold", "ceramic:#b2ab98", [0, -1.73, 0.657], [0.29, 0.065, 0.14])
    let windows: [(Int, Float, Float)] = [(1, -0.76, 0.515), (2, -0.02, 0.451), (3, 0.46, 0.408)]
    for (i, y, z) in windows {
        b.block("window_sill_\(i)", plaster, [0, y - 0.10, z + 0.022], [0.16, 0.04, 0.08])
        b.block("tower_window_\(i)", metal, [0, y, z], [0.103, 0.19, 0.037], bevel: 0.026)
    }
    b.add("lathe", "gallery_corbels", plaster) {
        $0.profile = [[0.41, 0.60], [0.49, 0.65], [0.54, 0.73], [0.63, 0.78], [0.63, 0.84]]
        $0.thick = 0.085
    }
    b.bar("gallery_deck", metal, [0, 0.78, 0], [0, 0.86, 0], 0.73)
    for (name, y) in [("gallery_rail", 1.115), ("gallery_midrail", 0.98)] {
        b.add("torus", name, metal, at: [0, y, 0]) { $0.r = 0.69; $0.tube = 0.016; $0.seg = 80 }
    }
    b.add("cyl", "gallery_balusters", metal, at: [0, 0.979, 0]) {
        $0.r = 0.017; $0.h = 0.26; $0.around = StageAround(n: 18, axis: nil, offset: [0, 0, 0.69], twist: nil)
    }
    b.bar("lantern_sill", crimson, [0, 0.86, 0], [0, 0.95, 0], 0.484)
    b.add("cyl", "lantern_mullions", metal, at: [0, 1.235, 0]) {
        $0.r = 0.021; $0.h = 0.61; $0.around = StageAround(n: 10, axis: nil, offset: [0, 0, 0.45], twist: nil)
    }
    b.add("lathe", "lantern_roof", crimson) {
        $0.profile = [[0, 1.51], [0.53, 1.51], [0.54, 1.56], [0.50, 1.59], [0.38, 1.65],
                      [0.24, 1.75], [0.11, 1.82], [0, 1.83]]
    }
    b.bar("roof_ventilator", metal, [0, 1.79, 0], [0, 1.925, 0], 0.085, tip: 0.048)
    b.bar("lightning_rod", bronze, [0, 1.89, 0], [0, 1.99, 0], 0.014)
    b.bar("lens_pedestal", bronze, [0, 0.91, 0], [0, 1.093, 0], 0.17, tip: 0.12)
    b.oval("lamp", "glow:#ffd47f", [0, 1.235, 0], [0.107, 0.137, 0.107])
    b.add("lathe", "fresnel_lens", "glass:#76abb7") {
        $0.thick = 0.024; $0.cut = 82; $0.cutAt = 90; $0.seg = 80
        $0.profile = [[0.19, 0.985], [0.27, 1.035], [0.234, 1.052], [0.32, 1.105], [0.282, 1.116],
                      [0.365, 1.17], [0.331, 1.185], [0.367, 1.223], [0.367, 1.264], [0.333, 1.292],
                      [0.364, 1.301], [0.278, 1.354], [0.317, 1.366], [0.23, 1.419], [0.264, 1.430], [0.178, 1.478]]
    }
    b.add("glowring", "lamp_halo", "glow:#ffe2a5", at: [0, 1.22, 0]) { $0.r = 0.124; $0.tube = 0.009 }
    return b.parts
}

private func buildStirling(_ params: [String: Double]) -> [StagePartMotion] {
    var b = AssemblyBuilder(params)
    let phase = Float(b.number("crank_angle", 40, 0...360)) * .pi / 180
    let cold = "alu:#a5b0ba"
    let hot = "copper:#b27456"
    let cast = "paint:#395c63"
    let steel = "chrome:#aeb7bc"
    let axisY: Float = 0.81
    let axisX: Float = 1.17
    b.block("bedplate", "iron:#555b60", [-0.12, -1.63, 0], [5.15, 0.22, 1.65], bevel: 0.077)
    b.block("displacer_bracket", cast, [-1.98, -1.17, -0.42], [0.41, 0.83, 0.29], bevel: 0.075, angle: -12)
    b.block("power_cylinder_bracket", cast, [-0.58, -1.13, -0.37], [0.35, 0.84, 0.28], bevel: 0.065, angle: 11)
    b.block("burner_base", "brass:#87774f", [-2.04, -1.47, 0.1], [0.73, 0.13, 0.66], bevel: 0.095)
    b.bar("burner", "brass", [-2.04, -1.45, 0.1], [-2.04, -1.24, 0.1], 0.18, tip: 0.09)
    b.oval("flame", "glow:#ef823c", [-2.04, -1.21, 0.10], [0.064, 0.10, 0.060])
    b.add("lathe", "hot_cap", hot, at: [-2.04, 0, 0.10]) {
        $0.profile = [[0, -1.11], [0.25, -1.10], [0.36, -1.047], [0.40, -0.95], [0.40, -0.58]]
        $0.thick = 0.053; $0.cut = 126; $0.cutAt = 90
    }
    b.annulus("cold_cylinder", cold, [-2.04, -0.31, 0.10], 0.41, 0.349, 0.59, cut: 126)
    b.add("tube", "cooling_fins", cold, at: [-2.04, -0.57, 0.10]) {
        $0.r = 0.49; $0.inner = 0.394; $0.h = 0.035; $0.cut = 126; $0.cutAt = 90
        $0.copies = StageCopies(n: 7, step: [0, 0.079, 0])
    }
    b.annulus("displacer_head", "steel:#6d7880", [-2.04, 0.015, 0.10], 0.433, 0.068, 0.084)
    let displacerPin: Point = [axisX - 0.20 * cos(phase), axisY - 0.20 * sin(phase), -0.20]
    let powerPin: Point = [axisX - 0.21 * sin(phase), axisY + 0.21 * cos(phase), 0.36]
    let displacement = displacerPin.y - axisY
    let stroke = powerPin.y - axisY
    b.bar("displacer", "steel:#b3a99a", [-2.04, -0.88 + displacement, 0.1], [-2.04, -0.32 + displacement, 0.1], 0.291)
    b.bar("displacer_rod", steel, [-2.04, -0.41 + displacement, 0.1], [-2.04, 0.37 + displacement, 0.1], 0.044)
    b.annulus("rod_gland", "brass", [-2.04, 0.10, 0.1], 0.102, 0.043, 0.10)
    b.curve("transfer_pipe", hot, [[-1.66, -0.36, 0.02], [-1.46, -0.36, -0.17], [-1.31, -0.52, -0.27],
                                   [-1.13, -0.64, -0.24], [-0.85, -0.64, 0.02]], 0.088)
    b.annulus("power_cylinder", "steel:#697e87", [-0.60, -0.49, 0.14], 0.28, 0.225, 0.71, cut: 134)
    b.bar("power_cylinder_base", cold, [-0.60, -0.86, 0.14], [-0.60, -0.75, 0.14], 0.285)
    b.bar("power_piston", steel, [-0.60, -0.43 + stroke, 0.14], [-0.60, -0.25 + stroke, 0.14], 0.219)
    b.bar("piston_rod", steel, [-0.60, -0.27 + stroke, 0.14], [-0.60, 0.26 + stroke, 0.14], 0.054)
    b.bar("displacer_link", cast, [-2.04, 0.37 + displacement, 0.10], displacerPin, 0.055)
    b.bar("power_link", steel, [-0.60, 0.26 + stroke, 0.14], powerPin, 0.059)
    for (name, pin) in [("displacer", displacerPin), ("power", powerPin)] {
        b.bar("\(name)_crank_web", cast, [axisX, axisY, pin.z], pin, 0.092)
        b.bar("\(name)_crankpin", steel, pin - [0, 0, 0.075], pin + [0, 0, 0.075], 0.059)
    }
    b.block("flywheel_stand", cast, [axisX, -0.46, -0.38], [0.41, 2.21, 0.32], bevel: 0.085)
    b.annulus("main_bearing", "brass", [axisX, axisY, -0.38], 0.19, 0.113, 0.29, axis: zAxis)
    b.bar("crankshaft", steel, [axisX, axisY, -0.68], [axisX, axisY, 0.86], 0.105)
    b.annulus("flywheel", cast, [axisX, axisY, 0.76], 1.045, 0.893, 0.21, axis: zAxis)
    b.annulus("flywheel_tire", "steel:#a0a6a1", [axisX, axisY, 0.76], 1.06, 1.027, 0.17, axis: zAxis)
    b.bar("flywheel_hub", cast, [axisX, axisY, 0.62], [axisX, axisY, 0.91], 0.216)
    b.add("box", "flywheel_spokes", cast, at: [Double(axisX), Double(axisY), 0.76], rot: [0, 0, Double(phase * 180 / .pi)]) {
        $0.size = [0.105, 0.79, 0.116]; $0.bevel = 0.04
        $0.around = StageAround(n: 5, axis: zAxis, offset: [0, 0.55, 0], twist: nil)
    }
    return b.parts
}

private func buildEar(_ params: [String: Double]) -> [StagePartMotion] {
    var b = AssemblyBuilder(params)
    let skin = "soft:#c98174"
    let ridge = "soft:#e9a396"
    let bone = "ceramic:#e2c4a1"
    let labyrinth = "gloss:#83b7b3"
    let nerve = "soft:#d5a95f"
    // The lateral pinna is shown turned toward the viewer, with the medial structures in section.
    b.oval("pinna", skin, [-1.95, 0.12, 0.12], [0.78, 1.31, 0.33])
    b.oval("lobule", ridge, [-1.86, -0.92, 0.37], [0.37, 0.48, 0.28])
    b.oval("concha", "soft:#995e58", [-1.74, -0.015, 0.40], [0.49, 0.62, 0.14])
    b.curve("helix", ridge, [[-1.86, -0.82, 0.40], [-2.16, -0.70, 0.42], [-2.40, -0.30, 0.43],
        [-2.55, 0.16, 0.41], [-2.51, 0.60, 0.39], [-2.29, 1.02, 0.37], [-1.96, 1.21, 0.34],
        [-1.63, 1.19, 0.31], [-1.39, 0.99, 0.32], [-1.31, 0.69, 0.37], [-1.49, 0.45, 0.46],
        [-1.74, 0.30, 0.52], [-1.88, 0.17, 0.50]], 0.112)
    b.curve("antihelix", ridge, [[-1.89, -0.62, 0.52], [-2.13, -0.44, 0.54], [-2.23, -0.13, 0.55],
        [-2.22, 0.22, 0.53], [-2.13, 0.49, 0.50], [-1.99, 0.70, 0.49], [-1.90, 0.96, 0.43]], 0.093)
    b.curve("antihelix_crus", ridge, [[-2.20, 0.39, 0.53], [-2.28, 0.64, 0.45], [-2.35, 0.76, 0.43]], 0.064)
    b.oval("tragus", ridge, [-1.35, -0.30, 0.51], [0.20, 0.25, 0.17])
    b.oval("antitragus", ridge, [-1.70, -0.58, 0.48], [0.20, 0.14, 0.15])
    let boneOutline: [SIMD2<Float>] = [[-1.48, 0.50], [-0.92, 0.86], [-0.27, 1.01], [0.31, 1.15],
        [1.48, 1.46], [2.28, 1.13], [2.55, 0.68], [2.33, 0.1], [1.75, -0.70], [0.69, -0.94],
        [0.06, -0.73], [-0.54, -0.83], [-1.03, -0.69], [-1.53, -0.38]]
    let rounded = boneOutline.indices.flatMap { i -> [SIMD2<Float>] in
        let a = boneOutline[i], next = boneOutline[(i + 1) % boneOutline.count]
        return [a * 0.78 + next * 0.22, a * 0.22 + next * 0.78]
    }
    b.add("loft", "temporal_bone", bone, rot: [90, 0, 0]) {
        let stations: [(Float, Float)] = [(-0.73, 0.84), (-0.66, 0.97), (-0.46, 1), (-0.35, 0.93)]
        $0.sections = stations.map { depth, scale in rounded.map { [$0.x * scale, depth, -$0.y * scale] } }
    }
    b.oval("tympanic_cavity", "soft:#a26558", [0.16, -0.03, -0.35], [0.59, 0.48, 0.105])
    b.curve("ear_canal", "soft:#974e43", [[-1.62, -0.23, 0.48], [-1.28, -0.17, 0.31], [-0.95, -0.055, 0.15],
        [-0.61, -0.035, 0.10], [-0.37, -0.09, 0.10]], 0.158)
    b.curve("canal_floor", ridge, [[-1.56, -0.37, 0.46], [-1.18, -0.36, 0.29], [-0.87, -0.25, 0.16],
        [-0.57, -0.23, 0.12], [-0.31, -0.24, 0.10]], 0.078)
    b.bar("eardrum", "gloss:#dba39a", [-0.36, -0.10, 0.11], [-0.31, -0.103, 0.13], 0.225)
    let ossicle = "ceramic:#f3d7ac"
    b.curve("malleus", ossicle, [[-0.29, -0.24, 0.19], [-0.24, -0.05, 0.20], [-0.17, 0.14, 0.21], [-0.13, 0.27, 0.22]], 0.055)
    b.oval("malleus_head", ossicle, [-0.13, 0.24, 0.23], [0.109, 0.107, 0.09])
    b.curve("incus", ossicle, [[-0.055, 0.26, 0.21], [0.12, 0.18, 0.22], [0.186, -0.037, 0.23], [0.32, -0.08, 0.23]], 0.061)
    b.add("torus", "stapes", ossicle, at: [0.41, -0.08, 0.23]) {
        $0.r = 0.097; $0.tube = 0.027; $0.axis = zAxis; $0.stretch = [1.27, 0.76, 1]
    }
    b.oval("oval_window", "gloss:#63938f", [0.52, -0.08, 0.23], [0.06, 0.105, 0.088])
    b.oval("vestibule", labyrinth, [0.71, 0.09, 0.21], [0.24, 0.28, 0.22])
    let canals: [(String, Point, Point)] = [
        ("superior_canal", [-0.46, 0.15, 0.03], [0.02, 0.92, 0.21]),
        ("posterior_canal", [0.45, 0.20, -0.24], [0.05, 0.73, -0.48]),
        ("lateral_canal", [0.46, 0.06, -0.01], [0.17, 0.27, 0.48])
    ]
    for (name, across, up) in canals {
        b.curve(name, labyrinth, (0...40).map { i in
            let t = 2 * Float.pi * Float(i) / 40
            return Point(0.69, 0.19, 0.17) + across * (0.50 * sin(t)) + up * ((1 - cos(t)) * 0.50)
        }, 0.081)
    }
    b.curve("cochlea", labyrinth, (0...118).map { i in
        let t = Float(i) / 118
        let a = (0.93 + t * 4.7) * Float.pi
        let radius = 0.63 * (1 - 0.91 * t)
        return [1.26 + radius * cos(a), -0.50 + radius * sin(a), 0.15 + 0.47 * t]
    }, 0.109)
    b.curve("cochlear_base", labyrinth, [[0.66, -0.34, 0.15], [0.61, -0.22, 0.17], [0.68, -0.10, 0.19]], 0.10)
    b.curve("cochlear_nerve", nerve, [[1.35, -0.54, 0.18], [1.60, -0.39, 0.03], [1.96, -0.27, 0.04], [2.40, -0.13, 0.02]], 0.093)
    b.curve("vestibular_nerve", nerve, [[0.85, 0.18, 0.06], [1.21, 0.10, -0.01], [1.64, -0.05, 0.0], [1.96, -0.23, 0.04]], 0.062)
    b.curve("eustachian_tube", "soft:#b78665", [[0.13, -0.39, 0.07], [0.35, -0.59, 0.105], [0.64, -0.83, 0.20],
        [1.02, -1.12, 0.29], [1.27, -1.30, 0.32]], 0.106)
    return b.parts
}

private func buildHand(_ params: [String: Double]) -> [StagePartMotion] {
    var b = AssemblyBuilder(params)
    let ivory = "ceramic:#e7d8b7"
    let carpal = "ceramic:#d9c8a8"
    // The shaft narrows between the enlarged joint surfaces, with a flattened dorsal profile.
    func longBone(_ name: String, _ base: Point, _ tip: Point, _ radius: Float, distal: Bool = false) {
        let direction = simd_normalize(tip - base)
        let length = simd_distance(base, tip)
        let stations: [(Float, Float)] = [(0, 0.59), (0.065, 0.91), (0.14, 1), (0.30, 0.65),
            (0.60, 0.58), (0.80, distal ? 0.54 : 0.75), (0.92, distal ? 0.75 : 0.89), (0.985, 0.62), (1, 0.40)]
        b.add("loft", name, ivory, at: base.doubles) {
            $0.axis = direction.floats
            $0.sections = stations.map { fraction, width in
                return (0..<20).map { i in
                    let theta = 2 * Float.pi * Float(i) / 20
                    return [cos(theta) * radius * width, fraction * length, sin(theta) * radius * width * 0.78]
                }
            }
        }
    }
    longBone("radius", [-0.50, -1.98, -0.04], [-0.44, -1.27, -0.035], 0.208)
    longBone("ulna", [0.38, -1.98, -0.10], [0.44, -1.44, -0.105], 0.137)
    let carpals: [(String, Point, Point)] = [
        ("scaphoid", [-0.43, -1.15, 0.00], [0.22, 0.19, 0.14]),
        ("lunate", [-0.065, -1.21, -0.01], [0.185, 0.151, 0.154]),
        ("triquetrum", [0.265, -1.205, -0.04], [0.170, 0.145, 0.148]),
        ("pisiform", [0.31, -1.21, 0.145], [0.107, 0.11, 0.093]),
        ("trapezium", [-0.58, -0.91, 0.075], [0.174, 0.155, 0.135]),
        ("trapezoid", [-0.26, -0.93, -0.02], [0.141, 0.14, 0.127]),
        ("capitate", [0.035, -0.91, -0.025], [0.158, 0.185, 0.144]),
        ("hamate", [0.36, -0.94, -0.055], [0.21, 0.166, 0.134])
    ]
    for (name, center, radii) in carpals { b.oval(name, carpal, center, radii) }
    let digits: [(String, Float, [Point])] = [
        ("thumb", 0.153, [[-0.63, -0.79, 0.06], [-1.08, -0.31, 0.16], [-1.44, 0.16, 0.18], [-1.67, 0.53, 0.14]]),
        ("index", 0.122, [[-0.27, -0.83, -0.01], [-0.51, 0.25, 0.02], [-0.61, 0.96, 0.025], [-0.67, 1.40, 0.04], [-0.73, 1.72, 0.05]]),
        ("middle", 0.135, [[0.025, -0.78, -0.024], [-0.018, 0.36, -0.065], [-0.018, 1.08, -0.07], [-0.025, 1.60, -0.035], [-0.05, 1.97, 0.035]]),
        ("ring", 0.111, [[0.29, -0.83, -0.065], [0.44, 0.24, -0.12], [0.49, 0.93, -0.125], [0.54, 1.39, -0.08], [0.57, 1.73, -0.03]]),
        ("little", 0.105, [[0.52, -0.91, -0.05], [0.84, -0.02, -0.13], [0.98, 0.51, -0.15], [1.09, 0.81, -0.13], [1.16, 1.07, -0.075]])
    ]
    for (name, radius, joints) in digits {
        let segmentNames = name == "thumb" ? ["metacarpal", "proximal_phalanx", "distal_phalanx"]
            : ["metacarpal", "proximal_phalanx", "middle_phalanx", "distal_phalanx"]
        for (i, segment) in segmentNames.enumerated() {
            let proximal = joints[i], distal = joints[i + 1]
            let trim = simd_normalize(distal - proximal) * 0.020
            longBone("\(name)_\(segment)", proximal + trim, distal - trim, radius * (1 - Float(i) * 0.10),
                     distal: i == segmentNames.count - 1)
        }
    }
    b.oval("radial_thumb_sesamoid", ivory, [-1.05, -0.32, 0.285], [0.051, 0.070, 0.043])
    b.oval("ulnar_thumb_sesamoid", ivory, [-0.96, -0.25, 0.271], [0.041, 0.055, 0.038])
    return b.parts
}

private func buildCrane(_ params: [String: Double]) -> [StagePartMotion] {
    var b = AssemblyBuilder(params)
    let yellow = "paint:#dca536"
    let charcoal = "steel:#565b60"
    let concrete = "ceramic:#a9a69c"
    let mastX: Float = -0.91
    // Paired diagonal arrays are expressed in the brace's local axes.
    func braceRow(_ name: String, _ at: Point, _ width: Float, _ rise: Float, _ count: Int, _ step: Point) {
        let angle = atan2(rise, width)
        let localStep: Point = [cos(angle) * step.x + sin(angle) * step.y,
                                -sin(angle) * step.x + cos(angle) * step.y, step.z]
        b.block(name, yellow, at, [hypot(width, rise) + 0.028, 0.044, 0.043], bevel: 0.006,
                angle: angle * 180 / .pi, copies: StageCopies(n: count, step: localStep.floats))
    }
    b.block("concrete_footing", concrete, [mastX, -1.88, 0], [0.94, 0.21, 0.98], bevel: 0.055)
    b.block("base_frame", charcoal, [mastX, -1.74, 0], [0.61, 0.11, 0.64])
    b.block("mast", yellow, [mastX - 0.20, -0.34, -0.20], [0.075, 2.78, 0.075],
            copies: StageCopies(n: 2, step: [0, 0, 0.40]))
    b.block("mast_chords_right", yellow, [mastX + 0.20, -0.34, -0.20], [0.075, 2.78, 0.075],
            copies: StageCopies(n: 2, step: [0, 0, 0.40]))
    for (side, z) in [("near", Float(0.20)), ("far", -0.20)] {
        b.block("mast_transoms_\(side)", yellow, [mastX, -1.68, z], [0.43, 0.051, 0.045],
                copies: StageCopies(n: 8, step: [0, 0.385, 0]))
        braceRow("mast_diagonals_\(side)", [mastX, -1.4875, z], 0.40, side == "near" ? 0.385 : -0.385,
                 7, [0, 0.385, 0])
    }
    for (side, x) in [("left", mastX - 0.20), ("right", mastX + 0.20)] {
        b.add("box", "mast_side_bracing_\(side)", yellow, at: [Double(x), -1.4875, 0], rot: [0, 90, -44]) {
            $0.size = [0.56, 0.043, 0.043]
            $0.copies = StageCopies(n: 7, step: [-0.267, 0.277, 0])
        }
    }
    b.bar("slewing_ring", charcoal, [mastX, 1.035, 0], [mastX, 1.17, 0], 0.33)
    b.block("machinery_deck", yellow, [mastX - 0.055, 1.21, 0], [0.86, 0.11, 0.65])
    b.block("operators_cab", "paint:#e5b447", [mastX + 0.33, 1.27, 0.25], [0.35, 0.38, 0.34], bevel: 0.050)
    b.block("cab_windscreen", "gloss:#55717f", [mastX + 0.51, 1.33, 0.25], [0.033, 0.24, 0.255])
    b.block("cab_side_window", "gloss:#55717f", [mastX + 0.34, 1.33, 0.423], [0.257, 0.24, 0.025])
    b.block("working_jib", yellow, [0.969, 1.20, -0.158], [3.74, 0.066, 0.067],
            copies: StageCopies(n: 2, step: [0, 0, 0.316]))
    b.block("jib_top_chord", yellow, [0.969, 1.53, 0], [3.74, 0.062, 0.063], bevel: 0.010)
    for (side, z) in [("near", Float(0.158)), ("far", -0.158)] {
        let web = (0...16).map { i -> Point in
            let x = mastX + Float(i) * 0.231
            return i.isMultiple(of: 2) ? [x, 1.21, z] : [x, 1.53, 0]
        }
        b.curve("jib_\(side)_web", yellow, web, 0.022)
    }
    b.block("counterjib", yellow, [-1.81, 1.20, -0.18], [1.78, 0.075, 0.075],
            copies: StageCopies(n: 2, step: [0, 0, 0.36]))
    b.block("counterjib_top_chord", yellow, [-1.81, 1.53, 0], [1.78, 0.065, 0.065])
    b.curve("counterjib_near_web", yellow, [[-2.69, 1.21, 0.18], [-2.35, 1.53, 0], [-2.02, 1.21, 0.18],
        [-1.68, 1.53, 0], [-1.36, 1.21, 0.18], [-0.93, 1.53, 0]], 0.025)
    b.curve("counterjib_far_web", yellow, [[-2.69, 1.21, -0.18], [-2.35, 1.53, 0], [-2.02, 1.21, -0.18],
        [-1.68, 1.53, 0], [-1.36, 1.21, -0.18], [-0.93, 1.53, 0]], 0.025)
    b.block("counterweights", concrete, [-2.42, 0.97, 0], [0.145, 0.49, 0.47], bevel: 0.026,
            copies: StageCopies(n: 3, step: [0.154, 0, 0]))
    b.block("hoist_motor", charcoal, [-1.53, 1.36, 0.15], [0.41, 0.25, 0.18], bevel: 0.05)
    b.bar("tower_head", yellow, [mastX, 1.41, 0], [mastX, 1.95, 0], 0.045)
    b.bar("jib_pendant", charcoal, [mastX, 1.95, 0], [1.37, 1.53, 0], 0.020)
    b.bar("counterjib_pendant", charcoal, [mastX, 1.95, 0], [-2.49, 1.53, 0], 0.020)
    let trolleyX = -0.37 + 2.99 * Float(b.number("trolley_position", 0.7, 0...1))
    b.block("trolley", charcoal, [trolleyX, 1.116, 0], [0.29, 0.14, 0.43], bevel: 0.041)
    b.add("cyl", "hoist_ropes", charcoal, at: [Double(trolleyX) - 0.048, 0.38, 0.038]) {
        $0.r = 0.011; $0.h = 1.34; $0.copies = StageCopies(n: 2, step: [0.096, 0, 0])
    }
    b.block("hook_block", yellow, [trolleyX, -0.34, 0.035], [0.21, 0.17, 0.17], bevel: 0.045)
    b.curve("hook", charcoal, [[trolleyX, -0.40, 0.035], [trolleyX, -0.53, 0.035], [trolleyX - 0.08, -0.61, 0.035],
        [trolleyX - 0.16, -0.58, 0.035], [trolleyX - 0.19, -0.50, 0.035]], 0.031)
    return b.parts
}

private func buildDam(_ params: [String: Double]) -> [StagePartMotion] {
    var b = AssemblyBuilder(params)
    let concrete = "ceramic:#c5b8a3"
    let section = "ceramic:#dcceb8"
    let steel = "steel:#566973"
    let water = "water:#528fa9"
    let ground = "matte:#827a66"
    b.block("bedrock", ground, [0, -1.78, 0], [5.82, 0.31, 3.50], bevel: 0.070)
    b.block("reservoir", "water:#247baf", [-1.87, -0.35, 0], [2.09, 2.55, 3.34], bevel: 0.040)
    b.block("reservoir_surface", "gloss:#64a6ba", [-1.87, 0.92, 0], [2.08, 0.041, 3.32], bevel: 0.012)
    b.block("tailrace", "gloss:#82b8c3", [1.92, -1.53, 0.025], [1.98, 0.23, 3.28], bevel: 0.045)
    let profile: [[Float]] = [[-0.94, -1.63], [0.91, -1.63], [0.47, -0.94], [0.05, -0.12],
                               [-0.28, 0.92], [-0.37, 1.27], [-0.82, 1.27]]
    b.prism("dam_body", concrete, profile, depth: -1.67...0.52)
    b.prism("section_face", section, profile, depth: 0.52...0.55)
    b.block("crest_road", "matte:#777871", [-0.61, 1.28, -0.04], [0.64, 0.10, 3.23], bevel: 0.024)
    for (side, x) in [("upstream", Float(-0.87)), ("downstream", -0.34)] {
        b.bar("crest_rail_\(side)", steel, [x, 1.44, -1.65], [x, 1.44, 1.57], 0.021)
        b.add("cyl", "rail_posts_\(side)", steel, at: [Double(x), 1.39, -1.61]) {
            $0.r = 0.015; $0.h = 0.12; $0.copies = StageCopies(n: 12, step: [0, 0, 0.285])
        }
    }
    b.prism("spillway", "ceramic:#a8adb0", [[-0.43, 1.14], [-0.28, 1.14], [0.05, 0.21], [0.42, -0.55],
           [1.14, -1.24], [1.87, -1.42], [1.38, -1.54], [0.86, -1.49], [0.29, -0.75]], depth: -1.47 ... -0.82)
    b.curve("spillway_flow", water, [[-0.46, 1.09, -1.15], [-0.26, 0.99, -1.15], [0.05, 0.24, -1.15],
        [0.44, -0.50, -1.15], [1.06, -1.13, -1.15], [1.68, -1.32, -1.15]], 0.163)
    b.block("spillway_gate", steel, [-0.51, 1.03, -1.15], [0.092, 0.46, 0.62], bevel: 0.021)
    b.block("intake_headwall", concrete, [-0.79, 0.44, 0.68], [0.27, 0.60, 0.47], bevel: 0.047)
    b.block("intake_trash_rack", steel, [-0.955, 0.43, 0.49], [0.05, 0.49, 0.028],
            copies: StageCopies(n: 7, step: [0, 0, 0.065]))
    b.curve("penstock", "steel:#427d92", [[-0.91, 0.43, 0.74], [-0.54, 0.43, 0.74], [-0.29, 0.27, 0.74],
        [0.02, -0.11, 0.74], [0.32, -0.54, 0.74], [0.64, -0.88, 0.74], [0.88, -0.99, 0.74], [1.22, -0.99, 0.74]], 0.145)
    b.annulus("inlet_flange", steel, [-0.56, 0.42, 0.74], 0.19, 0.13, 0.070, axis: xAxis)
    b.block("powerhouse_floor", concrete, [1.61, -1.51, 0.74], [1.61, 0.18, 1.49])
    b.block("powerhouse_back_wall", concrete, [1.64, -0.46, 0.18], [1.74, 1.85, 0.11])
    b.block("powerhouse_end_wall", concrete, [2.43, -0.47, 0.44], [0.13, 1.88, 0.55])
    b.block("powerhouse_roof", "paint:#7e6559", [1.60, 0.49, 0.36], [1.96, 0.17, 0.55], bevel: 0.044)
    b.block("crane_rail", "brass:#9b784e", [1.55, 0.22, 0.37], [1.54, 0.065, 0.08])
    b.annulus("turbine_scroll_case", "paint:#48777a", [1.31, -1.04, 0.74], 0.44, 0.31, 0.26, cut: 120)
    b.annulus("wicket_gates", "brass", [1.31, -0.96, 0.74], 0.314, 0.281, 0.055, cut: 120)
    b.bar("turbine_runner", "steel:#b8a583", [1.31, -1.13, 0.74], [1.31, -0.92, 0.74], 0.139)
    b.add("box", "runner_blades", "brass", at: [1.31, -0.996, 0.74]) {
        $0.size = [0.109, 0.095, 0.145]; $0.bevel = 0.025
        $0.around = StageAround(n: 11, axis: nil, offset: [0.202, 0, 0], twist: 35)
    }
    b.bar("turbine_shaft", "chrome", [1.31, -0.96, 0.74], [1.31, -0.25, 0.74], 0.071)
    b.add("lathe", "generator", "paint:#486e78", at: [1.31, -0.37, 0.74]) {
        $0.profile = [[0, -0.24], [0.33, -0.24], [0.36, -0.20], [0.36, 0.16], [0.31, 0.21], [0, 0.21]]
    }
    b.add("box", "generator_cooling_ribs", "steel:#6e8a92", at: [1.31, -0.37, 0.74]) {
        $0.size = [0.06, 0.31, 0.039]; $0.bevel = 0.012
        $0.around = StageAround(n: 22, axis: nil, offset: [0.363, 0, 0], twist: nil)
    }
    b.curve("draft_tube", "steel:#4f879a", [[1.31, -1.17, 0.74], [1.31, -1.32, 0.74], [1.48, -1.41, 0.74],
        [1.75, -1.44, 0.74], [2.25, -1.44, 0.74]], 0.139)
    b.annulus("draft_tube_outlet", concrete, [2.22, -1.44, 0.74], 0.18, 0.136, 0.11, axis: xAxis)
    b.block("transformer", "steel:#747875", [2.09, -0.97, 0.86], [0.37, 0.58, 0.40], bevel: 0.042)
    b.add("cyl", "transformer_bushings", "ceramic:#ba9c82", at: [1.98, -0.59, 0.86]) {
        $0.r = 0.039; $0.h = 0.20; $0.copies = StageCopies(n: 3, step: [0.11, 0, 0])
    }
    return b.parts
}
