import CoreGraphics
import Foundation
import OREAgent
import ORERender
import OREScene
import simd

func assemblyPolishTests() {
    let newNames = ["bicycle", "four_cylinder_engine", "rocket", "human_eye", "lungs", "plant_cell",
                    "microscope", "suspension_bridge", "camera", "steam_engine"]
    let variants: [String: [(String, Double)]] = [
        "four_cylinder_engine": [("crank_angle", 180)],
        "rocket": [("section", 0)], "lungs": [("inflation", 0), ("inflation", 1)],
        "microscope": [("focus", 0), ("focus", 1)], "camera": [("mirror_up", 1)],
        "steam_engine": [("crank_angle", 180)]
    ]
    let catalog = AssemblyCatalog.all
    check("assembly polish: 26 unique entries with one-sentence summaries", catalog.count == 26
        && Set(catalog.map(\.name)).count == 26 && catalog.allSatisfy { $0.summary.filter { $0 == "." }.count == 1 && $0.summary.hasSuffix(".") })
    check("assembly polish: an unknown catalog entry returns nil", AssemblyCatalog.parts(name: "unlisted_assembly", params: [:]) == nil)
    let canvas = CGSize(width: 1440, height: 900)
    check("assembly polish: the catalog prompt stays under 24000 bytes",
          AgentPrompt.instructionsWithCatalog(canvas: canvas).utf8.count < 24_000)

    for name in newNames {
        guard let info = catalog.first(where: { $0.name == name }),
              let original = AssemblyCatalog.parts(name: name, params: [:]) else {
            check("\(name): advertised and builds", false)
            continue
        }
        var stage = Mark(kind: "stage3d", duration: 0.35, advance: 0.12)
        stage.stageID = "catalog"
        stage.assembly = name
        let built = StageBuilder.resolved(from: stage)
        check("\(name): 12 to 40 uniquely named parts and every advertised part exists",
              (12...40).contains(original.count) && original.allSatisfy { $0.name?.isEmpty == false }
              && Set(built.keys).count == original.count && Set(info.partNames).isSubset(of: Set(built.keys))
              && info.parameters.count <= 3)

        let selected = Array(info.partNames.prefix(3))
        let labels = selected.map { key -> Mark in
            var label = Mark(kind: "label3d", duration: 0.35, advance: 0.12)
            label.stageID = stage.stageID
            label.partName = key
            label.text = key
            return label
        }
        let scene = StageBuilder.inkScene(width: 1440, height: 900, beats: [Beat(say: name, marks: [stage] + labels)], lineDurations: [3])
        let resolvedIDs = scene.beats.flatMap(\.marks).filter { $0.kind == "label3d" }.compactMap(\.partID)
        check("\(name): stage labels resolve by exact part name", resolvedIDs == selected.compactMap { key in
            built.keys.firstIndex(of: key).map { $0 + 1 }
        } && resolvedIDs.count == 3)

        let candidateParams: [[String: Double]] = [[:]] + (variants[name] ?? []).map { key, value in [key: value] }
        for params in candidateParams {
            stage.assemblyParams = params
            let parts = StageBuilder.parts(from: stage)
            let limit = SIMD3<Float>(3, 2, 2)
            var low = SIMD3<Float>(repeating: .infinity)
            var high = -low
            var sound = (12...40).contains(parts.count)
            for part in parts {
                let stats = StageMeshProbe.stats(for: part)
                let r = (part.rot ?? .zero) * (.pi / 180)
                let rotation = simd_quatf(angle: r.y, axis: SIMD3(0, 1, 0)) *
                    simd_quatf(angle: r.x, axis: SIMD3(1, 0, 0)) * simd_quatf(angle: r.z, axis: SIMD3(0, 0, 1))
                sound = sound && stats.allFinite && stats.indicesInRange && stats.triangleCount > 0 && stats.minNormalLength > 0.98
                for local in stats.positions {
                    let world = rotation.act(local * stats.uniform) + (part.pos ?? .zero)
                    sound = sound && world.x.isFinite && world.y.isFinite && world.z.isFinite
                    low = simd_min(low, world); high = simd_max(high, world)
                }
            }
            check("\(name) \(params): finite mesh in the centred 6 × 4 × 4 envelope (\(low), \(high))",
                  sound && (simd_max(-low, high) - limit).max() <= 0.001)
            if !params.isEmpty {
                check("\(name) \(params): parameter changes the assembly", AssemblyCatalog.parts(name: name, params: params) != original)
            }
        }
    }
    let heart = AssemblyCatalog.parts(name: "human_heart", params: ["section": 1]) ?? []
    check("heart section opens the four chambers and adds all four valves",
          heart.filter { $0.shape?.cut == 180 }.count == 4
          && heart.filter { $0.name?.hasSuffix("_valve") == true }.count == 4)
    let lit = AssemblyCatalog.parts(name: "simple_circuit", params: [:]) ?? []
    let dark = AssemblyCatalog.parts(name: "simple_circuit", params: ["switch_closed": 0]) ?? []
    check("closing the circuit adds three nested glow shells", lit.count - dark.count == 3
          && lit.filter { $0.name == "bulb_light" || $0.name?.hasPrefix("bulb_halo_") == true }.compactMap { $0.shape?.r } == [0.135, 0.25, 0.43])
    check("a finite extreme blade count is clamped before integer conversion",
          AssemblyCatalog.parts(name: "turbofan", params: ["blades": .greatestFiniteMagnitude])
          == AssemblyCatalog.parts(name: "turbofan", params: ["blades": 36]))
}
