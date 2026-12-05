import Foundation

// The science half of the assembly library: eight carefully authored real-world models. Every one fits roughly inside a
// 6 x 4 x 4 box centred at the origin (x wide, y up, z toward the viewer), is built from the stage generators with real
// proportions and materials, and gives each meaningful piece a plain real name so a label can attach to it by name.

private struct Builder {
    var parts: [StagePartMotion] = []

    /// Adds one part from flat JSON fields (the same shape a model writes), so every generator option is available.
    mutating func add(_ kind: String, _ name: String, _ fields: [String: Any] = [:]) {
        var object = fields
        object["kind"] = kind
        object["name"] = name
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object),
              let part = try? JSONDecoder().decode(StagePartMotion.self, from: data) else { return }
        parts.append(part)
    }
}

private func v(_ x: Double, _ y: Double, _ z: Double) -> [Double] { [x, y, z] }

private func param(_ p: [String: Double], _ key: String, _ fallback: Double, _ range: ClosedRange<Double>) -> Double {
    guard let value = p[key], value.isFinite else { return fallback }
    return min(max(value, range.lowerBound), range.upperBound)
}

private func rad(_ degrees: Double) -> Double { degrees * .pi / 180 }

/// The point on the unit sphere for index i of n (golden-spiral spacing).
private func spiral(_ i: Int, _ n: Int) -> (x: Double, y: Double, z: Double) {
    let y = 1 - 2 * (Double(i) + 0.5) / Double(max(n, 1))
    let r = (1 - y * y).squareRoot()
    let phi = Double(i) * 2.399963
    return (r * cos(phi), y, r * sin(phi))
}

extension AssemblyCatalog {
    static let scienceEntries: [Entry] = [
        Entry(info: AssemblyInfo(
            name: "solar_system",
            summary: "The Sun and the eight planets in order on thin orbit rings, with Saturn's ring; sizes and distances are toy scale, only the size order of the planets is true.",
            parameters: ["orbits (1 draws the orbit rings, 0 hides them; default 1)"],
            partNames: ["sun", "mercury", "venus", "earth", "mars", "jupiter", "saturn", "saturn_ring", "uranus", "neptune", "orbit_earth"]),
              build: solarSystem),
        Entry(info: AssemblyInfo(
            name: "atom",
            summary: "A Bohr-style atom: a nucleus of protons and neutrons inside tilted electron shell rings with electrons on them.",
            parameters: ["protons (1 to 10, default 6 is carbon)", "shells (1 to 3, at least what the electrons need; default 2)"],
            partNames: ["nucleus", "proton_1", "neutron_1", "electron_shell_1", "electron_1"]),
              build: atom),
        Entry(info: AssemblyInfo(
            name: "dna_helix",
            summary: "A right-handed DNA double helix: two sugar-phosphate backbones joined by base-pair rungs coloured by base (adenine green, thymine red, guanine yellow, cytosine blue).",
            parameters: ["turns (1 to 3 full turns, default 2)"],
            partNames: ["backbone_1", "backbone_2", "adenine_1", "thymine_1", "guanine_2", "cytosine_2"]),
              build: dnaHelix),
        Entry(info: AssemblyInfo(
            name: "human_heart",
            summary: "A human heart with four muscular chambers, four valves in frontal section, and the great vessels.",
            parameters: ["section (0): set to 1 to expose tricuspid_valve, mitral_valve, pulmonary_valve and aortic_valve"],
            partNames: ["right_atrium", "right_ventricle", "left_atrium", "left_ventricle", "aorta", "pulmonary_artery", "superior_vena_cava", "inferior_vena_cava"]),
              build: humanHeart),
        Entry(info: AssemblyInfo(
            name: "animal_cell",
            summary: "An animal cell with a wedge cut out of its membrane: nucleus with nucleolus, mitochondria, rough ER, Golgi apparatus, ribosomes, vacuole, lysosome and centrioles; the cut faces the viewer when the camera orbit is 0.",
            parameters: [],
            partNames: ["cell_membrane", "nucleus", "nucleolus", "mitochondria", "cristae", "rough_er", "golgi_apparatus", "ribosome_1", "vacuole", "lysosome", "centriole_1"]),
              build: animalCell),
        Entry(info: AssemblyInfo(
            name: "simple_circuit",
            summary: "A battery, knife switch, light bulb and resistor joined by insulated wires into one loop on a wooden board; the bulb glows only while the switch is closed.",
            parameters: ["switch_closed (1 closed and the bulb glows, 0 open and it is dark; default 1)"],
            partNames: ["battery", "switch", "switch_lever", "light_bulb", "filament", "resistor", "wire_1", "baseboard"]),
              build: simpleCircuit),
        Entry(info: AssemblyInfo(
            name: "volcano",
            summary: "A cutaway volcano: layers of ash and lava, the central conduit rising from a glowing magma chamber to the crater, with lava flows and an ash plume; the cut faces the viewer when the camera orbit is 0.",
            parameters: ["eruption (1 shows lava flows and the ash plume, 0 a quiet volcano; default 1)",
                         "water_table (1 exposes groundwater and builds from the magma chamber up; default 0)"],
            partNames: ["magma_chamber", "conduit", "crater", "ash_layer_1", "lava_layer_1", "volcanic_rock", "topsoil", "bedrock", "lava_flow_1", "ash_plume_1"]),
              build: volcano),
        Entry(info: AssemblyInfo(
            name: "earth_layers",
            summary: "The Earth cut open by a wedge to show the thin crust, the thick mantle, the liquid outer core and the solid inner core, in true relative depths (crust exaggerated); the cut faces the viewer when the camera orbit is 0.",
            parameters: ["cut (angle of the wedge removed in degrees, 0 to 180; default 90 is a quarter)"],
            partNames: ["crust", "mantle", "outer_core", "inner_core", "oceans", "continent_1"]),
              build: earthLayers)
    ]
}

