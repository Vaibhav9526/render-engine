import AppKit
import Metal

/// The whole loop: hold the chord, speak, release; the answer is drawn and narrated on the overlay.
public final class Assistant {
    public enum State: String { case idle = "○", listening = "●", thinking = "…", speaking = "♪" }

    private let device: MTLDevice
    private let clock = SystemClock()
    private let sounds = SoundPlayer()
    private let mic = MicRecorder()
    private let agent: CodexAgent
    private let server: CodexAppServer
    private var playback: LivePlayback?
    private let transcriber: ElevenLabsTranscriber
    private let makeSpeech: (MediaClock) -> SpeechProvider
    private let hotkey = PushToTalk()
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var screenshot: URL?
    private var generation = 0
    public private(set) var state: State = .idle { didSet { statusItem.button?.title = "\(state.rawValue) ORE" } }

    public init(device: MTLDevice, agent: CodexAgent, server: CodexAppServer = CodexAppServer(), transcriber: ElevenLabsTranscriber,
                speech: @escaping (MediaClock) -> SpeechProvider) {
        self.device = device
        self.agent = agent
        self.server = server
        self.transcriber = transcriber
        self.makeSpeech = speech
    }

    public func start() {
        state = .idle
        let menu = NSMenu()
        menu.addItem(withTitle: "Hold ⌃⌥ and speak", action: nil, keyEquivalent: "")
        menu.addItem(NSMenuItem.separator())
        menu.addItem(withTitle: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
        MicRecorder.requestPermission { ok in
            if !ok { FileHandle.standardError.write(Data("Microphone access denied: enable it in System Settings > Privacy.\n".utf8)) }
        }
        // Start the app-server now so the first question does not pay for process and MCP start-up.
        Task { try? await server.start() }
        hotkey.onPress = { [weak self] in self?.pressed() }
        hotkey.onRelease = { [weak self] in self?.released() }
        hotkey.start()
        print("Ready. Hold Control+Option, speak, release.")
    }

    private var screenSize: CGSize { NSScreen.main?.frame.size ?? CGSize(width: 1440, height: 900) }

    private func pressed() {
        // A new question interrupts whatever is being drawn or said.
        generation += 1
        playback?.stop()
        playback = nil

        state = .listening
        sounds.play(.listenStart)
        let shot = FileManager.default.temporaryDirectory.appendingPathComponent("ore-screen-\(UUID().uuidString).png")
        screenshot = nil
        let width = Int(screenSize.width)
        DispatchQueue.global().async { [weak self] in
            // Grab the screen as it was when the user started talking.
            if (try? ScreenCapture.capture(width: width, to: shot)) != nil { DispatchQueue.main.async { self?.screenshot = shot } }
        }
        do { try mic.start() } catch { fail("microphone: \(error)") }
    }

    private func released() {
        guard state == .listening else { return }
        let wav = mic.stop()
        sounds.play(.listenStop)
        guard mic.recordedSeconds > 0.4 else { state = .idle; return }
        state = .thinking
        let mine = generation
        let canvas = SIMD2<Float>(Float(screenSize.width), Float(screenSize.height))
        let shot = screenshot
        Task { @MainActor in
            do {
                let question = try await transcriber.transcribe(wav: wav)
                print("You: \(question)")
                guard !question.isEmpty else { state = .idle; return }
                try await answer(question, canvas: canvas, screenshot: shot, generation: mine)
            } catch {
                fail("\(error)")
            }
        }
    }

    /// Stream the answer: the first beat is drawn and spoken while the model is still writing the rest.
    @MainActor
    private func answer(_ question: String, canvas: SIMD2<Float>, screenshot: URL?, generation mine: Int) async throws {
        guard let screen = NSScreen.main else { throw EngineError("no screen") }
        let live = try LivePlayback(device: device, screen: screen, canvas: canvas, clock: clock, speech: makeSpeech(clock), sounds: sounds)
        live.onFinish = { [weak self] in
            guard let self, self.generation == mine else { return }
            self.playback?.hideOverlay()
            self.playback = nil
            self.state = .idle
        }
        playback = live
        do {
            let stats = try await server.askScene(question, canvas: canvas, screenshot: screenshot) { [weak self] beat in
                guard let self, self.generation == mine else { return }
                if live.beatCount == 0 { self.state = .speaking }
                live.append(beat)
            }
            print(String(format: "first beat %.1fs, total %.1fs, %d beats", stats.timeToFirstBeat ?? -1, stats.total, stats.beats))
            guard generation == mine else { return }
            live.end()
        } catch where live.beatCount == 0 && generation == mine {
            // Streaming failed before anything was drawn: fall back to the one-shot path.
            FileHandle.standardError.write(Data("streaming failed (\(error)); falling back to one-shot\n".utf8))
            let scene = try await agent.scene(for: question, canvas: canvas, screenshot: screenshot)
            guard generation == mine else { return }
            state = .speaking
            for beat in scene.beats { live.append(beat) }
            live.end()
        }
    }

    private func fail(_ message: String) {
        FileHandle.standardError.write(Data("error: \(message)\n".utf8))
        sounds.play(.error)
        state = .idle
    }
}
