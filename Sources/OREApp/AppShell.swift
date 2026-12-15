import AppKit
import ImageIO
import Carbon.HIToolbox
import OREScene
import ORECursor
import ORERender
import ORESpatial
import OREAgent
import OREVoice
import QuartzCore
import SwiftUI

@MainActor
public enum AppShell {
    public static func run() {
        let app = NSApplication.shared
        let delegate = ShellDelegate()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    public static func testStopSharing() -> Bool {
        let suite = "ore.review.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { return false }
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = SettingsModel(cache: .shared, cursorDefaults: defaults)
        var stops = 0
        model.onScreenSharingStopped = { stops += 1 }
        model.sendScreenshotsSarvam = true
        guard stops == 0, SarvamPrivacy.sendScreenshots(environment: [:], defaults: defaults) else { return false }
        model.sendScreenshotsSarvam = false
        return stops == 1 && !SarvamPrivacy.sendScreenshots(environment: [:], defaults: defaults)
    }

    /// Exercises the real settings Paste action with a private pasteboard and an in-memory store.
    public static func testSettingsPaste() -> Bool {
        _ = NSApplication.shared
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        var saved: VoiceCredential?
        let model = SettingsModel(cache: CredentialCache(read: { saved }, write: { saved = $0 }, remove: { saved = nil }))
        model.pasteboard = pasteboard
        SettingsModel.installMenus()
        pasteboard.clearContents()
        pasteboard.setString("  sample-value\n", forType: .string)
        model.paste()
        model.save()
        guard saved?.key == "sample-value", model.draft.isEmpty else { return false }
        let field = KeyField.Field()
        field.onPaste = model.paste
        pasteboard.clearContents()
        pasteboard.setString(" second-value ", forType: .string)
        guard let key = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                         timestamp: 0, windowNumber: 0, context: nil, characters: "v",
                                         charactersIgnoringModifiers: "v", isARepeat: false, keyCode: 9) else { return false }
        let editPaste = NSApp.mainMenu?.item(withTitle: "Edit")?.submenu?.item(withTitle: "Paste")
        // A field that is not being edited must not take Command-V (the first key field used to answer every paste).
        let ignored = !field.performKeyEquivalent(with: key) && model.draft.isEmpty
        field.treatAsEditing = true
        return editPaste?.keyEquivalent == "v" && ignored && field.performKeyEquivalent(with: key) && model.draft == "second-value"
    }

    public static func testMotion() -> Bool {
        let layer = CALayer()
        ShellMotion.captionWord.apply(to: layer, reduceMotion: false)
        let caption = layer.animation(forKey: "ore.motion") as? CASpringAnimation
        ShellMotion.onboardingCard(0).apply(to: layer, reduceMotion: false)
        let first = layer.animation(forKey: "ore.motion") as? CAAnimationGroup
        ShellMotion.onboardingCard(2).apply(to: layer, reduceMotion: false)
        let third = layer.animation(forKey: "ore.motion") as? CAAnimationGroup
        ShellMotion.captionWord.apply(to: layer, reduceMotion: true)
        return caption?.keyPath == "transform.scale" && caption?.duration == 0.3
            && (third?.beginTime ?? 0) - (first?.beginTime ?? 0) >= 0.15 && third?.fillMode == .backwards
            && layer.animation(forKey: "ore.motion") == nil
    }
}