// MARK: - Solar system

private func solarSystem(_ p: [String: Double]) -> [StagePartMotion] {
    var b = Builder()
    let showOrbits = param(p, "orbits", 1, 0...1) >= 0.5
    b.add("sphere", "sun", ["r": 0.4, "mat": "glow:sun", "seg": 48])
    // name, orbit radius, planet radius, colour, angle on its orbit (degrees). Toy scale: radii are compressed so all eight fit.
    let planets: [(String, Double, Double, String, Double)] = [
        ("mercury", 0.60, 0.06, "#9b948c", 205), ("venus", 0.80, 0.11, "#dcb877", 40),
        ("earth", 1.02, 0.12, "#2f6fb8", 255), ("mars", 1.24, 0.085, "#b9502f", 100),
        ("jupiter", 1.55, 0.27, "#c9976a", 330), ("saturn", 1.86, 0.23, "#e3cd96", 160),
        ("uranus", 2.14, 0.16, "#8fd4da", 290), ("neptune", 2.40, 0.155, "#3d5fd0", 60)
    ]
    for (name, orbit, radius, colour, angle) in planets {
        if showOrbits { b.add("torus", "orbit_\(name)", ["r": orbit, "tube": 0.008, "seg": 96, "mat": "orbit_guide"]) }
        let x = orbit * cos(rad(angle)), z = orbit * sin(rad(angle))
        b.add("sphere", name, ["pos": v(x, 0, z), "r": radius, "mat": "gloss", "color": colour, "seg": 40])
        if name == "earth" {
            b.add("sphere", "moon", ["pos": v(x + 0.22, 0.03, z + 0.07), "r": 0.032, "mat": "matte", "color": "#b9b6b0", "seg": 20])
        }
        if name == "jupiter" {
            for (k, lat) in [(1, 22.0), (2, -20.0)] {
                let ring = radius * cos(rad(lat)) * 0.997
                b.add("torus", "jupiter_band_\(k)", ["pos": v(x, radius * sin(rad(lat)), z), "r": ring, "tube": 0.012, "mat": "matte", "color": "#8a5a3a", "seg": 40])
            }
        }
        if name == "saturn" {
            b.add("tube", "saturn_ring", ["pos": v(x, 0, z), "rot": v(26, 0, 0), "r": 0.5, "inner": 0.32, "h": 0.012, "seg": 72,
                                           "mat": "matte", "color": "#d6c192"])
        }
    }
    return b.parts
}

// MARK: - Atom

private func atom(_ p: [String: Double]) -> [StagePartMotion] {
    var b = Builder()
    let protons = Int(param(p, "protons", 6, 1...10).rounded())
    let neutrons = [0, 2, 4, 5, 6, 6, 7, 8, 10, 10][protons - 1]
    let capacity = [2, 8, 8]
    var needed = 1, left = protons - 2
    while left > 0 && needed < 3 { needed += 1; left -= capacity[needed - 1] }
    let shells = max(Int(param(p, "shells", 2, 1...3).rounded()), needed)

    // Nucleus: protons and neutrons packed in a berry, a faint glass shell so the nucleus itself can be labelled.
    let n = protons + neutrons
    let nucleonR = 0.21
    let spread: Double = n == 1 ? 0 : (n == 2 ? 0.95 : (n <= 4 ? 1.25 : 0.55 + 0.75 * pow(Double(n), 1.0 / 3)))
    let outer = nucleonR * spread
    let inner = n > 8 ? 4 : 0
    var nextProton = 1, nextNeutron = 1
    for i in 0..<n {
        let s = i < inner ? spiral(i, inner) : spiral(i - inner, n - inner)
        let radius = i < inner ? outer * 0.42 : outer
        let isProton = i % 2 == 0 ? nextProton <= protons : nextNeutron > neutrons
        let position = v(s.x * radius, s.y * radius, s.z * radius)
        if isProton {
            b.add("sphere", "proton_\(nextProton)", ["pos": position, "r": nucleonR, "mat": "gloss", "color": "#d8402f", "seg": 24]); nextProton += 1
        } else {
            b.add("sphere", "neutron_\(nextNeutron)", ["pos": position, "r": nucleonR, "mat": "gloss", "color": "#8190a6", "seg": 24]); nextNeutron += 1
        }
    }
    b.add("sphere", "nucleus", ["r": outer + nucleonR + 0.04, "mat": "glass", "color": "#ffd9a8", "seg": 40])

    // Electron shells: thin rings, each tilted and turned about y so the three read as an orbital picture.
    var electron = 1
    var remaining = protons
    for k in 1...shells {
        let radius = 1.1 + 0.62 * Double(k - 1)
        let tilt = 68.0, yaw = Double(k - 1) * 60
        b.add("torus", "electron_shell_\(k)", ["r": radius, "tube": 0.014, "rot": v(tilt, yaw, 0), "seg": 96, "mat": "steel", "color": "#9aa6b8"])
        let count = min(capacity[k - 1], remaining)
        remaining -= count
        for j in 0..<count {
            let t = rad(Double(j) / Double(max(count, 1)) * 360 + Double(k) * 40)
            let (x0, z0) = (radius * cos(t), radius * sin(t))
            // Rx(tilt) then Ry(yaw), the order the stage uses for [tilt, yaw, 0].
            let y1 = -z0 * sin(rad(tilt)), z1 = z0 * cos(rad(tilt))
            let x2 = x0 * cos(rad(yaw)) + z1 * sin(rad(yaw)), z2 = -x0 * sin(rad(yaw)) + z1 * cos(rad(yaw))
            b.add("sphere", "electron_\(electron)", ["pos": v(x2, y1, z2), "r": 0.1, "mat": "glow:sky", "seg": 24])
            electron += 1
        }
    }
    return b.parts
}

