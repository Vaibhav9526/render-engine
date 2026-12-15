import AppKit
import OREAgent
import ORECursor
import OREVoice

/// Runs one typed question through the whole chain without a microphone: the model, the voice and the live drawing.
/// `ore ask "how does a lever work"`. Uses ELEVENLABS_API_KEY (or the saved key) and the local Codex CLI.
public enum AskRunner {
    /// Pulls `--image <file>` pairs (at most 3) out of the arguments; the rest is the question.
    public static func splitImages(_ arguments: [String]) -> (question: String, images: [URL]) {
        var words: [String] = [], images: [URL] = []
        var index = 0
        while index < arguments.count {
            if arguments[index] == "--image", index + 1 < arguments.count {
                if images.count < ReferenceResearch.maxImages { images.append(URL(fileURLWithPath: (arguments[index + 1] as NSString).expandingTildeInPath)) }
                index += 2
            } else { words.append(arguments[index]); index += 1 }
        }
        return (words.joined(separator: " "), images)
    }

    @MainActor
    public static func run(question: String, referenceImages: [URL] = []) async -> Int32 {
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
        var firstLanding: Double?
        var failure: String?

        reply.onLineStarted = { index, at in
            companion.setActivity(.speaking)
            if firstSound == nil { firstSound = at - started }
            ink.lineStarted(index, at: at)
        }
        reply.onPlayback = { ink.playback($0, position: $1, finished: $2) }
        reply.onLineSkipped = { ink.lineSkipped($0) }
        reply.onLineDuration = { index, seconds in ink.lineDuration(index, seconds: seconds) }
        reply.holdForDrawing()
        ink.onBeatVisible = { [weak reply] id in
            if firstLanding == nil { firstLanding = CACurrentMediaTime() - started }
            reply?.drawingVisible(beat: id)
        }
        reply.onFailure = { failure = "\($0)" }

        let finished: Void = await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            var resumed = false
            func finish() { if !resumed { resumed = true; done.resume() } }
            reply.onFinish = { finish() }
            reply.onFailure = { failure = "\($0)"; finish() }
            Task { @MainActor in
                do {
                    let plan = await agent.plan(question, spatial: false)
                    _ = await ReferenceLookup.fetch(for: plan.needsReference ? question : "")
                    try await agent.answer(question, canvas: ink.canvas, plan: plan, referenceImages: referenceImages, queue: reply.sentences) { event in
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
        print("question to first parsed beat: \(ms(firstBeatAt)); first drawing gate: \(ms(firstLanding)); question to first sound: \(ms(firstSound)); beats drawn: \(beats)")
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

    /// `ore dictate-check`: speaks a tricky sentence, sends it through the same transcription path dictation uses, and compares.
    /// This tests the recogniser on clean synthetic speech, not on a real microphone in a real room.
    @MainActor
    public static func checkDictation() async -> Int32 {
        guard let config = CredentialCache.shared.config() else { print("No ElevenLabs key: set ELEVENLABS_API_KEY."); return 2 }
        let sentence = "Please email Priya at 4:30 pm on Tuesday the 14th, and tell her the budget is 2,500 dollars, not 25,000."
        do {
            let audio = try await ElevenLabsClient.synthesize(sentence, config: config)
            // 24 kHz -> 16 kHz mono 16-bit WAV (what the microphone records).
            let source = audio.pcm
            let count = source.count * 2 / 3
            var resampled = [Int16](repeating: 0, count: count)
            for i in 0..<count {
                let position = Double(i) * 1.5
                let a = Int(position), b = min(a + 1, source.count - 1)
                let t = position - Double(a)
                resampled[i] = Int16(Double(source[a]) * (1 - t) + Double(source[b]) * t)
            }
            var wav = Data()
            func put32(_ v: UInt32) { var x = v.littleEndian; wav.append(Data(bytes: &x, count: 4)) }
            func put16(_ v: UInt16) { var x = v.littleEndian; wav.append(Data(bytes: &x, count: 2)) }
            wav.append(contentsOf: Array("RIFF".utf8)); put32(UInt32(36 + count * 2)); wav.append(contentsOf: Array("WAVEfmt ".utf8))
            put32(16); put16(1); put16(1); put32(16_000); put32(32_000); put16(2); put16(16)
            wav.append(contentsOf: Array("data".utf8)); put32(UInt32(count * 2))
            resampled.withUnsafeBufferPointer { wav.append(Data(buffer: $0)) }
            let started = CACurrentMediaTime()
            let heard = try await ElevenLabsClient.transcribe(wav, config: config)
            let cleaned = DictationText.prepare(heard) ?? ""
            print(String(format: "transcribed in %.1f s", CACurrentMediaTime() - started))
            print("said:    \(sentence)")
            print("typed:   \(cleaned)")
            print(cleaned == sentence ? "exact match" : "differs from what was said (see above)")
            return cleaned.isEmpty ? 1 : 0
        } catch { print("failed: \(error)"); return 1 }
    }

    /// `ore dictate-live-check`: speaks a sentence through the realtime transcriber at real-time pace (as a microphone would
    /// deliver it) and reports the connection time and the time from the last word to the final text.
    @MainActor
    public static func checkRealtimeDictation() async -> Int32 {
        guard let config = CredentialCache.shared.config() else { print("No ElevenLabs key: set ELEVENLABS_API_KEY."); return 2 }
        let sentence = "Please email Priya at 4:30 pm on Tuesday the 14th, and tell her the budget is 2,500 dollars, not 25,000."
        do {
            let audio = try await ElevenLabsClient.synthesize(sentence, config: config)
            let source = audio.pcm
            let count = source.count * 2 / 3
            var pcm = Data(capacity: count * 2)
            for i in 0..<count {
                let position = Double(i) * 1.5
                let a = Int(position), b = min(a + 1, source.count - 1)
                var v = Int16(Double(source[a]) * (1 - (position - Double(a))) + Double(source[b]) * (position - Double(a))).littleEndian
                pcm.append(Data(bytes: &v, count: 2))
            }
            let transcriber = RealtimeTranscriber(config: .init(apiKey: config.apiKey))
            var partials = 0
            transcriber.onPartial = { _ in partials += 1 }
            let opened = CACurrentMediaTime()
            transcriber.connect()
            // Real-time pace: 100 ms of audio every 100 ms, like a microphone.
            var offset = 0
            while offset < pcm.count {
                let end = min(offset + 3_200, pcm.count)
                transcriber.send(pcm: pcm.subdata(in: offset..<end))
                offset = end
                try await Task.sleep(nanoseconds: 100_000_000)
            }
            let lastWord = CACurrentMediaTime()
            let text = await transcriber.finish()
            let waited = CACurrentMediaTime() - lastWord
            let connected = transcriber.connectedAt.map { $0.timeIntervalSince(transcriber.openedAt ?? $0) } ?? -1
            print(String(format: "stream ready %.0f ms after opening; %d partial updates", connected * 1000, partials))
            print(String(format: "final text %.0f ms after the last word", waited * 1000))
            _ = opened
            print("said:  \(sentence)")
            print("typed: \(text ?? "(stream failed)")")
            return text == nil ? 1 : 0
        } catch { print("failed: \(error)"); return 1 }
    }
}
