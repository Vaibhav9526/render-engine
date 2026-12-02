import AppKit
import Metal
import ORE

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}

let usage = """
usage:
  ore-demo selftest
  ore-demo assistant [--silent]         hold Control+Option, speak, release: Codex answers by drawing.
                                        needs ELEVENLABS_API_KEY (speech-to-text and voice) and the codex CLI.
  ore-demo sounds                       play every synthesised UI sound once
  ore-demo snapshot <scene.json> <time-seconds> <out.png> [#background]
  ore-demo bench <scene.json> [frames]  average CPU/GPU time per frame
  ore-demo run <scene.json> [--silent | --elevenlabs]
  ore-demo ask "<question>" [--screenshot file.png] [--dry] [--oneshot] [--silent | --elevenlabs] [--mute]
      asks Codex (app-server, model ORE_CODEX_MODEL default gpt-6.2-sol, effort ORE_CODEX_EFFORT default medium)
      and plays the answer as it streams in: the first beat is drawn while the model writes the rest.
      --dry prints each beat with its arrival time; --oneshot waits for the whole scene (old path).
"""

let args = Array(CommandLine.arguments.dropFirst())
if args.first == "selftest" { exit(runSelfTests() ? 0 : 1) }
if args.first == "sounds" {
    let player = SoundPlayer()
    for (name, sound) in [("listenStart", UISound.listenStart), ("listenStop", .listenStop), ("done", .done), ("error", .error)] {
        print("playing", name)
        player.play(sound)
        Thread.sleep(forTimeInterval: 1.0)
    }
    print("playing pen scratch")
    player.penScratch(duration: 0.6)
    Thread.sleep(forTimeInterval: 1.0)
    exit(0)
}
if args.first == "assistant" {
    guard let device = MTLCreateSystemDefaultDevice() else { fail("no Metal device") }
    guard let config = ElevenLabsConfig.fromEnvironment() else { fail("set ELEVENLABS_API_KEY (optional: ELEVENLABS_VOICE_ID, ELEVENLABS_MODEL_ID)") }
    let silent = args.contains("--silent")
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let assistant = Assistant(device: device, agent: CodexAgent(), transcriber: ElevenLabsTranscriber(config: config)) { clock -> SpeechProvider in
        if silent { return SilentSpeech(clock: clock) }
        return ElevenLabsSpeech(config: config, clock: clock)
    }
    assistant.start()
    app.run()
    exit(0)
}
guard args.count >= 2, let device = MTLCreateSystemDefaultDevice() else { fail(usage) }

func loadScene(_ path: String) -> Scene {
    do { return try Scene.load(URL(fileURLWithPath: path)) } catch { fail("cannot read scene: \(error)") }
}

func play(_ scene: Scene) throws -> Never {
    let compiled = CompiledScene(scene)
    let timeline = compiled.makeTimeline()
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
    let sounds: SoundPlayer? = args.contains("--mute") ? nil : SoundPlayer()
    overlay.sounds = sounds
    overlay.show()
    director.onFinish = {
        sounds?.play(.done)
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
            overlay.hide()
            NSApp.terminate(nil)
        }
    }
    director.start()
    app.run()
    exit(0)
}