// MARK: - DNA

private func dnaHelix(_ p: [String: Double]) -> [StagePartMotion] {
    var b = Builder()
    let turns = param(p, "turns", 2, 1...3)
    let height = min(1.8 * turns, 3.8)
    let radius = 0.55
    let pairsPerTurn = 10.0
    let total = Int((pairsPerTurn * turns).rounded())
    let groove = rad(145)                       // the second strand trails the first, leaving a major and a minor groove
    func point(_ strand: Int, _ t: Double) -> [Double] {   // t in turns from the bottom
        let a = 2 * Double.pi * t + (strand == 2 ? groove : 0)
        return v(radius * cos(a), -height / 2 + height * t / turns, -radius * sin(a))   // right-handed
    }
    for strand in 1...2 {
        let steps = Int(turns * 14)
        let pts = (0...steps).map { point(strand, turns * Double($0) / Double(steps)) }
        b.add("pipe", "backbone_\(strand)", ["points": pts, "r": 0.075, "seg": 14, "mat": "gloss", "color": strand == 1 ? "#b8b2d8" : "#8f88c0"])
    }
    let sequence: [(String, String)] = [("adenine", "thymine"), ("guanine", "cytosine"), ("thymine", "adenine"), ("cytosine", "guanine"),
                                         ("guanine", "cytosine"), ("adenine", "thymine"), ("cytosine", "guanine"), ("thymine", "adenine")]
    let colour: [String: String] = ["adenine": "#4caf50", "thymine": "#e5533d", "guanine": "#f2c230", "cytosine": "#3f8fd6"]
    for i in 0..<total {
        let t = (Double(i) + 0.5) * turns / Double(total)
        let a = point(1, t), c = point(2, t)
        let mid = zip(a, c).map { ($0 + $1) / 2 }
        let pair = sequence[i % sequence.count]
        b.add("cyl", "\(pair.0)_\(i + 1)", ["from": a, "to": mid, "r": 0.05, "seg": 14, "mat": "gloss", "color": colour[pair.0] ?? "#888888"])
        b.add("cyl", "\(pair.1)_\(i + 1)", ["from": mid, "to": c, "r": 0.05, "seg": 14, "mat": "gloss", "color": colour[pair.1] ?? "#888888"])
    }
    return b.parts
}

// MARK: - Shared shapes

/// A half-plane outline (radius, y) of a spherical shell between radii `inner` and `outer`, closed, for a lathe. inner 0 is a solid ball.
private func shell(_ inner: Double, _ outer: Double, steps: Int = 36) -> [[Double]] {
    var pts: [[Double]] = (0...steps).map { i in
        let t = Double.pi * Double(i) / Double(steps)
        return [outer * sin(t), outer * cos(t)]
    }
    if inner > 0 {
        pts += (0...steps).map { i in
            let t = Double.pi * Double(steps - i) / Double(steps)
            return [inner * sin(t), inner * cos(t)]
        }
    }
    pts.append(pts[0])
    return pts
}

// MARK: - Heart