@MainActor
private final class ShellDelegate: NSObject, NSApplicationDelegate {
    private let hotkey = PushToTalk()
    private let microphone = Microphone()
    private let sounds = SoundPlayer()
    private lazy var sfx = SoundDirector(output: sounds, enabled: { [weak self] in self?.settings.soundEffects ?? true })
    private var agent = CodexAgent()
    private let settings = SettingsModel(cache: .shared)
    private let notch = NotchSurface()
    private lazy var notchDropdown = NotchDropdown(model: settings)
    private let caption = FloatingSurface()
    private var ink: LiveInk?
    private let companion = CompanionCursor()
    private let filler = FillerVoice()
    private lazy var spatial = SpatialSession()
    private var spatialHeld = false
    private let settingsWindow = PreferenceWindow(title: "ORE Settings")
    private let onboardingWindow = PreferenceWindow(title: "ORE Setup")
    private var statusItem: NSStatusItem?
    private var talkItem: NSMenuItem?
    private var permissionState = PermissionState(microphone: false, screenRecording: false, inputMonitoring: false)
    private var activity = NotchActivity.idle
    private var holdingShortcut = false
    /// Control+Option+Space: hold to talk, works with no permission at all.
    private let talkKey = GlobalHotKey(keyCode: kVK_Space, modifiers: controlKey | optionKey)
    /// Escape: registered only while a response is active, so it never steals Escape from other apps otherwise.
    private let escapeKey = GlobalHotKey(keyCode: kVK_Escape, modifiers: 0)
    /// Control+Option+D: hold to dictate, works with no permission (Control+Fn needs Input Monitoring).
    private let dictateKey = GlobalHotKey(keyCode: kVK_ANSI_D, modifiers: controlKey | optionKey)
    private var dictationSession = DictationSession()
    private var dictationTask: Task<Void, Never>?
    private let liveMic = LiveMicrophone()
    private var transcriber: RealtimeTranscriber?
    private var questionTranscriber: RealtimeTranscriber?   // non-nil while a question is being streamed
    private var learner: DictationCorrectionLearner?
    private var learnedNoticeID = UUID()
    private var dictationTarget: DictationTarget?
    private var permissionPoll: Timer?
    private var screen: NSScreen?
    private var capture: Task<CapturedDisplay?, Never>?
    private var screenText: Task<[ScreenTextBox], Never>?
    private var answer: Task<Void, Never>?
    private var playback: ReplyPlayback?
    private var geminiLiveSession: GeminiLiveSession?
    private var geminiLiveKey: String?
    private var geminiLiveCanvas: CGSize?
    private var geminiLiveReply: GeminiLiveReply?
    private var geminiLiveSentBytes = 0
    private var turnID = UUID()
    private let pills = NextStepPills()
    private let photo = PhotoCard()
    private var pendingReference: Reference?
    private var suggestions: [String] = []
    private var lastQuestion = ""
    private var onboardingPresentation = UUID()

