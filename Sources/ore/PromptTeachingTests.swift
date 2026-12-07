import CoreGraphics
import Foundation
import OREAgent
import OREScene

/// Checks that the prompt teaches the 3D generators, the realism rules and assemblies, and that its worked example is valid JSON.
func promptTeachingTests() {
    let canvas = CGSize(width: 1440, height: 900)
    let prompt = AgentPrompt.instructions(canvas: canvas)
    let kinds = ["box", "cyl", "frustum", "cone", "tube", "sphere", "capsule", "torus", "gear", "spring", "pipe", "arrow", "lathe", "glowring"]
    check("the prompt names every part kind", kinds.allSatisfy { prompt.contains($0) })
    let fields = ["\"bevel\"", "\"top\"", "\"inner\"", "\"dome\"", "\"teeth\"", "\"tooth\"", "\"points\"", "\"profile\"", "\"seg\"", "\"thick\"",
                  "\"around\"", "\"copies\"", "\"cut\"", "\"cutAt\"", "\"axis\"", "\"stretch\"", "\"from\"", "\"to\"", "\"arc\"", "\"open\""]
    check("the prompt names every generator field", fields.allSatisfy { prompt.contains($0) })
    check("the prompt carries the realism rules", prompt.contains("REALISM RULES") && prompt.contains("12 to 30 parts") && prompt.contains("\"name\"")
          && prompt.contains("\"camera\":{\"orbit\":0}") && prompt.contains("NO talk-only beats before the stage") && prompt.contains("6–12 words"))
    check("the default prompt has no assemblies section and keeps the old rules", !prompt.contains("ASSEMBLIES") && prompt.contains("Draw only when a picture")
          && prompt.contains("\"pose\":[{\"time\":1") && prompt.contains("Worked excerpt for a lever"))
    check("the instructions stay under 16 KB", prompt.utf8.count < 16_000)

    let entries = [AssemblyPromptEntry(name: "turbofan", summary: "A jet engine cutaway.", parameters: ["blades", "cutaway"], partNames: ["fanBlades", "combustor"]),
                   AssemblyPromptEntry(name: "gearbox", summary: "Two meshing gears.", parameters: ["ratio"], partNames: ["driver", "driven"])]
    let withAssemblies = AgentPrompt.instructions(canvas: canvas, assemblies: entries)
    check("with entries the prompt says to USE a matching assembly", withAssemblies.contains("USE IT") && withAssemblies.contains("\"assembly\":\"<name>\"") && withAssemblies.contains("\"params\""))
    check("the assembly section lists names, parameters and part names", ["turbofan", "gearbox", "blades", "cutaway", "ratio", "fanBlades", "combustor", "driver", "driven"].allSatisfy { withAssemblies.contains($0) })
    check("the assemblies section is only an addition", withAssemblies.hasPrefix(prompt) && withAssemblies.utf8.count < 15_500)
    check("an empty list adds nothing", AgentPrompt.instructions(canvas: canvas, assemblies: []) == prompt)

    // The worked 3D example must parse: every JSON line, the stage mark, the labels and the suggestions.
    let lines = prompt.components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
    guard let start = lines.firstIndex(where: { $0.hasPrefix("Worked example for a 3D question") }) else { check("the worked 3D example exists", false); return }
    let json = Array(lines[(start + 1)...].prefix { $0.hasPrefix("{") })
    var parser = BeatStreamParser(canvas: canvas)
    var beats: [Beat] = []
    for line in json {
        check("a worked-example line is valid JSON", (try? JSONSerialization.jsonObject(with: Data(line.utf8))) != nil)
        for event in parser.feed(line + "\n") { if case let .beatDone(_, b) = event { beats.append(b) } }
    }
    for event in parser.finish() { if case let .beatDone(_, b) = event { beats.append(b) } }
    check("the worked example parses into 4 beats", beats.count == 4 && json.count == 4)
    check("it opens with one beat that carries the card and the stage", beats.first?.marks.contains { $0.kind == "stage3d" } == true)
    let stage = beats.flatMap(\.marks).first { $0.kind == "stage3d" }
    check("the stage3d mark parses with 12 named parts", stage?.parts?.count == 12 && stage?.parts?.allSatisfy { $0.name != nil } == true)
    let labels = beats.flatMap(\.marks).filter { $0.kind == "label3d" }
    check("the labels name real parts", labels.count == 3 && labels.allSatisfy { l in stage?.parts?.contains { $0.name?.lowercased() == l.partName?.lowercased() } == true })
    check("the last beat has 3 suggest marks", beats.last?.marks.filter { $0.kind == "suggest" }.count == 3)
    check("every talk sentence is 6 to 12 words", beats.allSatisfy { (6...12).contains($0.say.split(separator: " ").count) })
    let built = StageBuilder.inkScene(width: 1440, height: 900, beats: beats, lineDurations: Array(repeating: 3, count: beats.count))
    check("the worked example reaches the 3D scene with 12 parts", built.stage?.parts.count == 12)
}