private func humanHeart(_ p: [String: Double]) -> [StagePartMotion] {
    var b = Builder()
    let section = param(p, "section", 0, 0...1) >= 0.5
    let muscle = "#aa3f4b", darkMuscle = "#893644", aorticRed = "#bd5558", vein = "#655777"
    // Anterior view: the patient’s right is on the left, the left ventricle forms the apex.
    let atrium = shell(0.78, 1, steps: 24)
    let ventricle: [[Double]] = [[0, -1], [0.22, -0.96], [0.43, -0.83], [0.68, -0.58], [0.84, -0.28],
        [0.97, 0.08], [1, 0.39], [0.93, 0.68], [0.72, 0.9], [0.39, 0.99], [0, 1]]
    func chamber(_ name: String, at: [Double], size: [Double], tilt: Double, colour: String,
                 outline: [[Double]], thickness: Double) {
        // The inside profile follows the outside with a thicker left ventricular wall.
        var profile = outline + outline.reversed().map { [$0[0] * thickness, $0[1] * 0.88] }
        profile += [outline[0]]
        var fields: [String: Any] = ["pos": at, "stretch": size, "rot": v(0, 0, tilt),
                                     "profile": profile, "seg": 64, "mat": "gloss", "color": colour]
        if section { fields["cut"] = 180; fields["cutAt"] = 90 }
        b.add("lathe", name, fields)
    }
    chamber("right_atrium", at: v(-0.68, 0.26, -0.02), size: v(0.57, 0.69, 0.56), tilt: -14,
            colour: darkMuscle, outline: Array(atrium.prefix(25)), thickness: 0.83)
    chamber("left_atrium", at: v(0.46, 0.43, -0.36), size: v(0.62, 0.51, 0.49), tilt: 17,
            colour: darkMuscle, outline: Array(atrium.prefix(25)), thickness: 0.82)
    chamber("right_ventricle", at: v(-0.24, -0.55, 0.29), size: v(0.73, 0.84, 0.5), tilt: 28,
            colour: "#a44453", outline: ventricle, thickness: 0.82)
    chamber("left_ventricle", at: v(0.41, -0.64, -0.08), size: v(0.82, 1.22, 0.72), tilt: 31,
            colour: muscle, outline: ventricle, thickness: 0.68)
    func vessel(_ name: String, _ colour: String, _ radius: Double, _ points: [[Double]]) {
        b.add("pipe", name, ["points": points, "r": radius, "seg": 32, "mat": "gloss", "color": colour])
    }
    vessel("aorta", aorticRed, 0.24, [section ? v(0.08, 0.38, -0.15) : v(0.17, -0.13, -0.2), v(0.06, 0.65, -0.20), v(0.19, 1.28, -0.27),
                                     v(0.64, 1.55, -0.44), v(1.01, 1.26, -0.66), v(1.06, 0.49, -0.78), v(1.02, -0.3, -0.83)])
    for (i, x) in [0.28, 0.57, 0.84].enumerated() {
        vessel(["brachiocephalic_trunk", "left_carotid_artery", "left_subclavian_artery"][i], aorticRed,
               i == 0 ? 0.13 : 0.095, [v(x, 1.36, -0.42), v(x - 0.04, 1.61, -0.44), v(x - 0.13, 1.84, -0.42)])
    }
    vessel("pulmonary_artery", "#a66c89", 0.21, [v(-0.36, section ? 0.35 : -0.05, 0.42), v(-0.39, 0.63, 0.40),
                                                v(-0.26, 0.98, 0.26), v(0.01, 1.16, -0.05), v(0.22, 1.14, -0.21)])
    vessel("left_pulmonary_artery", "#a66c89", 0.176, [v(0.13, 1.15, -0.15), v(0.43, 1.09, -0.35), v(0.98, 0.93, -0.55)])
    vessel("right_pulmonary_artery", "#a66c89", 0.155, [v(-0.04, 1.1, -0.09), v(-0.44, 1.07, -0.38), v(-1.31, 0.96, -0.48)])
    vessel("superior_vena_cava", vein, 0.22, [v(-0.74, 0.32, -0.16), v(-0.91, 0.89, -0.17), v(-0.91, 1.71, -0.16)])
    vessel("inferior_vena_cava", vein, 0.195, [v(-0.76, -0.07, -0.16), v(-0.94, -0.56, -0.19), v(-1.04, -1.02, -0.23)])
    for i in 0..<2 {
        let y = 0.36 + Double(i) * 0.23
        vessel("pulmonary_vein_\(i + 1)", "#a66272", 0.115, [v(0.52, y, -0.5), v(1.0, y + 0.05, -0.52), v(1.43, y + 0.13, -0.47)])
    }
    if section {
        b.add("sphere", "interventricular_septum", ["pos": v(0.25, -0.53, -0.26), "r": 1, "stretch": v(0.14, 0.88, 0.32),
                                                    "rot": v(0, 0, 27), "mat": "gloss", "color": "#d28587"])
        for (name, x, y, z, radius, leaflets) in [
            ("tricuspid_valve", -0.56, -0.24, 0.14, 0.26, 3), ("mitral_valve", 0.57, 0.04, -0.02, 0.23, 2),
            ("pulmonary_valve", -0.36, 0.35, 0.41, 0.18, 3), ("aortic_valve", 0.08, 0.38, -0.06, 0.19, 3)
        ] {
            let tilt = 26.0
            b.add("torus", name, ["pos": v(x, y, z), "rot": v(tilt, 0, 0), "r": radius, "tube": 0.034,
                                  "mat": "gloss", "color": "#f0bdb0"])
            b.add("sphere", "\(name)_leaflets", ["pos": v(x, y - 0.04, z), "rot": v(tilt, 0, 0), "r": radius * 0.52,
                "stretch": v(0.48, 0.34, 0.9), "around": ["n": leaflets, "axis": "y", "offset": v(0, 0, radius * 0.51)],
                "mat": "gloss", "color": "#e6a599"])
        }
        for (i, start) in [-0.63, -0.42, 0.49, 0.68].enumerated() {
            let top = i < 2 ? -0.25 : 0.02
            vessel("chorda_tendinea_\(i + 1)", "#edad94", 0.012, [v(start, top, 0.16), v(start + 0.09, top - 0.24, 0.12),
                                                                                v(start + 0.18, top - 0.58, -0.03)])
        }
    } else {
        vessel("coronary_artery", "#e7917e", 0.027, [v(0.01, 0.62, 0.29), v(-0.19, 0.29, 0.57),
                                                     v(0.02, -0.15, 0.68), v(0.29, -0.58, 0.58), v(0.55, -1.1, 0.35)])
        vessel("diagonal_coronary_branch", "#e7917e", 0.019, [v(0.02, -0.15, 0.68), v(0.41, -0.22, 0.63), v(0.77, -0.43, 0.49)])
        vessel("right_coronary_artery", "#df967f", 0.02, [v(-0.18, 0.25, 0.56), v(-0.62, 0.08, 0.55), v(-0.84, -0.22, 0.44)])
    }
    return b.parts
}

