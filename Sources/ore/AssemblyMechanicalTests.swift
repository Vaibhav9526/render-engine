import Foundation
import CoreGraphics
import OREScene
import OREAgent
import ORERender
import simd

/// Checks for the assembly catalogue (mechanical half) and its plumbing: name lookup, parameters, the `assembly` mark through the
/// parser and the stage builder, and the 6 x 4 x 4 envelope of every built model.
func assemblyMechanicalTests() {
    let mechanical = ["turbofan", "piston_engine", "gear_train", "lever", "pulley", "wind_turbine", "electric_motor", "hydraulic_jack"]

    func rotation(_ deg: SIMD3<Float>) -> simd_quatf {
        let r = deg * (.pi / 180)
        return simd_quatf(angle: r.y, axis: SIMD3(0, 1, 0)) * simd_quatf(angle: r.x, axis: SIMD3(1, 0, 0)) * simd_quatf(angle: r.z, axis: SIMD3(0, 0, 1))
    }
    /// World bounds of a built part: its mesh box (times the stage's uniform scale), turned and moved.
    func bounds(of part: StagePart) -> (low: SIMD3<Float>, high: SIMD3<Float>) {
        let s = StageMeshProbe.stats(for: part)
        let q = rotation(part.rot ?? .zero)
        var lo = SIMD3<Float>(repeating: .infinity), hi = -lo
        for x in [s.low.x, s.high.x] { for y in [s.low.y, s.high.y] { for z in [s.low.z, s.high.z] {
            let p = q.act(SIMD3(x, y, z) * s.uniform) + (part.pos ?? .zero)
            lo = simd_min(lo, p); hi = simd_max(hi, p)
        } } }
        return (lo, hi)
    }
    func mark(_ assembly: String, _ params: [String: Double] = [:], extra: [StagePartMotion]? = nil) -> Mark {
        var m = Mark(kind: "stage3d", duration: 0.35, advance: 0.12)
        m.stageID = "s1"
        m.assembly = assembly
        m.assemblyParams = params
        m.parts = extra
        return m
    }
    func vertices(_ assembly: String, _ params: [String: Double], named: String) -> Int {
        let (parts, keys) = StageBuilder.resolved(from: mark(assembly, params))
        guard let i = keys.firstIndex(of: named) else { return -1 }
        return StageMeshProbe.stats(for: parts[i]).vertexCount
    }
    func partPos(_ assembly: String, _ params: [String: Double], named: String) -> SIMD3<Float>? {
        let (parts, keys) = StageBuilder.resolved(from: mark(assembly, params))
        return keys.firstIndex(of: named).flatMap { parts[$0].pos }
    }

    // Catalogue.
    let names = AssemblyCatalog.all.map(\.name)
    check("the catalogue lists the eight mechanical assemblies", mechanical.allSatisfy(names.contains))
    check("every entry has a one-sentence summary, at most four parameters and part names",
          AssemblyCatalog.all.allSatisfy { !$0.summary.isEmpty && $0.parameters.count <= 4 && !$0.partNames.isEmpty && $0.summary.hasSuffix(".") })
    check("an unknown assembly name gives nil", AssemblyCatalog.parts(name: "teapot", params: [:]) == nil)
    check("names ignore case, spaces and hyphens", AssemblyCatalog.parts(name: "Wind Turbine", params: [:]) != nil && AssemblyCatalog.parts(name: "PISTON-ENGINE", params: [:]) != nil)

    for name in mechanical {
        let info = AssemblyCatalog.all.first { $0.name == name }
        guard let motions = AssemblyCatalog.parts(name: name, params: [:]), let info else { check("\(name) builds", false); continue }
        let keys = motions.compactMap { $0.name?.lowercased() }
        check("\(name): parts exist and every one has a unique name", !motions.isEmpty && keys.count == motions.count && Set(keys).count == keys.count)
        check("\(name): every listed part name finds a part", info.partNames.allSatisfy { n in keys.contains(n) || keys.contains { $0.hasPrefix(n) } })
        check("\(name): every number is finite", motions.allSatisfy { m in
            ((m.pos ?? []) + (m.rot ?? []) + (m.scale ?? [])).allSatisfy(\.isFinite)
                && ((m.shape?.size ?? []) + (m.shape?.from ?? []) + (m.shape?.to ?? []) + [m.shape?.r ?? 0, m.shape?.h ?? 0, m.shape?.top ?? 0, m.shape?.inner ?? 0, m.shape?.tube ?? 0, m.shape?.w ?? 0]).allSatisfy(\.isFinite)
                && ((m.shape?.profile ?? []).flatMap { $0 } + (m.shape?.points ?? []).flatMap { $0 }).allSatisfy(\.isFinite)
        })
        // Envelope: the whole assembly fits a 6 x 4 x 4 box, and every mesh is sound.
        let (parts, _) = StageBuilder.resolved(from: mark(name))
        var lo = SIMD3<Float>(repeating: .infinity), hi = -lo
        var sound = true
        for part in parts {
            let b = bounds(of: part)
            lo = simd_min(lo, b.low); hi = simd_max(hi, b.high)
            let s = StageMeshProbe.stats(for: part)
            if !(s.allFinite && s.indicesInRange && s.vertexCount > 8) { sound = false }
        }
        let size = hi - lo
        check("\(name): meshes are finite and non-empty", sound)
        check("\(name): fits the 6 x 4 x 4 envelope (\(String(format: "%.2f x %.2f x %.2f", size.x, size.y, size.z)))",
              size.x <= 6.05 && size.y <= 4.05 && size.z <= 4.05 && size.x > 1 && size.y > 1)
        check("\(name): centred near the origin", abs((lo.x + hi.x) / 2) < 0.8 && abs((lo.y + hi.y) / 2) < 0.8 && abs((lo.z + hi.z) / 2) < 0.8)
    }

    // Parameters change the model, wild values are clamped, and unknown ones are ignored.
    check("turbofan: more blades means more fan geometry", vertices("turbofan", ["blades": 30], named: "fan") > vertices("turbofan", ["blades": 10], named: "fan"))
    check("turbofan: stages sets the compressor length", vertices("turbofan", ["stages": 9], named: "compressor") > vertices("turbofan", ["stages": 3], named: "compressor"))
    check("wind_turbine: blades sets the blade count", vertices("wind_turbine", ["blades": 5], named: "blade") > vertices("wind_turbine", ["blades": 2], named: "blade"))
    check("electric_motor: rotor_slots sets the winding count", vertices("electric_motor", ["rotor_slots": 12], named: "rotor_windings") > vertices("electric_motor", ["rotor_slots": 4], named: "rotor_windings"))
    check("gear_train: teeth sets the large gear", vertices("gear_train", ["teeth": 54], named: "gear_large") > vertices("gear_train", ["teeth": 24], named: "gear_large"))
    check("piston_engine: crank_angle moves the piston", partPos("piston_engine", ["animate": 0, "crank_angle": 0], named: "gudgeon_pin") != partPos("piston_engine", ["animate": 0, "crank_angle": 180], named: "gudgeon_pin"))
    check("pulley: lift raises the weight", (partPos("pulley", ["lift": 1], named: "weight")?.y ?? 0) > (partPos("pulley", ["lift": 0], named: "weight")?.y ?? 0))
    check("hydraulic_jack: lift raises the load", (partPos("hydraulic_jack", ["lift": 1], named: "load")?.y ?? 0) > (partPos("hydraulic_jack", ["lift": 0], named: "load")?.y ?? 0))
    let level = StageBuilder.resolved(from: mark("lever")), heavy = StageBuilder.resolved(from: mark("lever", ["left_weight": 8]))
    func beamTilt(_ r: (parts: [StagePart], keys: [String])) -> Float { r.keys.firstIndex(of: "beam").flatMap { r.parts[$0].rot?.z } ?? 99 }
    check("lever: the default loads balance (4 x 1 = 2 x 2) and the beam is level", abs(beamTilt(level)) < 0.001)
    check("lever: a heavier left load tips the left side down", beamTilt(heavy) > 1)
    check("wild parameter values are clamped", AssemblyCatalog.parts(name: "turbofan", params: ["blades": 1e9, "stages": -5, "nonsense": 3]) != nil
          && vertices("turbofan", ["blades": 1e9], named: "fan") == vertices("turbofan", ["blades": 36], named: "fan"))

    // The model's mark: through the parser, no parts needed.
    var parser = BeatStreamParser(canvas: CGSize(width: 1440, height: 900))
    let events = parser.feed(#"{"say":"A jet engine.","marks":[{"do":"stage3d","stageID":"s1","assembly":"turbofan","params":{"blades":24,"bad":"x"},"parts":[]},{"do":"label3d","stageID":"s1","partID":"fan","text":"Front fan"}]}"# + "\n")
    var beat: Beat?
    for e in events { if case let .beatDone(_, b) = e { beat = b } }
    let stage = beat?.marks.first { $0.kind == "stage3d" }
    check("the validator keeps a stage3d mark that has an assembly and no parts", stage?.assembly == "turbofan" && (stage?.parts ?? []).isEmpty)
    check("params are read, and a non-number is dropped", stage?.assemblyParams?["blades"] == 24 && stage?.assemblyParams?["bad"] == nil)
    var unknown = BeatStreamParser(canvas: CGSize(width: 1440, height: 900))
    var dropped: Beat?
    for e in unknown.feed(#"{"say":"A teapot.","marks":[{"do":"stage3d","stageID":"s1","assembly":"teapot"}]}"# + "\n") { if case let .beatDone(_, b) = e { dropped = b } }
    check("an assembly-only mark with an unknown name is ignored without failing", dropped?.marks.contains { $0.kind == "stage3d" } == false)

    // The stage builder: the assembly's parts, then the mark's own parts, which can also replace one by name.
    let base = AssemblyCatalog.parts(name: "lever", params: [:])?.count ?? 0
    var extra = StageBuilder.resolved(from: mark("lever", extra: [StagePartMotion(kind: "sphere", name: "ball", pos: [0, 1, 0], shape: { var s = StageShape(); s.r = 0.2; return s }())]))
    check("extra parts are appended after the assembly", extra.parts.count == base + 1 && extra.keys.last == "ball" && extra.keys.first == "base")
    extra = StageBuilder.resolved(from: mark("lever", extra: [StagePartMotion(kind: "box", name: "beam", pos: [0, 0.5, 0], shape: { var s = StageShape(); s.size = [3, 0.2, 0.5]; return s }())]))
    check("a part with an assembly part's name replaces it", extra.parts.count == base && extra.parts[extra.keys.firstIndex(of: "beam") ?? 0].pos == SIMD3(0, 0.5, 0))
    let ownOnly = StageBuilder.resolved(from: mark("teapot", extra: [StagePartMotion(kind: "box", name: "b")]))
    check("an unknown assembly adds nothing and still builds the mark's own parts", ownOnly.parts.count == 1)
    let radians = StageBuilder.resolved(from: mark("lever", ["left_weight": 8], extra: [StagePartMotion(kind: "box", name: "tilted", rot: [1.57, 0, 0])]))
    check("a model's radians are converted but the assembly's own degrees are left alone",
          abs((radians.parts.last?.rot?.x ?? 0) - 90) < 0.5 && abs(beamTilt(radians) - beamTilt(heavy)) < 0.001)

    // Labels attach by name; a part name may stand for several parts (first match wins).
    var labelled = BeatStreamParser(canvas: CGSize(width: 1440, height: 900))
    var beats: [Int: Beat] = [:]
    let text = #"{"say":"A piston engine.","marks":[{"do":"stage3d","stageID":"s1","assembly":"piston_engine"}]}"# + "\n"
        + #"{"say":"Labels.","marks":[{"do":"label3d","stageID":"s1","partID":"piston","text":"Piston"},{"do":"label3d","stageID":"s1","partID":"valve","text":"Valve"},{"do":"label3d","stageID":"s1","partID":"flux capacitor","text":"?"}]}"# + "\n"
    for e in labelled.feed(text) { if case let .beatDone(id, b) = e { beats[id] = b } }
    let list = (0..<(beats.keys.max().map { $0 + 1 } ?? 0)).map { beats[$0] ?? Beat(say: "", marks: []) }
    let scene = StageBuilder.inkScene(width: 1440, height: 900, beats: list, lineDurations: list.map { _ in 3 })
    let keys = StageBuilder.resolved(from: list.first?.marks.first ?? mark("piston_engine")).keys
    let labels = scene.beats.flatMap(\.marks).filter { $0.kind == "label3d" }
    check("a stage built from an assembly exists with its parts", scene.stage?.parts.count == keys.count && keys.count > 20)
    check("labels find assembly parts by name (exact first, then a part starting with the word); unknown names are dropped",
          labels.count == 2 && labels[0].partID == (keys.firstIndex(of: "piston") ?? -2) + 1 && labels[1].partID == (keys.firstIndex { $0.hasPrefix("valve") } ?? -2) + 1)
}
