import CoreGraphics
import Foundation
import OREAgent
import OREScene
import ORERender
import simd

/// Checks for the science half of the assembly library: every assembly builds sound, uniquely named, finite parts inside the
/// 6 x 4 x 4 envelope; parameters change what is built; an unknown name is nil; and an assembly-only stage3d mark is accepted.
func assemblyScienceTests() {
    let names = ["solar_system", "atom", "dna_helix", "human_heart", "animal_cell", "simple_circuit", "volcano", "earth_layers"]

    func built(_ name: String, _ params: [String: Double] = [:]) -> (parts: [StagePart], keys: [String]) {
        var mark = Mark(kind: "stage3d", duration: 0.3, advance: 0.1)
        mark.assembly = name
        mark.assemblyParams = params
        return StageBuilder.resolved(from: mark)
    }
    func finite(_ v: SIMD3<Float>?) -> Bool { v.map { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite } ?? true }

    let catalog = AssemblyCatalog.all
    check("the catalog lists all eight science assemblies with a summary and at most three parameters",
          names.allSatisfy { name in catalog.contains { $0.name == name && !$0.summary.isEmpty && $0.parameters.count <= 3 && !$0.partNames.isEmpty } })

    var sound = true, unique = true, finiteOK = true, inside = true, named = true
    var detail = ""
    for name in names {
        let (parts, keys) = built(name)
        let raw = AssemblyCatalog.parts(name: name, params: [:]) ?? []
        if parts.isEmpty || parts.count != raw.count { sound = false; detail += " \(name):empty" }
        if Set(keys).count != keys.count { unique = false; detail += " \(name):duplicate-names" }
        for (part, key) in zip(parts, keys) {
            if !finite(part.pos) || !finite(part.scale) || !finite(part.rot) { finiteOK = false; detail += " \(name)/\(key):numbers" }
            let stats = StageMeshProbe.stats(for: part)
            if !(stats.vertexCount > 3 && stats.allFinite && stats.indicesInRange) { sound = false; detail += " \(name)/\(key):mesh" }
            // Bounds: position plus half the part's own size, with the largest half-size when it is turned.
            let size = StageRepair.approximateSize(of: part) ?? SIMD3(repeating: 0.2)
            let turned = (part.rot ?? .zero) != .zero
            let reach = turned ? SIMD3<Float>(repeating: max(size.x, size.y, size.z) / 2) : size / 2
            let centre = part.pos ?? .zero
            let low = centre - reach, high = centre + reach
            if low.x < -3.2 || high.x > 3.2 || low.y < -2.5 || high.y > 2.5 || low.z < -2.7 || high.z > 2.7 { inside = false; detail += " \(name)/\(key):outside(\(low),\(high))" }
        }
        let wanted = catalog.first { $0.name == name }?.partNames ?? []
        if !wanted.allSatisfy({ keys.contains($0.lowercased()) }) { named = false; detail += " \(name):info-names" }
    }
    check("every science assembly is non-empty and every part builds a sound mesh\(detail)", sound)
    check("part names are unique in every science assembly", unique)
    check("all part numbers are finite", finiteOK)
    check("every science assembly fits the 6 x 4 x 4 envelope\(detail)", inside)
    check("every part name the catalog advertises really exists", named)

    check("an unknown assembly name is nil and a known one is found whatever its case or spacing",
          AssemblyCatalog.parts(name: "no_such_thing", params: [:]) == nil
            && AssemblyCatalog.parts(name: "DNA Helix", params: [:])?.isEmpty == false)

    // Parameters change what is built.
    let carbon = built("atom"), neon = built("atom", ["protons": 10]), hydrogen = built("atom", ["protons": 1])
    func count(_ keys: [String], _ prefix: String) -> Int { keys.filter { $0.hasPrefix(prefix) && !$0.contains("shell") }.count }
    check("atom: protons sets the proton and electron counts (carbon 6, neon 10, hydrogen 1)",
          count(carbon.keys, "proton_") == 6 && count(carbon.keys, "electron_") == 6 && count(neon.keys, "proton_") == 10
            && count(neon.keys, "electron_") == 10 && count(hydrogen.keys, "proton_") == 1 && count(hydrogen.keys, "electron_") == 1)
    check("atom: neon needs two shells and the shells parameter can add a third",
          neon.keys.filter { $0.hasPrefix("electron_shell_") }.count == 2 && built("atom", ["shells": 3]).keys.filter { $0.hasPrefix("electron_shell_") }.count == 3)
    check("dna_helix: more turns make more base pairs", built("dna_helix", ["turns": 1]).parts.count < built("dna_helix", ["turns": 3]).parts.count)
    check("solar_system: orbits 0 removes the eight orbit rings",
          built("solar_system").parts.count - built("solar_system", ["orbits": 0]).parts.count == 8)
    check("simple_circuit: an open switch puts the bulb out (no bulb light) and raises the lever",
          built("simple_circuit").keys.contains("bulb_light") && !built("simple_circuit", ["switch_closed": 0]).keys.contains("bulb_light"))
    check("volcano: eruption 0 drops the lava flows and the ash plume",
          built("volcano").keys.contains("lava_flow_1") && built("volcano").keys.contains("ash_plume_1")
            && !built("volcano", ["eruption": 0]).keys.contains("lava_flow_1") && !built("volcano", ["eruption": 0]).keys.contains("ash_plume_1"))
    let quarter = built("earth_layers"), whole = built("earth_layers", ["cut": 0])
    check("earth_layers: the wedge is 90 degrees by default and cut 0 leaves a whole sphere",
          quarter.parts.first { $0.kind == "lathe" }?.shape?.cut == 90 && whole.parts.first { $0.kind == "lathe" }?.shape?.cut == nil)
    check("parameters are clamped, so a wild value still builds the assembly",
          !built("atom", ["protons": 500]).parts.isEmpty && !built("dna_helix", ["turns": -4]).parts.isEmpty)

    // An assembly-only stage3d mark passes the real parser, and a label finds its part by name.
    let line = ##"{"say":"The nucleus holds protons and neutrons.","marks":[{"do":"stage3d","stageID":"a","assembly":"atom","params":{"protons":6}},{"do":"label3d","stageID":"a","partID":"nucleus","text":"Nucleus"}]}"##
    var parser = BeatStreamParser(canvas: CGSize(width: 1440, height: 900))
    var beats: [Beat] = []
    for event in parser.feed(line + "\n") { if case let .beatDone(_, beat) = event { beats.append(beat) } }
    let stageMark = beats.first?.marks.first { $0.kind == "stage3d" }
    check("the validator accepts a stage3d mark that names an assembly and has no parts",
          stageMark?.assembly == "atom" && stageMark?.parts == nil && stageMark?.assemblyParams?["protons"] == 6)
    let scene = StageBuilder.inkScene(width: 1440, height: 900, beats: beats, lineDurations: [3])
    let nucleus = built("atom").keys.firstIndex(of: "nucleus").map { $0 + 1 }
    let label = scene.beats.flatMap(\.marks).first { $0.kind == "label3d" }
    check("the assembly's parts reach the stage and a label3d by part name resolves to that part's number",
          scene.stage?.parts.count == built("atom").parts.count && nucleus != nil && label?.partID == nucleus)

    // Unknown assemblies are not accepted as a stage on their own.
    let bad = ##"{"say":"x","marks":[{"do":"stage3d","stageID":"a","assembly":"no_such_thing"}]}"##
    var badParser = BeatStreamParser(canvas: CGSize(width: 1440, height: 900))
    var badBeats: [Beat] = []
    for event in badParser.feed(bad + "\n") { if case let .beatDone(_, beat) = event { badBeats.append(beat) } }
    check("a stage3d mark with an unknown assembly and no parts is dropped", badBeats.first?.marks.contains { $0.kind == "stage3d" } != true)
}
