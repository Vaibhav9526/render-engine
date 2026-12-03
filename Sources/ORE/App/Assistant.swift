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
    private let silent: Bool
    private let settings = SettingsPanel()
    private let onboarding = OnboardingWindow()
    private var noticeWindow: CaptionWindow?
    private var notch: NotchSurface?
    private var levelTimer: Timer?
    private var talkItem: NSMenuItem?
    private let hotkey = PushToTalk()
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var screenshot: URL?
    private var generation = 0
    public private(set) var state: State = .idle {
        didSet {
            if oldValue == .thinking && state == .speaking { sounds.play(.notchOpen) }
            let name = ["○": "idle", "●": "listening", "…": "thinking", "♪": "speaking"][state.rawValue] ?? "idle"
            if let icon = UIAssets.menubar(name) {
                statusItem.button?.image = icon
                statusItem.button?.title = ""
            } else {
                statusItem.button?.title = "\(state.rawValue) ORE"
            }
            talkItem?.title = state == .listening ? "Stop listening" : "Start listening"
            switch state {
            case .idle: notch?.setState(.idle)
            case .listening: notch?.setState(.listening)
            case .thinking: notch?.setState(.thinking)
            case .speaking: notch?.setState(.speaking)
            }
        }
    }

    public init(device: MTLDevice, agent: CodexAgent, server: CodexAppServer = CodexAppServer(), silent: Bool = false) {
        self.device = device
        self.agent = agent
        self.server = server
        self.silent = silent
    }

    public func start() {
        state = .idle
        let menu = NSMenu()
        menu.addItem(withTitle: "Hold ⌃⌥ and speak", action: nil, keyEquivalent: "")
        let talk = NSMenuItem(title: "Start listening", action: #selector(toggleListening), keyEquivalent: "")
        talk.target = self
        talkItem = talk
        menu.addItem(talk)
        let prefs = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        prefs.target = self
        menu.addItem(prefs)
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
        notch = NSScreen.main.map { NotchSurface(screen: $0) }
        noticeWindow = NSScreen.main.map { CaptionWindow(screen: $0) }
        // First run: permissions first, then the key.
        if PermissionState.current().allGranted {
            if ElevenLabsConfig.load() == nil { settings.show() }
        } else {
            onboarding.onFinished = { [weak self] in
                if ElevenLabsConfig.load() == nil { self?.settings.show() }
            }
            onboarding.show()
        }
        print("Ready. Hold Control+Option, speak, release.")
    }

    /// Show a problem on screen for a few seconds (stderr is invisible in a menu-bar app) and play the error sound.
    private func showNotice(_ message: String) {
        FileHandle.standardError.write(Data("notice: \(message)\n".utf8))
        sounds.play(.error)
        noticeWindow?.update(text: message, spokenWords: 999, force: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 7) { [weak self] in self?.noticeWindow?.hide() }
    }

    /// Start or stop listening from the menu bar: works without the global hotkey (and its Input Monitoring permission).
    @objc private func toggleListening() {
        if state == .listening { released() } else if state == .idle || state == .speaking { pressed() }
    }

    @objc private func openSettings() { settings.show() }

    private func speechProvider() -> SpeechProvider {
        if silent { return SilentSpeech(clock: clock) }
        if let c = ElevenLabsConfig.load() {
            let voice = ElevenLabsSpeech(config: c, clock: clock)
            voice.onNotice = { [weak self] message in self?.showNotice(message) }
            return voice
        }
        return SystemSpeech(clock: clock)   // no key: fall back to the local voice
    }

    private var screenSize: CGSize { NSScreen.main?.frame.size ?? CGSize(width: 1440, height: 900) }

    private func pressed() {
        guard ElevenLabsConfig.load() != nil else {
            // No key yet: listening would only fail at transcription, so open Settings instead.
            sounds.play(.error)
            settings.show()
            return
        }
        // A new question interrupts whatever is being drawn or said.
        generation += 1
        playback?.stop()
        playback = nil

        state = .listening
        sounds.play(.listenStart)
        levelTimer?.invalidate()
        levelTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.notch?.setLevel(self.mic.level)
        }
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
        levelTimer?.invalidate()
        levelTimer = nil
        sounds.play(.listenStop)
        guard mic.recordedSeconds > 0.4 else { state = .idle; return }
        state = .thinking
        let mine = generation
        let canvas = SIMD2<Float>(Float(screenSize.width), Float(screenSize.height))
        let shot = screenshot
        Task { @MainActor in
            do {
                guard let config = ElevenLabsConfig.load() else { throw EngineError("no ElevenLabs key: open Settings") }
                let question = try await ElevenLabsTranscriber(config: config).transcribe(wav: wav)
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
        let live = try LivePlayback(device: device, screen: screen, canvas: canvas, clock: clock, speech: speechProvider(), sounds: sounds)
        live.onNotice = { [weak self] message in self?.showNotice(message) }
        live.onWord = { [weak self] word in self?.notch?.speakWord(word) }
        live.onFinish = { [weak self] in
            guard let self, self.generation == mine else { return }
            self.playback?.hideOverlay()
            self.playback = nil
            self.state = .idle
        }
        if let shot = screenshot { live.setBackdrop(Backdrop(imageURL: shot, canvas: canvas)) }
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
