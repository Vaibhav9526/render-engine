import AppKit
import OREAgent
import ORECursor
import OREVoice

/// Runs one typed question through the whole chain without a microphone: the model, the voice and the live drawing.
/// `ore ask "how does a lever work"`. Uses ELEVENLABS_API_KEY (or the saved key) and the local Codex CLI.
public enum AskRunner {
    @MainActor
    public static func run(question: String) async -> Int32 {
        guard let config = CredentialCache.shared.config() else { print("No ElevenLabs key: set ELEVENLABS_API_KEY."); return 2 }
        let screen = NSScreen.main ?? NSScreen.screens[0]
        let companion = CompanionCursor()
        let ink = LiveInk(screen: screen, companion: companion)
        let reply = ReplyPlayback(config: config)
        let agent = CodexAgent()
        // ORE_PREWARM=1 starts the model connection before the question, as the app does at launch (the clock starts after).
        if ProcessInfo.processInfo.environment["ORE_PREWARM"] == "1" { try? await agent.start() }
        let started = CACurrentMediaTime()
        companion.setActivity(.thinking)
        var firstSound: Double?
        var beats = 0
        var firstBeatAt: Double?
        var failure: String?

        reply.onLineStarted = { index, at in
            companion.setActivity(.speaking)
            if firstSound == nil { firstSound = at - started }
            ink.lineStarted(index, at: at)
        }
        reply.onLineDuration = { index, seconds in ink.lineDuration(index, seconds: seconds) }
        reply.onFailure = { failure = "\($0)" }

        let finished: Void = await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            var resumed = false
            func finish() { if !resumed { resumed = true; done.resume() } }
            reply.onFinish = { finish() }
            reply.onFailure = { failure = "\($0)"; finish() }
            Task { @MainActor in
                do {
                    try await agent.answer(question, canvas: ink.canvas, queue: reply.sentences) { event in
                        if case let .beatDone(id, beat) = event {
                            DispatchQueue.main.async {
                                MainActor.assumeIsolated {
                                    beats += 1
                                    if firstBeatAt == nil { firstBeatAt = CACurrentMediaTime() - started }
                                    ink.add(id, beat)
                                }
                            }
                        }
                    }
                    reply.finishStream()
                } catch {
                    failure = "\(error)"
                    finish()
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 120) { failure = failure ?? "timed out after 120 s"; finish() }
        }
        _ = finished
        ink.speechEnded()
        companion.setActivity(.idle)
        ink.finish(linger: 2.0)
        try? await Task.sleep(nanoseconds: 2_300_000_000)
        func ms(_ v: Double?) -> String { v.map { String(format: "%.0f ms", $0 * 1000) } ?? "never" }
        print("question to first drawn beat: \(ms(firstBeatAt)); question to first sound: \(ms(firstSound)); beats drawn: \(beats)")
        if let error = ink.lastError { print("drawing error: \(error)") }
        if let failure { print("failed: \(failure)"); return 1 }
        return 0
    }

    /// `ore filler-check`: prepares the acknowledgement phrases (cached on disk), then plays one. Spends a few credits the first time.
    @MainActor
    public static func checkFiller() async -> Int32 {
        guard let config = CredentialCache.shared.config() else { print("No ElevenLabs key: set ELEVENLABS_API_KEY."); return 2 }
        let filler = FillerVoice()
        let t0 = CACurrentMediaTime()
        filler.prepare(config: config)
        var waited = 0.0
        while !filler.isReady, waited < 40 { try? await Task.sleep(nanoseconds: 100_000_000); waited += 0.1 }
        print(filler.isReady ? String(format: "ready after %.1f s (cached files reused on later runs)", CACurrentMediaTime() - t0) : "not ready after 40 s")
        guard filler.isReady else { return 1 }
        let t1 = CACurrentMediaTime()
        filler.play()
        try? await Task.sleep(nanoseconds: 2_500_000_000)
        filler.stop()
        print(String(format: "played one phrase (started within %.0f ms of the call)", (CACurrentMediaTime() - t1 - 2.5) * 1000 + 0))
        return 0
    }
}