// MARK: - Animal cell

private func animalCell(_ p: [String: Double]) -> [StagePartMotion] {
    var b = Builder()
    let wedge: [String: Any] = ["cut": 130, "cutAt": 57]
    func add(_ kind: String, _ name: String, _ fields: [String: Any]) { b.add(kind, name, fields.merging(wedge) { a, _ in a }) }
    add("sphere", "cell_membrane", ["r": 1.0, "stretch": v(2.15, 1.7, 1.8), "seg": 72, "mat": "glass", "color": "#f3b0bd"])
    let nucleus = v(-0.55, 0.2, -0.25)
    add("lathe", "nucleus", ["pos": nucleus, "profile": shell(0.62, 0.72), "seg": 48, "mat": "gloss", "color": "#8c70c8"])
    b.add("sphere", "nucleolus", ["pos": nucleus, "r": 0.25, "mat": "gloss", "color": "#4b2f7f", "seg": 32])
    add("tube", "rough_er", ["pos": v(-0.55, 0.0, -0.25), "r": 1.1, "inner": 0.94, "h": 0.12, "copies": ["n": 3, "step": v(0, 0.2, 0)], "seg": 64, "mat": "gloss", "color": "#3aa59e"])
    for (i, angle) in [200.0, 225, 250, 275, 300].enumerated() {
        let y = [0.02, 0.22, 0.42, 0.12, 0.32][i]
        b.add("sphere", "ribosome_\(i + 1)", ["pos": v(-0.55 + 1.12 * cos(rad(angle)), y, -0.25 + 1.12 * sin(rad(angle))), "r": 0.05, "mat": "gloss", "color": "#2d3a8c", "seg": 14])
    }
    for (i, at) in [v(0.3, -0.2, 0.6), v(0.55, 0.35, 0.45), v(0.2, 0.7, 0.2)].enumerated() {
        b.add("sphere", "ribosome_\(i + 6)", ["pos": at, "r": 0.04, "mat": "gloss", "color": "#2d3a8c", "seg": 14])
    }
    let mito: [(String, [Double], Double)] = [("mitochondria", v(0.85, 0.55, 0.3), 70), ("mitochondria_2", v(0.15, -0.9, 0.45), -25), ("mitochondria_3", v(-1.4, -0.85, 0.1), 100)]
    for (name, at, tilt) in mito {
        // A cut outer membrane and invaginations of the inner membrane on its exposed face.
        b.add("lathe", name, ["pos": at, "rot": v(0, 0, tilt), "profile": shell(0.81, 1, steps: 24),
            "stretch": v(0.20, 0.42, 0.19), "cut": 180, "cutAt": 90, "mat": "gloss", "color": "#cc6339", "seg": 32])
        let folds: [[Double]] = (0...24).map { j in
            let t = Double(j) / 24
            let x = 0.14 * sin(12 * .pi * t) * sin(.pi * t)
            let y = 0.67 * (t - 0.5)
            return v(at[0] + x * cos(rad(tilt)) - y * sin(rad(tilt)),
                     at[1] + x * sin(rad(tilt)) + y * cos(rad(tilt)), at[2] - 0.015)
        }
        b.add("pipe", name == "mitochondria" ? "cristae" : "\(name)_cristae",
              ["points": folds, "r": 0.021, "seg": 10, "mat": "gloss", "color": "#f2a65f"])

    }
    b.add("tube", "golgi_apparatus", ["pos": v(1.0, -0.4, -0.1), "r": 0.6, "inner": 0.5, "h": 0.08, "copies": ["n": 5, "step": v(0, 0.13, 0)],
                                     "cut": 220, "cutAt": 237, "seg": 48, "mat": "gloss", "color": "#e7b34a"])
    for (i, at) in [v(1.5, -0.15, 0.4), v(1.4, -0.4, 0.58), v(0.62, -0.25, 0.5)].enumerated() {
        b.add("sphere", "vesicle_\(i + 1)", ["pos": at, "r": 0.07, "mat": "gloss", "color": "#f0cd7a", "seg": 20])
    }
    b.add("sphere", "vacuole", ["pos": v(1.3, 0.85, -0.3), "r": 0.34, "mat": "gloss", "color": "#7fc3e6", "seg": 32])
    b.add("sphere", "lysosome", ["pos": v(0.5, -1.0, -0.25), "r": 0.13, "mat": "gloss", "color": "#6fae46", "seg": 24])
    b.add("cyl", "centriole_1", ["pos": v(-1.5, -0.5, 0.5), "rot": v(0, 0, 90), "r": 0.05, "h": 0.26, "mat": "gloss", "color": "#c9b03a", "seg": 16])
    b.add("cyl", "centriole_2", ["pos": v(-1.5, -0.38, 0.62), "r": 0.05, "h": 0.26, "mat": "gloss", "color": "#c9b03a", "seg": 16])
    return b.parts
}