    func applicationDidFinishLaunching(_ notification: Notification) {
        StageBuilder.holdOnlyCutaways = true
        MotionInference.enabled = true
        StageBuilder.frameless = true   // the model floats on the screen, no window card
        StageBuilder.maxLabels = 5      // Clicky names 1 to 5 parts per model (decoded recordings)
        companion.onDeparture = { [weak self] in
            guard let self, self.settings.soundEffects else { return }
            self.sounds.play(.whoosh)
        }
        companion.keepVisible()
        notchDropdown.start(suppressed: { [weak self] in self?.activity != .idle })
        SettingsModel.installMenus()
        settings.onScreenSharingStopped = { [weak self] in self?.ink?.stopDisplayFeed() }
        settings.onCursorColorChange = { [weak self] choice in
            self?.companion.colorChoice = choice
            self?.ink?.cursorColorChanged()
        }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let icon = ReferenceStyle.menuIcon?.copy() as? NSImage {
            icon.size = NSSize(width: 18, height: 18)
            icon.isTemplate = true
            item.button?.image = icon
        } else {
            item.button?.title = "ORE"
        }
        item.button?.setAccessibilityLabel("ORE")
        let menu = NSMenu()
        let talk = NSMenuItem(title: "Start listening", action: #selector(toggleListening), keyEquivalent: "")
        talk.target = self
        menu.addItem(talk)
        talkItem = talk
        let forget = menu.addItem(withTitle: "Forget our chat", action: #selector(forgetConversation), keyEquivalent: "")
        forget.target = self
        let preferences = menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        preferences.target = self
        let permissions = menu.addItem(withTitle: "Permissions…", action: #selector(openOnboarding), keyEquivalent: "")
        permissions.target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit ORE", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        item.menu = menu
        statusItem = item

        hotkey.onEvent = { [weak self] event in
            switch event {
            case .pressed: self?.beginListening(shortcut: true)
            case .released:
                if self?.holdingShortcut == true { self?.endListening() }
            }
        }
        talkKey.onPressed = { [weak self] in self?.beginListening(shortcut: true) }
        talkKey.onReleased = { [weak self] in if self?.holdingShortcut == true { self?.endListening() } }
        talkKey.register()
        hotkey.onDictation = { [weak self] event in self?.dictationEvent(event == .pressed ? .press : .release) }
        dictateKey.onPressed = { [weak self] in self?.dictationEvent(.press) }
        dictateKey.onReleased = { [weak self] in self?.dictationEvent(.release) }
        dictateKey.register()
        escapeKey.onPressed = { [weak self] in self?.dismissResponse() }
        // The bare Control+Option chord needs Input Monitoring. Check again every few seconds so it starts working as soon
        // as it is granted, without a restart.
        permissionPoll = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            guard let self, !self.permissionState.inputMonitoring else { return }
            self.refreshPermissions()
        }
        microphone.onLevel = { [weak self] level in
            guard let self, self.activity == .listening else { return }
            self.updateNotch(level: level)
        }
        refreshPermissions()
        if !canTalk { openOnboarding() }
        warmUpModel()
    }

    /// Starts the model connection now, so the first question does not pay for process start and handshake.
    /// Settings can change the provider at any time: the next question uses the new one, with the same memory.
    private func refreshAgent() {
        guard AgentProviders.kind(defaults: .standard) != agent.providerKind else { return }
        agent.stop()
        agent = CodexAgent(memory: agent.memory)
    }

    private func warmUpModel() {
        guard !settings.geminiLiveEnabled else { return }
        refreshAgent()
        let canvas = LiveInk.fit((screen ?? NSScreen.main ?? NSScreen.screens[0]).frame.size)
        Task { [agent] in try? await agent.warmUp(canvas: canvas) }
    }

    func applicationDidBecomeActive(_ notification: Notification) { refreshPermissions() }

    func applicationWillTerminate(_ notification: Notification) {
        cancelTurn()
        cancelQuestionCapture()
        closeGeminiLive()
    }

    /// Clears the assistant's memory of earlier calls (it is kept on disk so follow-ups work across restarts).
    @objc private func forgetConversation() {
        if geminiLiveReply != nil { dismissResponse() }
        closeGeminiLive()
        agent.memory.clear()
    }

    @objc private func openSettings() {
        settings.open()
        settingsWindow.show(SettingsView(model: settings))
    }

    @objc private func openOnboarding() {
        refreshPermissions()
        if !onboardingWindow.isVisible { onboardingPresentation = UUID() }
        onboardingWindow.show(onboardingView())
    }

    private func refreshPermissions() {
        let current = PermissionState.current()
        permissionState = current
        hotkey.updateMonitoring(globalEnabled: current.inputMonitoring)
        if onboardingWindow.isVisible { onboardingWindow.update(onboardingView()) }
    }

    private func onboardingView() -> some View {
        OnboardingView(permissions: permissionState, request: { [weak self] permission in
            Task { @MainActor in
                await permission.request()
                self?.refreshPermissions()
            }
        }, openSettings: { permission in permission.openSettings() }, refresh: { [weak self] in
            self?.refreshPermissions()
        }, proceed: { [weak self] in
            guard let self, self.canTalk else { return }
            self.onboardingWindow.hide()
            if self.settings.geminiLiveEnabled ? GeminiKey.resolve() == nil : CredentialCache.shared.config() == nil { self.openSettings() }
        }, animated: true, requiresScreenRecording: !settings.geminiLiveEnabled)
        .id(onboardingPresentation)
    }

    @objc private func toggleListening() {
        if activity == .listening { endListening() }
        else { beginListening(shortcut: false) }
    }

    private func beginListening(shortcut: Bool) {
        guard activity != .listening, activity != .dictating else { return }
        refreshPermissions()
        guard canTalk else { openOnboarding(); return }
        if settings.geminiLiveEnabled {
            beginGeminiLive(shortcut: shortcut)
            return
        }
        closeGeminiLive()
        guard CredentialCache.shared.config() != nil else { openSettings(); return }
        clearDrawing(.rub)   // a new question wipes the previous drawing, like rubbing the board
        cancelTurn()
        caption.hide()
        screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        do {
            try startQuestionCapture()
            holdingShortcut = shortcut
            changeActivity(.listening)
            sounds.play(.listenStart)
            ElevenLabsClient.warmConnection()   // the first sentence's request finds the connection already open
            if shortcut { spatial.begin(); spatialHeld = true }
            if let screen {
                StageBuilder.backdropLuminance = nil
                StageBuilder.backdropTiles = nil   // never decide this answer's backing from the last screen
                let shot = Task { try? await CapturedDisplay.capture(screen) }
                capture = shot
                let canvas = LiveInk.fit(screen.frame.size)
                // How bright is the screen the drawing will sit on? Labels, and a backing behind a dark model, follow it.
                Task.detached(priority: .userInitiated) {
                    guard let file = await shot.value, let tone = ScreenTone.luminance(file: file.image.url) else { return }
                    // Tiles of the screen: the backing follows what is under the model, the labels the pixels under each label.
                    let tiles = CGImageSourceCreateWithURL(file.image.url as CFURL, nil)
                        .flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) }.flatMap(BackdropTiles.init(image:))
                    await MainActor.run { StageBuilder.backdropLuminance = tone; StageBuilder.backdropTiles = tiles }
                }
                // Find the real text on the screenshot while the person speaks, so marks can snap onto it.
                screenText = Task.detached(priority: .userInitiated) {
                    guard let file = await shot.value else { return [] }
                    return withExtendedLifetime(file) { ScreenText.recognize(file: file.image.url, canvas: canvas) }
                }
            }
        } catch {
            showNotice("The microphone could not start.")
        }
    }

