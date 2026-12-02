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
    private let transcriber: ElevenLabsTranscriber
    private let makeSpeech: (MediaClock) -> SpeechProvider
    private let hotkey = PushToTalk()
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var overlay: OverlayWindow?
    private var director: Director?
    private var screenshot: URL?
    private var generation = 0
    public private(set) var state: State = .idle { didSet { statusItem.button?.title = "\(state.rawValue) ORE" } }

    public init(device: MTLDevice, agent: CodexAgent, transcriber: ElevenLabsTranscriber,
                speech: @escaping (MediaClock) -> SpeechProvider) {
        self.device = device
        self.agent = agent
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
        hotkey.onPress = { [weak self] in self?.pressed() }
        hotkey.onRelease = { [weak self] in self?.released() }
        hotkey.start()
        print("Ready. Hold Control+Option, speak, release.")
    }

    private var screenSize: CGSize { NSScreen.main?.frame.size ?? CGSize(width: 1440, height: 900) }

    private func pressed() {
        // A new question interrupts whatever is being drawn or said.
        generation += 1
        director?.stop()
        overlay?.hide()
        overlay = nil
        director = nil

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
                let scene = try await agent.scene(for: question, canvas: canvas, screenshot: shot)
                guard generation == mine else { return }
                try present(scene)
            } catch {
                fail("\(error)")
            }
        }
    }

    @MainActor
    private func present(_ scene: Scene) throws {
        guard let screen = NSScreen.main else { throw EngineError("no screen") }
        let compiled = CompiledScene(scene)
        let timeline = compiled.makeTimeline()
        let renderer = try Renderer(device: device, compiled: compiled, timeline: timeline)
        try renderer.prepare(scale: Float(screen.backingScaleFactor))
        let overlay = OverlayWindow(screen: screen, renderer: renderer, clock: clock)
        overlay.sounds = sounds
        let director = Director(timeline: timeline, clock: clock, speech: makeSpeech(clock))
        let mine = generation
        director.onFinish = { [weak self] in
            self?.sounds.play(.done)
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                guard let self, self.generation == mine else { return }
                self.overlay?.hide()
                self.overlay = nil
                self.state = .idle
            }
        }
        self.overlay = overlay
        self.director = director
        state = .speaking
        overlay.show()
        director.start()
    }

    private func fail(_ message: String) {
        FileHandle.standardError.write(Data("error: \(message)\n".utf8))
        sounds.play(.error)
        state = .idle
    }
}