// MARK: - Simple circuit

private func simpleCircuit(_ p: [String: Double]) -> [StagePartMotion] {
    var b = Builder()
    let closed = param(p, "switch_closed", 1, 0...1) >= 0.5
    b.add("box", "baseboard", ["pos": v(0, -0.07, 0), "size": v(5.4, 0.14, 3.4), "bevel": 0.03, "mat": "wood"])
    // Battery lying along z: + end toward the viewer.
    b.add("cyl", "battery", ["pos": v(-2.1, 0.27, 0), "axis": "z", "r": 0.27, "h": 1.15, "bevel": 0.03, "mat": "gloss", "color": "#23262b"])
    b.add("tube", "battery_band", ["pos": v(-2.1, 0.27, 0.3), "axis": "z", "r": 0.278, "inner": 0.25, "h": 0.2, "mat": "brass", "color": "#c9742f"])
    b.add("cyl", "battery_positive", ["pos": v(-2.1, 0.27, 0.62), "axis": "z", "r": 0.1, "h": 0.1, "bevel": 0.02, "mat": "brass"])
    b.add("cyl", "battery_negative", ["pos": v(-2.1, 0.27, -0.585), "axis": "z", "r": 0.25, "h": 0.03, "mat": "steel"])
    // Knife switch on the front edge.
    b.add("box", "switch", ["pos": v(0, 0.06, 1.1), "size": v(1.4, 0.12, 0.5), "bevel": 0.03, "mat": "gloss", "color": "#2c2e33"])
    for (i, x) in [-0.55, 0.55].enumerated() {
        b.add("cyl", "switch_terminal_\(i + 1)", ["pos": v(x, 0.21, 1.1), "r": 0.075, "h": 0.2, "bevel": 0.015, "mat": "brass"])
    }
    let knob = closed ? v(0.5, 0.36, 1.1) : v(0.15, 0.95, 1.1)
    b.add("cyl", "switch_lever", ["from": v(-0.55, 0.36, 1.1), "to": knob, "r": 0.035, "mat": "brass"])
    b.add("sphere", "switch_handle", ["pos": knob, "r": 0.1, "mat": "gloss", "color": "#b33a2e", "seg": 24])
    // Resistor along the back edge: ceramic body, colour bands (brown black red gold = 1 kilo-ohm), steel leads.
    b.add("capsule", "resistor", ["pos": v(0, 0.3, -1.1), "axis": "x", "r": 0.17, "h": 0.8, "mat": "ceramic", "color": "#d9b98a", "seg": 32])
    for (i, band) in [(-0.32, "#6d4a2f"), (-0.2, "#202124"), (-0.08, "#b32a22"), (0.3, "#d2a64c")].enumerated() {
        b.add("tube", "resistor_band_\(i + 1)", ["pos": v(band.0, 0.3, -1.1), "axis": "x", "r": 0.178, "inner": 0.14, "h": 0.05, "mat": "gloss", "color": band.1])
    }
    b.add("cyl", "resistor_lead_1", ["from": v(-0.95, 0.3, -1.1), "to": v(-0.5, 0.3, -1.1), "r": 0.03, "mat": "steel"])
    b.add("cyl", "resistor_lead_2", ["from": v(0.5, 0.3, -1.1), "to": v(0.95, 0.3, -1.1), "r": 0.03, "mat": "steel"])
    // Light bulb on the right.
    b.add("cyl", "bulb_socket", ["pos": v(2.1, 0.2, 0), "r": 0.34, "h": 0.4, "bevel": 0.03, "mat": "gloss", "color": "#2c2e33"])
    b.add("cyl", "bulb_base", ["pos": v(2.1, 0.5, 0), "r": 0.25, "h": 0.22, "bevel": 0.02, "mat": "brass"])
    b.add("lathe", "light_bulb", ["pos": v(2.1, 0.61, 0), "thick": 0.02, "seg": 48, "mat": "glass", "color": closed ? "#ffe9a0" : "#d6eaf0",
                                  "profile": [[0.22, 0.0], [0.26, 0.1], [0.34, 0.27], [0.41, 0.52], [0.43, 0.74], [0.39, 0.96], [0.28, 1.14], [0.14, 1.24], [0.0, 1.27]]])
    b.add("spring", "filament", ["pos": v(2.1, 1.05, 0), "r": 0.045, "wire": 0.014, "coils": 9, "h": 0.22, "mat": closed ? "glow:yellow" : "steel"])
    b.add("cyl", "filament_support_1", ["from": v(2.1 - 0.06, 0.75, 0), "to": v(2.1 - 0.045, 0.96, 0), "r": 0.012, "mat": "steel"])
    b.add("cyl", "filament_support_2", ["from": v(2.1 + 0.06, 0.75, 0), "to": v(2.1 + 0.045, 0.96, 0), "r": 0.012, "mat": "steel"])
    if closed {
        for (name, radius) in [("bulb_light", 0.135), ("bulb_halo_middle", 0.25), ("bulb_halo_outer", 0.43)] {
            b.add("sphere", name, ["pos": v(2.1, 1.1, 0), "r": radius, "mat": name, "seg": 36])
        }
    }
    // Insulated wires: red from the + terminal through the switch to the bulb, black back through the resistor to the - terminal.
    b.add("pipe", "wire_1", ["points": [v(-2.1, 0.27, 0.7), v(-2.1, 0.09, 1.1), v(-1.3, 0.09, 1.1), v(-0.55, 0.3, 1.1)], "r": 0.045, "seg": 12, "mat": "gloss", "color": "#c2302a"])
    b.add("pipe", "wire_2", ["points": [v(0.55, 0.3, 1.1), v(1.3, 0.09, 1.1), v(2.1, 0.09, 1.1), v(2.1, 0.2, 0.38)], "r": 0.045, "seg": 12, "mat": "gloss", "color": "#c2302a"])
    b.add("pipe", "wire_3", ["points": [v(2.1, 0.2, -0.38), v(2.1, 0.09, -1.1), v(1.4, 0.09, -1.1), v(0.95, 0.3, -1.1)], "r": 0.045, "seg": 12, "mat": "gloss", "color": "#25272b"])
    b.add("pipe", "wire_4", ["points": [v(-0.95, 0.3, -1.1), v(-1.4, 0.09, -1.1), v(-2.1, 0.09, -1.1), v(-2.1, 0.27, -0.6)], "r": 0.045, "seg": 12, "mat": "gloss", "color": "#25272b"])
    return b.parts
}