    private func endListening() {
        guard activity == .listening else { return }
        holdingShortcut = false
        if let geminiLiveReply {
            let pcm = liveMic.stop()
            liveMic.onChunk = nil
            liveMic.onLevel = nil
            caption.hide()
            if pcm.count < QuestionTranscription.minimumPCMBytes {
                cancelTurn()
                changeActivity(.idle)
                return
            }
            sounds.play(.listenEnd)
            changeActivity(.thinking)
            // Key-up may reach the main queue before callbacks for the last captured samples.
            if pcm.count > geminiLiveSentBytes {
                geminiLiveSession?.appendMicrophone(Data(pcm.dropFirst(geminiLiveSentBytes)))
            }
            guard self.geminiLiveReply === geminiLiveReply else { return }
            geminiLiveSession?.endAudio()
            return
        }
        let microphoneAudio: QuestionInput?
        do { microphoneAudio = try finishQuestionCapture() }
        catch { showNotice("The recording could not be read."); return }
        sounds.play(.listenEnd)
        guard let microphoneAudio, let config = CredentialCache.shared.config() else {
            // Too little sound arrived: say so instead of letting the notch vanish (a tap instead of a hold, or a muted or blocked microphone).
            FileHandle.standardError.write(Data("listen: no usable audio (needs at least \(QuestionTranscription.minimumPCMBytes) bytes)\n".utf8))
            showNotice("I didn't hear anything. Hold the keys while you speak, and check Microphone access.")
            return
        }

        let clock = TurnClock()   // keyUp: every later mark of this turn is measured from here
        clock.mark(.keyUp)
        let screenshot = capture
        capture = nil
        let textBoxes = screenText
        screenText = nil
        // Keys up: finish the pointer gesture now (so its trail fades), but let the crop and element lookup run while the
        // speech is transcribed.
        let spatialTask: Task<SpatialQuestion?, Never>? = spatialHeld ? Task { @MainActor [spatial] in await spatial.end() } : nil
        spatialHeld = false
        runTurn(.voice(microphoneAudio), config: config, screenshot: screenshot, spatialTask: spatialTask, textBoxes: textBoxes, clock: clock)
    }

    /// Asks a question that is already text (a tapped next-step pill) as if it had been spoken: no microphone, no transcription.
    private func ask(_ question: String) {
        if settings.geminiLiveEnabled {
            beginGeminiLive(shortcut: false, question: question)
            return
        }
        closeGeminiLive()
        guard let config = CredentialCache.shared.config() else { openSettings(); return }
        clearDrawing(.rub)
        cancelTurn()
        caption.hide()
        screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        let capturing = screen.map { screen in Task { try? await CapturedDisplay.capture(screen) } }
        let clock = TurnClock()
        clock.mark(.keyUp)
        runTurn(.text(question), config: config, screenshot: capturing, spatialTask: nil, clock: clock)
    }

