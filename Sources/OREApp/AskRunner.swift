import AppKit
import OREAgent
import OREVoice

/// Runs one typed question through the whole chain without a microphone: the model, the voice and the live drawing.
/// `ore ask "how does a lever work"`. Uses ELEVENLABS_API_KEY (or the saved key) and the local Codex CLI.
public enum AskRunner {
    @MainActor
    public static func run(question: String) async -> Int32 {
        guard let config = CredentialCache.shared.config() else { print("No ElevenLabs key: set ELEVENLABS_API_KEY."); return 2 }
        let screen = NSScreen.main ?? NSScreen.screens[0]
        let ink = LiveInk(screen: screen)
        let reply = ReplyPlayback(config: config)
        let started = CACurrentMediaTime()
        var firstSound: Double?
        var beats = 0
        var firstBeatAt: Double?
        var failure: String?

        reply.onLineStarted = { index, at in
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
                    try await CodexAgent().answer(question, canvas: ink.canvas, queue: reply.sentences) { event in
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
        ink.finish(linger: 2.0)
        try? await Task.sleep(nanoseconds: 2_300_000_000)
        func ms(_ v: Double?) -> String { v.map { String(format: "%.0f ms", $0 * 1000) } ?? "never" }
        print("question to first drawn beat: \(ms(firstBeatAt)); question to first sound: \(ms(firstSound)); beats drawn: \(beats)")
        if let error = ink.lastError { print("drawing error: \(error)") }
        if let failure { print("failed: \(failure)"); return 1 }
        return 0
    }
}
