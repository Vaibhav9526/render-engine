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
  ore-demo selftest-audio               silent end-to-end playback check (engine start, events); no network or credits
  ore-demo selftest-ui                  real Command-V check in the Settings window (briefly uses the clipboard)
  ore-demo assistant [--silent]         hold Control+Option, speak, release: Codex answers by drawing.
                                        opens a Settings window for your ElevenLabs key on first run (saved in the Keychain);
                                        ELEVENLABS_API_KEY in the environment overrides it. Needs the codex CLI.
  ore-demo diagnose-voice               test the ElevenLabs key and streaming voice end to end (you will hear it)
  ore-demo sounds                       play every synthesised UI sound once
  ore-demo snapshot <scene.json> <time-seconds> <out.png> [#background] [--backdrop 0..1] [--validate]
  ore-demo bench <scene.json> [frames]  average CPU/GPU time per frame
  ore-demo run <scene.json> [--silent | --elevenlabs]
  ore-demo ask "<question>" [--screenshot file.png] [--dry] [--oneshot] [--silent | --elevenlabs] [--mute]
      asks Codex (app-server, model ORE_CODEX_MODEL default gpt-6.2-sol, effort ORE_CODEX_EFFORT default medium)
      and plays the answer as it streams in: the first beat is drawn while the model writes the rest.
      --dry prints each beat with its arrival time; --oneshot waits for the whole scene (old path).
"""

let args = Array(CommandLine.arguments.dropFirst())
if args.first == "selftest" {
    let core = runSelfTests(), notch = runNotchTests(), onboarding = runOnboardingTests(), samples = runSampleTests(), shapes = runShapeTests()
    exit(core && notch && onboarding && samples && shapes ? 0 : 1)
}
if args.first == "selftest-ui" {
    // Exercises real Command-V in the Settings window. Briefly uses the system clipboard and restores it afterwards.
    _ = NSApplication.shared
    let general = NSPasteboard.general
    let saved = general.string(forType: .string)
    defer { general.clearContents(); if let s = saved { general.setString(s, forType: .string) } }
    general.clearContents()
    general.setString("sk_cmd_v_check_123", forType: .string)
    let panel = SettingsPanel()
    let handled = panel.simulateCommandKey("v")
    let ok = panel.enteredKey == "sk_cmd_v_check_123"
    print(ok ? "PASS" : "FAIL", "Command-V pastes into the key field (handled=\(handled), got \"\(panel.enteredKey)\")")
    exit(ok ? 0 : 1)
}
if args.first == "diagnose-voice" {
    // Tests the ElevenLabs key and the streaming voice end to end and prints exactly what happens (and plays it).
    guard let cfg = ElevenLabsConfig.load() else { fail("no ElevenLabs key: run the assistant and use Settings, or set ELEVENLABS_API_KEY") }
    print("key \(KeyStore.masked(cfg.apiKey)), voice \(cfg.voiceID), model \(cfg.modelID)")
    var accepted: Bool??
    Task { accepted = .some(await ElevenLabsConfig.validate(key: cfg.apiKey)) }
    let t0 = Date()
    while accepted == nil, Date().timeIntervalSince(t0) < 12 { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)) }
    switch accepted {
    case .some(.some(true)): print("1. key accepted by ElevenLabs")
    case .some(.some(false)): print("1. key REJECTED by ElevenLabs (401/403): check the key and its permissions"); exit(2)
    default: print("1. could not reach ElevenLabs (network?)"); exit(2)
    }
    final class Events: SpeechEvents {
        let t0 = Date(); var started = false, done = false; var words = 0
        func ms() -> String { String(format: "%.0f ms", Date().timeIntervalSince(t0) * 1000) }
        func speechStarted(at t: Double) { started = true; print("2. first audio scheduled after \(ms())") }
        func speechReachedWord(_ i: Int, at t: Double) { words += 1 }
        func speechFinished(at t: Double) { done = true; print("3. finished after \(ms()), \(words) word events") }
    }
    let clock = SystemClock(), events = Events()
    let voice = ElevenLabsSpeech(config: cfg, clock: clock)
    voice.onNotice = { print("NOTICE: \($0)") }
    voice.speak("Testing one two three. This is the voice you will hear while I draw.", events: events)
    let t1 = Date()
    while !events.done, Date().timeIntervalSince(t1) < 25 { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)) }
    print(events.done ? "voice OK" : "voice did not finish in 25 s")
    exit(events.done ? 0 : 3)
}
if args.first == "notch-preview", args.count >= 2 {
    // Renders the notch pill for each state and mouth shape to PNGs (offscreen; no window, no screen capture).
    _ = NSApplication.shared
    for (name, state, mouth) in [("listening", NotchSurface.State.listening, UIAssets.Mouth.closed), ("thinking", .thinking, .flat),
                                 ("speaking-wide", .speaking, .wide), ("speaking-round", .speaking, .round), ("speaking-smile", .speaking, .smile)] {
        if let png = NotchSurface.previewPNG(state: state, mouth: mouth) { try? png.write(to: URL(fileURLWithPath: "\(args[1])-\(name).png")); print("wrote \(args[1])-\(name).png") }
    }
    exit(0)
}
if args.first == "selftest-audio" {
    // Plays 0.4 s of SILENCE through the real ElevenLabsSpeech playback path (no network, no credits) and checks that the
    // engine starts, the start/word/finish events arrive, and no notice is raised. Regression test for engine bring-up.
    final class Probe: SpeechEvents {
        var started = false, finished = false, words = 0
        func speechStarted(at t: Double) { started = true }
        func speechReachedWord(_ i: Int, at t: Double) { words += 1 }
        func speechFinished(at t: Double) { finished = true }
    }
    func line() -> String {
        let audio = Data(count: 9600 * 2).base64EncodedString()   // 0.4 s at 24 kHz
        return "{\"audio_base64\":\"\(audio)\",\"alignment\":{\"characters\":[\"h\",\"i\",\" \",\"y\",\"o\",\"u\"],\"character_start_times_seconds\":[0,0.05,0.1,0.15,0.2,0.25],\"character_end_times_seconds\":[0.05,0.1,0.15,0.2,0.25,0.3]}}"
    }
    let clock = SystemClock()
    let voice = ElevenLabsSpeech(config: ElevenLabsConfig(apiKey: "unused"), clock: clock)
    var notices: [String] = []
    voice.onNotice = { notices.append($0) }
    voice.preload(text: "hi you", lines: [line()])
    let probe = Probe()
    voice.speak("hi you", events: probe)
    let t0 = Date()
    while !probe.finished, Date().timeIntervalSince(t0) < 5 { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02)) }
    let ok = probe.started && probe.finished && probe.words == 2 && notices.isEmpty
    print(ok ? "PASS" : "FAIL", "playback engine: started=\(probe.started) words=\(probe.words) finished=\(probe.finished) notices=\(notices)")
    exit(ok ? 0 : 1)
}
if args.first == "sounds" {
    let player = SoundPlayer()
    for sound in UISound.allCases {
        let name = sound.rawValue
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
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    // The ElevenLabs key comes from ELEVENLABS_API_KEY or the Keychain entry saved in the Settings window.
    let assistant = Assistant(device: device, agent: CodexAgent(), silent: args.contains("--silent"))
    assistant.start()
    app.run()
    exit(0)
}
guard args.count >= 2, let device = MTLCreateSystemDefaultDevice() else { fail(usage) }

func loadScene(_ path: String) -> Scene {
    do {
        let scene = try Scene.load(URL(fileURLWithPath: path))
        // --validate runs the scene through SceneValidator.parse: the per-beat repairs the live path applies (arrow snapping, point
        // expansion, 3D colour repair) plus card fitting across ALL beats, which the live path can only do within one beat.
        if args.contains("--validate") {
            let text = try String(contentsOfFile: path, encoding: .utf8)
            return try SceneValidator.parse(text, canvas: scene.canvasSize)
        }
        return scene
    } catch { fail("cannot read scene: \(error)") }
}

func play(_ scene: Scene) throws -> Never {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    guard let screen = NSScreen.main else { fail("no screen") }
    let clock = SystemClock()
    let canvas = scene.canvasSize
    let size = screen.frame.size

    let speech: SpeechProvider
    if args.contains("--silent") {
        speech = SilentSpeech(clock: clock)
    } else if args.contains("--elevenlabs") {
        guard let config = ElevenLabsConfig.fromEnvironment() else { fail("set ELEVENLABS_API_KEY (optional: ELEVENLABS_VOICE_ID, ELEVENLABS_MODEL_ID)") }
        let voice = ElevenLabsSpeech(config: config, clock: clock)
        voice.onNotice = { FileHandle.standardError.write(Data(($0 + "\n").utf8)) }
        speech = voice
    } else {
        speech = SystemSpeech(clock: clock)
    }
    let live = try LivePlayback(device: device, screen: screen, canvas: canvas, clock: clock, speech: speech,
                                sounds: args.contains("--mute") ? nil : SoundPlayer())
    live.setOffset(SIMD2(max((Float(size.width) - canvas.x) / 2, 0), max((Float(size.height) - canvas.y) / 2, 0)))
    live.onFinish = { live.hideOverlay(); NSApp.terminate(nil) }
    for beat in scene.beats { live.append(beat) }
    live.end()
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
    let bg = args.count >= 5 && args[4].hasPrefix("#") ? RGBA(hex: args[4]) : nil
    // Offscreen frames adapt ink exactly like the live overlay: --backdrop <0...1> sets the luminance behind the scene,
    // otherwise it is taken from the background colour.
    if let i = args.firstIndex(of: "--backdrop"), i + 1 < args.count, let v = Float(args[i + 1]) {
        renderer.backdrop = Backdrop(uniform: v, canvas: scene.canvasSize)
    } else if let bg {
        renderer.backdrop = Backdrop(uniform: 0.2126 * bg.r + 0.7152 * bg.g + 0.0722 * bg.b, canvas: scene.canvasSize)
    }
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