    /// Everything after the question source is known: reply playback, live ink, and the answer task.
    private func runTurn(_ source: QuestionSource<QuestionInput>, config: ElevenLabsConfig, screenshot: Task<CapturedDisplay?, Never>?,
                         spatialTask: Task<SpatialQuestion?, Never>?, textBoxes: Task<[ScreenTextBox], Never>? = nil,
                         clock: TurnClock = TurnClock()) {
        refreshAgent()
        changeActivity(.thinking)
        let id = turnID
        suggestions = []
        let reply = ReplyPlayback(config: config)
        playback = reply
        reply.onCaption = { [weak self] text, word in
            guard let self, self.turnID == id else { return }
            self.changeActivity(.speaking)
            self.updateCaption(text, word: word)
        }
        reply.onLevel = { [weak self] level in
            guard let self, self.turnID == id, self.activity == .speaking else { return }
            self.updateNotch(level: level)
        }
        reply.onFinish = { [weak self] in
            guard let self, self.turnID == id else { return }
            self.sounds.play(.done)
            self.ink?.speechEnded()   // the drawing stays until Escape or the next question
            self.showPills()
            self.caption.hide()
            self.playback = nil
            self.changeActivity(.idle)
        }
        reply.onFailure = { [weak self] _ in
            if self?.turnID == id { self?.showNotice("The voice response could not play.") }
        }
        let liveScreen = screen ?? NSScreen.main ?? NSScreen.screens[0]
        let ink = LiveInk(screen: liveScreen, companion: companion)
        self.ink = ink
        if agent.providerKind == .sarvam { ink.startDisplayFeed() }
        sfx.reset()
        ink.onScene = { [weak self] scene in self?.sfx.setScore(SoundScore(scene: scene)) }
        ink.onClock = { [weak self] time in self?.sfx.tick(time) }
        ink.onActivity = { [weak self] kind in
            self?.sounds.setLoop(kind == .pen ? .penPaperLoop : kind == .marker ? .markerBoardLoop : nil)
        }
        reply.onLineStarted = { [weak self] index, at in clock.mark(.firstAudio); self?.filler.stop(); ink.lineStarted(index, at: at) }
        ink.onFirstInk = { clock.mark(.firstInk) }
        reply.onPlayback = { ink.playback($0, position: $1, finished: $2) }
        reply.onLineSkipped = { ink.lineSkipped($0) }
        reply.onLineDuration = { index, seconds in ink.lineDuration(index, seconds: seconds) }
        // Picture first, then voice: each sentence waits for its drawing to land.
        reply.holdForDrawing()
        ink.onBeatVisible = { [weak reply] in reply?.drawingVisible(beat: $0) }
        let canvas = ink.canvas
        if let textBoxes {
            Task { @MainActor in ink.setScreenText(await textBoxes.value) }
        } else if let screenshot {
            Task { @MainActor in
                guard let capture = await screenshot.value else { return }
                ink.setScreenText(await ScreenText.recognizeInBackground(file: capture.image.url, canvas: canvas))
            }
        }
        answer = Task { [weak self, reply] in
            do {
                let question = try await source.resolve { try await $0.transcribe(config: config) }
                try Task.checkCancellation()
                guard let self, self.turnID == id else { screenshot?.cancel(); return }
                clock.mark(.sttCommit)
                guard !question.isEmpty else { self.cancelTurn(); self.changeActivity(.idle); return }
                let screenshotFile = await screenshot?.value
                defer { withExtendedLifetime(screenshotFile) {} }
                self.lastQuestion = question
                FileHandle.standardError.write(Data("turn: question \"\(question.prefix(80))\", screenshot \(screenshotFile == nil ? "NOT captured (check Screen Recording permission)" : "captured")\n".utf8))
                let spatialQuestion = await spatialTask?.value
                let turn = SpatialTurnInput(spoken: question, spatial: spatialQuestion)
                defer { withExtendedLifetime(turn) {} }
                let terms = ScreenSnap.searchTerms(question)
                var target: CGRect?
                if let terms, let boxes = await textBoxes?.value {
                    target = ScreenSnap.uniqueMatch(terms, boxes: boxes)
                }
                let plan = target == nil ? await self.agent.plan(question, spatial: turn.context != nil) : PrismRouter.Decision(medium: .point)
                try Task.checkCancellation()
                let lookup = turn.context == nil && terms == nil && plan.needsReference
                let reference = await ReferenceLookup.fetch(for: lookup ? question : "")
                try Task.checkCancellation()
                await MainActor.run {
                    self.pendingReference = reference?.image == nil ? nil : reference
                    StageBuilder.centerX = self.pendingReference == nil ? 0.5 : 0.64
                }
                try Task.checkCancellation()
                var input = screenshotFile
                if self.agent.providerKind == .sarvam, self.turnID == id {
                    ink.reviewSubject = question
                    // Pointer crops and OCR matches belong to the original listening frame.
                    if turn.context == nil, terms == nil, let current = await ink.currentDisplay() {
                        input = current
                    }
                }
                try Task.checkCancellation()
                defer { withExtendedLifetime(input) {} }
                try await self.agent.answer(question, canvas: canvas, screenshots: input.map { [$0.image] } ?? [],
                                            spatialContext: turn.context, localTarget: target, plan: plan, extraImages: turn.attachments,
                                            queue: reply.sentences, clock: clock) { event in
                    if case let .beatDone(beatID, beat) = event {
                        let (drawn, tips) = NextSteps.split(beat)   // suggestions are pills, not ink
                        DispatchQueue.main.async { MainActor.assumeIsolated {
                            ink.add(beatID, drawn)
                            if self.turnID == id, let reference = self.pendingReference, drawn.marks.contains(where: { $0.kind == "stage3d" }),
                               let display = self.screen ?? NSScreen.main {
                                self.pendingReference = nil
                                self.photo.show(reference, on: display)
                            }
                            if self.turnID == id { self.suggestions = NextSteps.merged(self.suggestions, tips) }
                        } }
                    }
                }
                if self.turnID == id { reply.finishStream() }
            } catch is CancellationError {
                screenshot?.cancel()
            } catch {
                screenshot?.cancel()
                if self?.turnID == id {
                    // Say what went wrong when the provider can (a missing key, a quota, a bad request), not a bare "try again".
                    let reason = (error as? LocalizedError)?.errorDescription.map { String($0.prefix(150)) }
                    self?.showNotice(reason ?? "The question could not be answered. Try again.")
                }
            }
        }
    }

    // MARK: Gemini Live

    private var canTalk: Bool {
        settings.geminiLiveEnabled ? permissionState.microphone : permissionState.canContinue
    }

