import CoreGraphics
import Foundation
import OREAgent
import ORERender
import OREScene
import simd

func assemblyBatch3Tests() {
    let names = ["wristwatch_movement", "grand_piano_action", "lighthouse", "stirling_engine",
                 "human_ear", "skeleton_hand", "tower_crane", "hydroelectric_dam"]
    let canvas = CGSize(width: 1440, height: 900)
    let prompt = AgentPrompt.instructionsWithCatalog(canvas: canvas)
    let catalog = AssemblyCatalog.all
    check("batch 3: all 35 catalog names occur in the prompt below 24000 bytes",
          prompt.utf8.count + 1 < 24_000 && catalog.count == 35 && catalog.allSatisfy { prompt.contains($0.name) })

    for name in names {
        guard let info = catalog.first(where: { $0.name == name }),
              let original = AssemblyCatalog.parts(name: name, params: [:]) else {
            check("\(name): present in the catalog and builds", false)
            continue
        }
        var stage = Mark(kind: "stage3d", duration: 0.35, advance: 0.12)
        stage.stageID = "batch3"
        stage.assembly = name
        let keys = StageBuilder.resolved(from: stage).keys
        check("\(name): 12 to 40 uniquely named parts", (12...40).contains(original.count)
              && original.allSatisfy { $0.name?.isEmpty == false }
              && Set(original.compactMap(\.name)).count == original.count && keys.count == original.count
              && info.parameters.count <= 3)

        let labels = info.partNames.map { key -> Mark in
            var label = Mark(kind: "label3d", duration: 0.35, advance: 0.12)
            label.stageID = stage.stageID
            label.partName = key
            label.text = key
            return label
        }
        let scene = StageBuilder.inkScene(width: 1440, height: 900, beats: [Beat(say: name, marks: [stage] + labels)],
                                          lineDurations: [3])
        let ids = scene.beats.flatMap(\.marks).filter { $0.kind == "label3d" }.compactMap(\.partID)
        check("\(name): every advertised label resolves to the correct part",
              ids.count == info.partNames.count && ids == info.partNames.compactMap { key in
                  keys.firstIndex(of: key).map { $0 + 1 }
              })

        let variants: [[String: Double]]
        switch name {
        case "stirling_engine":
            variants = [0, 90, 180, 270, 360].map { ["crank_angle": $0] }
        case "tower_crane":
            variants = [0, 1].map { ["trolley_position": $0] }
        default:
            variants = []
        }
        for params in [[:]] + variants {
            stage.assemblyParams = params
            let parts = StageBuilder.parts(from: stage)
            var low = SIMD3<Float>(repeating: .infinity)
            var high = -low
            let authored = AssemblyCatalog.parts(name: name, params: params) ?? []
            var finite = parts.count == authored.count && (12...40).contains(parts.count)
                && (try? JSONEncoder().encode(authored)) != nil
            for part in parts {
                let mesh = StageMeshProbe.stats(for: part)
                let angles = (part.rot ?? .zero) * (.pi / 180)
                let rotation = simd_quatf(angle: angles.y, axis: [0, 1, 0])
                    * simd_quatf(angle: angles.x, axis: [1, 0, 0])
                    * simd_quatf(angle: angles.z, axis: [0, 0, 1])
                finite = finite && mesh.allFinite && mesh.indicesInRange && mesh.triangleCount > 0
                for vertex in mesh.positions {
                    let world = rotation.act(vertex * mesh.uniform) + (part.pos ?? .zero)
                    finite = finite && world.x.isFinite && world.y.isFinite && world.z.isFinite
                    low = simd_min(low, world)
                    high = simd_max(high, world)
                }
            }
            let limit: SIMD3<Float> = [3, 2, 2]
            check("\(name) \(params): finite mesh in the centred envelope (\(low), \(high))",
                  finite && (simd_max(-low, high) - limit).max() <= 0.001)
        }
    }

    for (assembly, key, fallback, changed, parts) in [
        ("stirling_engine", "crank_angle", 40.0, 130.0, ["flywheel_spokes", "displacer", "power_piston"]),
        ("tower_crane", "trolley_position", 0.7, 0.0, ["trolley", "hoist_ropes", "hook"])
    ] {
        let defaults = AssemblyCatalog.parts(name: assembly, params: [:]) ?? []
        let tuned = AssemblyCatalog.parts(name: assembly, params: [key: changed]) ?? []
        check("\(assembly): \(key) moves the linked parts and has a finite default",
              AssemblyCatalog.parts(name: assembly, params: [key: fallback]) == defaults
              && AssemblyCatalog.parts(name: assembly, params: [key: .infinity]) == defaults
              && parts.allSatisfy { name in
                  guard let before = defaults.first(where: { $0.name == name }),
                        let after = tuned.first(where: { $0.name == name }) else { return false }
                  return before.pos != after.pos || before.rot != after.rot || before.shape != after.shape
              })
    }
}