// MARK: - Volcano

private func volcano(_ p: [String: Double]) -> [StagePartMotion] {
    var b = Builder()
    let eruption = param(p, "eruption", 1, 0...1) >= 0.5
    let waterTable = param(p, "water_table", 0, 0...1) >= 0.5
    let R = 2.1, G = 2.5, baseY = -0.6, lipR = 0.5, lipY = 1.4, cr = 0.17, floorY = 1.16
    let wedge: [String: Any] = ["cut": 120, "cutAt": 57, "seg": 72]
    func add(_ kind: String, _ name: String, _ fields: [String: Any]) { b.add(kind, name, fields.merging(wedge) { a, _ in a }) }
    func surface(_ r: Double) -> Double {
        if r >= lipR { let s = (R - r) / (R - lipR); return baseY + (lipY - baseY) * pow(s, 1.55) }
        let t = min(max((lipR - r) / (lipR - cr), 0), 1)
        return lipY - (lipY - floorY) * t
    }
    let radii: [Double] = (0...18).map { R - (R - lipR) * Double($0) / 18 } + [0.38, cr]
    // Strata from the surface down: ash, lava, ash, lava, then the rock core. Each is a closed annulus around the conduit.
    let layers: [(String, Double, Double, String)] = [("ash_layer_1", 0, 0.09, "#7a736c"), ("lava_layer_1", 0.09, 0.30, "#6a3a2e"),
                                                       ("ash_layer_2", 0.30, 0.40, "#7a736c"), ("lava_layer_2", 0.40, 0.62, "#6a3a2e"),
                                                       ("volcanic_rock", 0.62, 99, "#8c8378")]
    for (name, d1, d2, colour) in layers {
        let used = radii.filter { surface($0) - d1 > baseY + 0.004 }
        guard used.count >= 2 else { continue }
        let top = used.map { [$0, surface($0) - d1] }
        let bottom = used.reversed().map { [$0, max(surface($0) - d2, baseY)] }
        let profile = top + bottom + [top[0]]
        add("lathe", name, ["profile": profile, "mat": "matte", "color": colour])
    }
    add("lathe", "topsoil", ["profile": [[cr, baseY], [G, baseY], [G, baseY - 0.14], [cr, baseY - 0.14], [cr, baseY]], "mat": "matte", "color": "#58823f"])
    // Bedrock with a cavity shaped like the magma chamber, opening up into the conduit.
    let a = 1.0, bb = 0.42, cy = -1.25
    let phiTop = Double.pi - asin(cr / a)
    var bedrock: [[Double]] = [[cr, baseY - 0.14], [G, baseY - 0.14], [G, -1.9], [0, -1.9], [0, cy - bb]]
    for i in 1...24 { let phi = phiTop * Double(i) / 24; bedrock.append([a * sin(phi), cy - bb * cos(phi)]) }
    bedrock.append([cr, baseY - 0.14]);
    if waterTable {
        // Slice the closed bedrock profile horizontally, preserving the opening around the chamber.
        func clipped(_ profile: [[Double]], at height: Double, keepingAbove: Bool) -> [[Double]] {
            guard let last = profile.last else { return [] }
            var prior = last
            var result: [[Double]] = []
            for point in profile {
                let inside = keepingAbove ? point[1] >= height : point[1] <= height
                let priorInside = keepingAbove ? prior[1] >= height : prior[1] <= height
                if inside != priorInside {
                    let u = (height - prior[1]) / (point[1] - prior[1])
                    result.append([prior[0] + (point[0] - prior[0]) * u, height])
                }
                if inside { result.append(point) }
                prior = point
            }
            return result
        }
        let profile = Array(bedrock.dropLast())
        let lower = -1.13, upper = -0.91
        let strata = [
            ("bedrock", clipped(profile, at: lower, keepingAbove: false), "matte", "#8a6e50"),
            ("water_table", clipped(clipped(profile, at: lower, keepingAbove: true), at: upper, keepingAbove: false), "bulb_light", "#0e88df"),
            ("upper_bedrock", clipped(profile, at: upper, keepingAbove: true), "matte", "#8a6e50")
        ]
        for (name, slice, material, color) in strata {
            if let first = slice.first {
                add("lathe", name, ["profile": slice + [first], "mat": material, "color": color])
            }
        }
    } else {
        add("lathe", "bedrock", ["profile": bedrock, "mat": "matte", "color": "#8a6e50"])
    }
    add("sphere", "magma_chamber", ["pos": v(0, cy, 0), "r": 1.0, "stretch": v(0.985 * a, 0.985 * bb, 0.985 * a), "mat": "glow:orange"])
    if waterTable, let chamber = b.parts.popLast() {
        b.parts.insert(chamber, at: 0)
    }
    add("cyl", "conduit", ["pos": v(0, 0.175, 0), "r": cr * 0.985, "h": 2.03, "mat": "glow:orange"])
    add("tube", "crater", ["pos": v(0, lipY - 0.02, 0), "r": 0.58, "inner": 0.46, "h": 0.05, "mat": "matte", "color": "#4a4540"])
    if eruption {
        for (i, angle) in [145.0, 325].enumerated() {
            let pts = [0.6, 0.85, 1.1, 1.35, 1.6, 1.8].map { r in v(r * cos(rad(angle)), surface(r) + 0.04, r * sin(rad(angle))) }
            b.add("pipe", "lava_flow_\(i + 1)", ["points": pts, "r": 0.055, "seg": 10, "mat": "glow:orange"])
        }
        for (i, plume) in [(0.0, 1.5, 0.0, 0.17), (0.1, 1.72, 0.04, 0.24), (-0.14, 1.9, -0.03, 0.26), (0.2, 2.0, 0.08, 0.28), (-0.02, 2.2, 0.0, 0.3), (-0.3, 2.28, 0.1, 0.2)].enumerated() {
            b.add("sphere", "ash_plume_\(i + 1)", ["pos": v(plume.0, plume.1, plume.2), "r": plume.3, "mat": "soft", "color": "#8a8580", "seg": 28])
        }
    }
    return b.parts
}