    private func beginGeminiLive(shortcut: Bool, question: String? = nil) {
        guard let key = GeminiKey.resolve() else { openSettings(); return }
        clearDrawing(.rub)
        cancelTurn()
        caption.hide()
        guard let display = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else { return }
        screen = display
        let ink = LiveInk(screen: display, companion: companion)
        self.ink = ink
        let memory = agent.memory
        if geminiLiveKey != key || geminiLiveCanvas != ink.canvas {
            closeGeminiLive()
            let canvas = ink.canvas
            geminiLiveSession = GeminiLiveSession(apiKey: key) {
                GeminiLiveReply.instructions(canvas: canvas, history: memory.promptBlock())
            }
            geminiLiveKey = key
            geminiLiveCanvas = canvas
        }
        guard let session = geminiLiveSession else { return }
        let reply = GeminiLiveReply(ink: ink, memory: memory, typedQuestion: question)
        geminiLiveReply = reply
        geminiLiveSentBytes = 0
        reply.onListeningCaption = { [weak self] text in
            guard let self, self.activity == .listening || self.activity == .thinking else { return }
            self.updateCaption(text, word: nil)
        }
        reply.onSpeaking = { [weak self] in
            self?.caption.hide()
            self?.changeActivity(.speaking)
        }
        reply.onCaption = { [weak self] in self?.updateCaption($0, word: nil) }
        reply.onLevel = { [weak self] level in
            if self?.activity == .speaking { self?.updateNotch(level: level) }
        }
        reply.onFinish = { [weak self, weak reply] in
            guard let self else { return }
            self.geminiLiveReply = nil
            self.suggestions = reply?.suggestions ?? []
            self.caption.hide()
            self.changeActivity(.idle)
            self.sounds.play(.done)
            self.showPills()
        }
        reply.onInterruption = { [weak self] in self?.dismissResponse() }
        reply.onFailure = { [weak self] in self?.showNotice($0.localizedDescription) }
        session.onEvent = { [weak reply] in reply?.receive($0) }
        session.onDraw = { [weak reply] in reply?.accept($0, jsonl: $1, at: $2) ?? false }

        if let question {
            changeActivity(.thinking)
            session.sendText(question)
            return
        }
        liveMic.onChunk = { [weak self, weak session, weak reply] pcm in
            DispatchQueue.main.async {
                guard let self, let reply, self.geminiLiveReply === reply, self.activity == .listening else { return }
                self.geminiLiveSentBytes += pcm.count
                session?.appendMicrophone(pcm)
            }
        }
        liveMic.onLevel = { [weak self, weak reply] level in
            DispatchQueue.main.async {
                guard let reply, self?.geminiLiveReply === reply, self?.activity == .listening else { return }
                self?.updateNotch(level: level)
            }
        }
        do {
            try liveMic.start()
            holdingShortcut = shortcut
            changeActivity(.listening)
            sounds.play(.listenStart)
            session.beginAudio()
        } catch {
            showNotice("The microphone could not start.")
        }
    }

    private func closeGeminiLive() {
        geminiLiveSession?.close()
        geminiLiveSession = nil
        geminiLiveKey = nil
        geminiLiveCanvas = nil
    }

    // MARK: Question capture (streaming, with the recorder as fallback)

    /// Streams the held question through the realtime transcriber; if the live microphone cannot start, records a WAV instead.
    private func startQuestionCapture() throws {
        if let config = CredentialCache.shared.config() {
            let stream = RealtimeTranscriber(config: .init(apiKey: config.apiKey))
            stream.connect()
            liveMic.onChunk = { [weak stream] data in stream?.send(pcm: data) }
            liveMic.onLevel = { [weak self] level in
                DispatchQueue.main.async { if self?.activity == .listening { self?.updateNotch(level: level) } }
            }
            do { try liveMic.start(); questionTranscriber = stream; return }
            catch { stream.cancel() }
        }
        try microphone.start()
    }

    private func finishQuestionCapture() throws -> QuestionInput? {
        guard let stream = questionTranscriber else { return try microphone.finish().map { .recorded($0) } }
        questionTranscriber = nil
        let pcm = liveMic.stop()
        guard pcm.count >= QuestionTranscription.minimumPCMBytes else { stream.cancel(); return nil }
        return .streamed(pcm: pcm, transcriber: stream)
    }

    private func cancelQuestionCapture() {
        microphone.cancel()
        guard let stream = questionTranscriber else { return }
        questionTranscriber = nil
        liveMic.stop()
        stream.cancel()
    }