switch args[0] {
case "snapshot":
    guard args.count >= 4, let t = Double(args[2]) else { fail(usage) }
    let scene = loadScene(args[1])
    let compiled = CompiledScene(scene)
    let timeline = compiled.makeTimeline()
    timeline.planOffline()
    let renderer = try Renderer(device: device, compiled: compiled, timeline: timeline)
    let bg = args.count >= 5 ? RGBA(hex: args[4]) : nil
    try Snapshot.write(renderer: renderer, size: scene.canvasSize, scale: 2, time: t, background: bg,
                       to: URL(fileURLWithPath: args[3]))
    print("wrote \(args[3])")

case "bench":
    // ore-demo bench <scene.json> [frames]  -- CPU encode and GPU time per frame over the whole scene.
    let scene = loadScene(args[1])
    let compiled = CompiledScene(scene)
    let timeline = compiled.makeTimeline()
    let end = timeline.planOffline()
    let renderer = try Renderer(device: device, compiled: compiled, timeline: timeline)
    // Simulate a 120 Hz display over the whole scene plus the 4 s linger the overlay keeps it on screen.
    let span = end + 4
    let frames = args.count >= 3 ? Int(args[2]) ?? Int(span * 120) : Int(span * 120)
    let st = try Bench.run(renderer: renderer, size: scene.canvasSize, scale: 2, from: 0, to: span, frames: frames)
    print(String(format: "%d frames over %.1fs @ %.0fx%.0f px: drew %d, skipped %d (%.0f%%); per drawn frame CPU %.3f ms, GPU %.3f ms avg, %.3f ms worst (120 Hz budget 8.33 ms)",
                 st.frames, span, Double(scene.canvasSize.x * 2), Double(scene.canvasSize.y * 2), st.frames - st.skipped, st.skipped,
                 100 * Double(st.skipped) / Double(st.frames), st.cpuMillis, st.gpuMillis, st.worstGPUMillis))

case "run":
    try play(loadScene(args[1]))

case "ask":
    let question = args[1]
    var screenshot: URL?
    if let i = args.firstIndex(of: "--screenshot"), i + 1 < args.count { screenshot = URL(fileURLWithPath: args[i + 1]) }
    let canvas = SIMD2<Float>(Float(NSScreen.main?.frame.width ?? 1280), Float(NSScreen.main?.frame.height ?? 720))
    let dry = args.contains("--dry")

    if args.contains("--oneshot") {
        // Old path: wait for the whole scene, then play it.
        var result: Result<Scene, Error>?
        let done = DispatchSemaphore(value: 0)
        Task {
            do { result = .success(try await CodexAgent().scene(for: question, canvas: canvas, screenshot: screenshot)) } catch { result = .failure(error) }
            done.signal()
        }
        done.wait()
        switch result! {
        case .failure(let e): fail("agent failed: \(e)")
        case .success(let scene):
            if dry {
                let enc = JSONEncoder()
                enc.outputFormatting = [.prettyPrinted, .sortedKeys]
                print(String(decoding: try enc.encode(scene), as: UTF8.self))
            } else {
                try play(scene)
            }
        }
    } else if dry {
        // Streaming, printed as it arrives, with timings.
        let server = CodexAppServer()
        let t0 = Date()
        let done = DispatchSemaphore(value: 0)
        var failure: Error?
        Task { @MainActor in
            do {
                let stats = try await server.askScene(question, canvas: canvas, screenshot: screenshot) { beat in
                    print(String(format: "[+%.1fs] %@ | %@", Date().timeIntervalSince(t0), String(beat.say.prefix(70)), beat.marks.map { $0.do }.joined(separator: ",")))
                }
                print(String(format: "first beat %.1fs, total %.1fs, %d beats", stats.timeToFirstBeat ?? -1, stats.total, stats.beats))
            } catch { failure = error }
            done.signal()
        }
        while done.wait(timeout: .now()) == .timedOut { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.01)) }
        server.stop()
        if let f = failure { fail("agent failed: \(f)") }
        exit(0)
    } else {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        guard let screen = NSScreen.main else { fail("no screen") }
        let clock = SystemClock()
        let speech: SpeechProvider
        if args.contains("--silent") {
            speech = SilentSpeech(clock: clock)
        } else if args.contains("--elevenlabs") {
            guard let config = ElevenLabsConfig.fromEnvironment() else { fail("set ELEVENLABS_API_KEY") }
            speech = ElevenLabsSpeech(config: config, clock: clock)
        } else {
            speech = SystemSpeech(clock: clock)
        }
        let live = try LivePlayback(device: device, screen: screen, canvas: canvas, clock: clock, speech: speech,
                                    sounds: args.contains("--mute") ? nil : SoundPlayer())
        live.onFinish = { live.hideOverlay(); NSApp.terminate(nil) }
        let server = CodexAppServer()
        Task { @MainActor in
            do {
                let stats = try await server.askScene(question, canvas: canvas, screenshot: screenshot) { live.append($0) }
                print(String(format: "first beat %.1fs, total %.1fs, %d beats", stats.timeToFirstBeat ?? -1, stats.total, stats.beats))
                live.end()
            } catch { fail("agent failed: \(error)") }
        }
        app.run()
    }

default:
    fail(usage)
}