// MARK: - Earth layers

private func earthLayers(_ p: [String: Double]) -> [StagePartMotion] {
    var b = Builder()
    let cut = param(p, "cut", 90, 0...180)
    var wedge: [String: Any] = ["seg": 72]
    if cut > 0 { wedge["cut"] = cut; wedge["cutAt"] = 57 }
    func add(_ name: String, _ inner: Double, _ outer: Double, _ colour: String) {
        b.add("lathe", name, wedge.merging(["profile": shell(inner, outer), "mat": "gloss", "color": colour]) { a, _ in a })
    }
    // True depths: crust is under 1 % of the radius (drawn thicker so it can be seen), the mantle ends at 55 % of the radius,
    // the liquid outer core at 19 %.
    add("oceans", 2.0, 2.035, "#3d78c2")
    add("crust", 1.93, 2.0, "#6b4f3a")
    add("mantle", 1.09, 1.93, "#c9532a")
    add("outer_core", 0.4, 1.09, "#f2a62e")
    add("inner_core", 0.0, 0.4, "#fbe39a")
    // Continents: thin green lenses on the ocean, all on the half that a wedge of up to 180 degrees never removes.
    let lens: [[Double]] = [[0, 0.07], [0.25, 0.065], [0.45, 0.03], [0.5, -0.02], [0.5, -0.1], [0, -0.1], [0, 0.07]]
    let sites: [(Double, Double, Double)] = [(205, 25, 0.9), (245, -22, 0.75), (285, 35, 1.0), (318, -8, 0.7)]
    for (i, site) in sites.enumerated() {
        let t = rad(site.0), lat = rad(site.1)
        let n = [cos(lat) * cos(t), sin(lat), cos(lat) * sin(t)]
        let profile = lens.map { [$0[0] * site.2, $0[1]] }
        b.add("lathe", "continent_\(i + 1)", ["pos": n.map { $0 * 2.0 }, "axis": n, "profile": profile, "seg": 32, "mat": "matte", "color": "#5f8f4a"])
    }
    return b.parts
}