    private func cancelTurn(_ caller: Int = #line) {
        if answer != nil || playback != nil { FileHandle.standardError.write(Data("turn: cancelled (AppShell.swift:\(caller))\n".utf8)) }
        if geminiLiveReply != nil {
            geminiLiveReply = nil
            liveMic.stop()
            liveMic.onChunk = nil
            liveMic.onLevel = nil
            holdingShortcut = false
            geminiLiveSession?.onEvent = nil
            geminiLiveSession?.onDraw = nil
            geminiLiveSession?.interrupt()
        }
        turnID = UUID()
        suggestions = []
        pills.hide()
        photo.hide()
        pendingReference = nil
        capture?.cancel()
        capture = nil
        screenText?.cancel()
        screenText = nil
        if let answer {
            answer.cancel()
            // A successful answer leaves its warm connection available to the next question.
            if activity == .thinking || activity == .speaking { agent.stop(); warmUpModel() }
        }
        answer = nil
        filler.stop()
        playback?.stop()
        playback = nil
        ink?.stop()
        ink = nil
        if spatialHeld { spatial.cancel(); spatialHeld = false }
    }

    private func changeActivity(_ activity: NotchActivity) {
        guard activity != self.activity else { return }
        if settings.soundEffects && self.activity == .thinking && activity == .speaking { sounds.play(.notchOpen) }
        self.activity = activity
        switch activity {
        case .listening, .dictating: companion.setActivity(.listening)
        case .thinking: companion.setActivity(.thinking)
        case .speaking: companion.setActivity(.speaking)
        case .idle: companion.setActivity(.idle)
        }
        talkItem?.title = activity == .listening ? "Stop listening" : "Start listening"
        // Escape stays claimed while a drawing is on screen (it stays until Escape), not only while a response runs.
        if activity == .idle { notch.hide(); if ink?.isVisible != true { escapeKey.unregister() } }
        else { escapeKey.register(); updateNotch(level: 0) }
    }

    // MARK: Dictation

    private func dictationEvent(_ event: DictationSession.Event) {
        for action in dictationSession.handle(event, at: CACurrentMediaTime()) {
            switch action {
            case .start: startDictation()
            case .finish:
                // Keep recording for a moment: letting go just after the last word must not clip it.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.completeDictation() }
            case .discard: discardDictation()
            }
        }
    }

    /// Keys down: remember the focused field, open the stream, and start recording.
    private func startDictation() {
        refreshPermissions()
        guard permissionState.microphone else { dictationSession = DictationSession(); openOnboarding(); return }
        guard let config = CredentialCache.shared.config() else { dictationSession = DictationSession(); openSettings(); return }
        clearDrawing(.rub)
        cancelTurn()
        caption.hide()
        screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        dictationTarget = TextInserter.captureTarget()
        let transcriber = RealtimeTranscriber(config: .init(apiKey: config.apiKey))
        transcriber.connect()
        self.transcriber = transcriber
        liveMic.onChunk = { [weak transcriber] data in transcriber?.send(pcm: data) }
        liveMic.onLevel = { [weak self] level in
            DispatchQueue.main.async { if self?.activity == .dictating { self?.updateNotch(level: level) } }
        }
        do {
            try liveMic.start()
            changeActivity(.dictating)
            sounds.play(.listenStart)
        } catch {
            transcriber.cancel(); self.transcriber = nil
            dictationSession = DictationSession()
            showNotice("The microphone could not start.")
        }
    }

    private func discardDictation() {
        liveMic.stop()
        transcriber?.cancel(); transcriber = nil
        dictationTarget = nil
        if activity == .dictating { changeActivity(.idle) }
    }

    /// Keys up (or the second press of hands-free): finish the utterance and type it.
    private func completeDictation() {
        guard activity == .dictating, let transcriber, let config = CredentialCache.shared.config() else { return }
        let pcm = liveMic.stop()
        let target = dictationTarget
        self.transcriber = nil
        dictationTarget = nil
        sounds.play(.listenEnd)
        changeActivity(.thinking)
        let id = turnID
        dictationTask = Task { [weak self] in
            // The stream has already heard almost everything: only the tail is left. If the stream failed, upload the recording.
            var text = await transcriber.finish()
            if (text ?? "").isEmpty, pcm.count > 16_000 {
                text = try? await ElevenLabsClient.transcribe(LiveMicrophone.wav(fromPCM: pcm), config: config)
            }
            guard !Task.isCancelled, let self, self.turnID == id else { return }
            guard let prepared = DictationText.prepare(text ?? "", replacing: DictationDictionary.shared.entries), let target else { self.changeActivity(.idle); return }
            switch TextInserter.insert(prepared, into: target) {
            case .typed(let verified):
                self.sounds.play(.done)
                self.changeActivity(.idle)
                self.watchForCorrections(prepared, in: target)
                if verified == false { self.showNotice("Typed, but it may not have landed. It is on your clipboard too.", sound: false) }
            case .copied(let reason):
                self.showNotice("Copied to your clipboard. Press ⌘V to paste (\(reason)).", sound: false)
            case .refusedSecureField:
                self.showNotice("That is a password field, so nothing was typed.")
            }
        }
    }

