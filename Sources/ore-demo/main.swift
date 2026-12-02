import Foundation
import Metal
import ORE

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

let usage = """
usage:
  ore-demo snapshot <scene.json> <time-seconds> <out.png> [#background]
  ore-demo selftest
"""

let args = Array(CommandLine.arguments.dropFirst())
if args.first == "selftest" { exit(runSelfTests() ? 0 : 1) }
guard args.count >= 2, let device = MTLCreateSystemDefaultDevice() else { fail(usage) }
let scene: Scene
do { scene = try Scene.load(URL(fileURLWithPath: args[1])) } catch { fail("cannot read scene: \(error)") }
let compiled = CompiledScene(scene)
let timeline = compiled.makeTimeline()

switch args[0] {
case "snapshot":
    guard args.count >= 4, let t = Double(args[2]) else { fail(usage) }
    timeline.planOffline()
    let renderer = try Renderer(device: device, compiled: compiled, timeline: timeline)
    let bg = args.count >= 5 ? RGBA(hex: args[4]) : nil
    try Snapshot.write(renderer: renderer, size: scene.canvasSize, scale: 2, time: t, background: bg,
                       to: URL(fileURLWithPath: args[3]))
    print("wrote \(args[3])")

default:
    fail(usage)
}
