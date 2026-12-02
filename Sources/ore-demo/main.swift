import AppKit
import Metal
import ORE

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

let usage = """
usage:
  ore-demo snapshot <scene.json> <time-seconds> <out.png> [#background]
  ore-demo run <scene.json> [--silent | --elevenlabs]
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

case "run":
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    guard let screen = NSScreen.main else { fail("no screen") }
    let clock = SystemClock()
    let renderer = try Renderer(device: device, compiled: compiled, timeline: timeline)
    let canvas = scene.canvasSize
    let size = screen.frame.size
    renderer.offset = SIMD2(max((Float(size.width) - canvas.x) / 2, 0), max((Float(size.height) - canvas.y) / 2, 0))
    try renderer.prepare(scale: Float(screen.backingScaleFactor))

    let speech: SpeechProvider
    if args.contains("--silent") {
        speech = SilentSpeech(clock: clock)
    } else if args.contains("--elevenlabs") {
        guard let config = ElevenLabsConfig.fromEnvironment() else { fail("set ELEVENLABS_API_KEY (optional: ELEVENLABS_VOICE_ID, ELEVENLABS_MODEL_ID)") }
        speech = ElevenLabsSpeech(config: config, clock: clock)
    } else {
        speech = SystemSpeech(clock: clock)
    }
    let director = Director(timeline: timeline, clock: clock, speech: speech)
    let overlay = OverlayWindow(screen: screen, renderer: renderer, clock: clock)
    overlay.origin = 0
    overlay.show()
    director.onFinish = {
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            overlay.hide()
            NSApp.terminate(nil)
        }
    }
    director.start()
    app.run()

default:
    fail(usage)
}