    /// Watches the field for about 20 seconds; a single word the person fixes is added to the dictionary.
    private func watchForCorrections(_ typed: String, in target: DictationTarget) {
        learner?.stop()
        learner = DictationCorrectionLearner(dictated: typed, target: target) { [weak self] word in
            self?.showLearned(word)
        }
        learner?.start()
    }

    private func showLearned(_ word: String) {
        guard activity == .idle else { return }   // never talk over a question or a dictation in progress
        let id = UUID()
        learnedNoticeID = id
        updateCaption("Learned: \(word)", word: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            if self?.learnedNoticeID == id, self?.activity == .idle { self?.caption.hide() }
        }
    }

    /// Clears the drawing with an animation: peel (Escape, like a sticky note) or rub (a new question, like wiping the board).
    private func clearDrawing(_ style: InkOverlayWindow.DismissStyle) {
        photo.hide()
        guard let ink else { return }
        self.ink = nil
        if ink.isVisible {
            ink.dismiss(style)
            sounds.play(style == .peel ? .stickyPeel : .boardRub)
        } else {
            ink.stop()
        }
        sounds.setLoop(nil)
        sfx.reset()
        if activity == .idle { escapeKey.unregister() }
    }

    /// Escape: stop listening or speaking, peel the drawing off, and clear the cursor, captions and notch.
    private func dismissResponse() {
        cancelQuestionCapture()
        holdingShortcut = false
        dictationEvent(.escape)
        dictationTask?.cancel()
        clearDrawing(.peel)
        cancelTurn()
        caption.hide()
        changeActivity(.idle)
    }

    /// After the speech ends, while the drawing is still up: three follow-up pills and Clear beside the notch.
    private func showPills() {
        guard ink?.isVisible == true, let screen = screen ?? NSScreen.main else { return }
        if suggestions.isEmpty { suggestions = NextSteps.fallback(for: lastQuestion) }
        pills.show(suggestions, on: screen, pick: { [weak self] in self?.ask($0) }, clear: { [weak self] in self?.dismissResponse() })
    }

    private func updateNotch(level: Float) {
        if activity == .listening { companion.setMicrophone(level) }
        guard let screen = screen ?? NSScreen.main else { return }
        notch.show(activity, level: level, on: screen)
    }

    private func updateCaption(_ text: String, word: Int?) {
        guard let screen = screen ?? NSScreen.main else { return }
        caption.show(CaptionView(text: text, word: word, animated: true).frame(maxWidth: min(700, screen.visibleFrame.width - 36)),
                     screen: screen)
    }

    private func showNotice(_ text: String, sound: Bool = true) {
        cancelTurn()
        changeActivity(.idle)
        if sound { sounds.play(.error) }
        updateCaption(text, word: nil)
    }
}

@MainActor
private final class PreferenceWindow {
    private let window: NSWindow
    private let view = NSHostingView(rootView: AnyView(EmptyView()))
    var isVisible: Bool { window.isVisible }

    init(title: String) {
        window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = title
        window.contentView = view
        window.isReleasedWhenClosed = false
    }

    func show(_ content: some View) {
        update(content)
        if !isVisible { window.center() }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func update(_ content: some View) {
        view.rootView = AnyView(content)
        window.setContentSize(view.fittingSize)
    }

    func hide() { window.orderOut(nil) }
}

@MainActor
private final class FloatingSurface {
    private let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
    private let view = NSHostingView(rootView: AnyView(EmptyView()))

    init() {
        view.wantsLayer = true
        panel.contentView = view
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isExcludedFromWindowsMenu = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.level = .screenSaver
    }

    /// The caption keeps one spot for a whole answer: its bottom edge stays put, it is only ever as tall as the tallest it has been, and
    /// it grows upward. Letting each word re-fit the panel made the caption jump down and up as lines wrapped.
    private var tallest: CGFloat = 0

    func show(_ content: some View, screen: NSScreen) {
        view.rootView = AnyView(content)
        let size = view.fittingSize
        tallest = panel.isVisible ? max(tallest, size.height) : size.height
        let frame = screen.visibleFrame
        let bounds = CGRect(x: frame.midX - size.width / 2, y: frame.minY + max(54, frame.height * 0.07), width: size.width, height: tallest)
        if panel.frame != bounds { panel.setFrame(bounds, display: true) }
        if !panel.isVisible { panel.orderFrontRegardless() }
    }

    func hide() { panel.orderOut(nil); tallest = 0 }
}
