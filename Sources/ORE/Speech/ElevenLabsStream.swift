import Foundation
import AVFoundation

/// Parses ElevenLabs `/stream/with-timestamps` output: JSON lines, each with a base64 PCM chunk and the alignment of the
/// characters in it. Times may be counted from the start of the stream or from the start of each chunk (documentation
/// and servers differ), so a chunk whose times jump back is treated as chunk-relative and shifted by the audio before it.
public struct TTSChunkParser {
    public static let sampleRate = 24_000.0
    public private(set) var samples = 0
    private var chars: [String] = []
    private var starts: [Double] = []
    private var ends: [Double] = []
    public private(set) var words: [WordTiming] = []
    public var duration: Double { Double(samples) / Self.sampleRate }

    public init() {}

    /// Feed one line; returns the PCM samples (16-bit, 24 kHz, mono) it carried, or nil if the line was not valid JSON.
    public mutating func ingest(line: String) -> [Int16]? {
        guard let data = line.data(using: .utf8), let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        var pcm: [Int16] = []
        if let b64 = obj["audio_base64"] as? String, let raw = Data(base64Encoded: b64), raw.count >= 2 {
            pcm = raw.withUnsafeBytes { buf in
                (0..<(raw.count / 2)).map { Int16(littleEndian: buf.loadUnaligned(fromByteOffset: $0 * 2, as: Int16.self)) }
            }
        }
        let before = Double(samples) / Self.sampleRate
        if let al = obj["alignment"] as? [String: Any], let c = al["characters"] as? [String],
           let s = al["character_start_times_seconds"] as? [Double], let e = al["character_end_times_seconds"] as? [Double], !c.isEmpty {
            let relative = (s.first ?? 0) + 0.05 < (ends.last ?? 0)
            let base = relative ? before : 0
            chars += c
            starts += s.map { $0 + base }
            ends += e.map { $0 + base }
            words = WordAlignment.words(from: CharacterAlignment(characters: chars, character_start_times_seconds: starts,
                                                                 character_end_times_seconds: ends))
        }
        samples += pcm.count
        return pcm
    }
}

/// One streamed utterance. Chunks are kept as they arrive, so a stream started early (prefetch) can be replayed from the
/// beginning when its beat comes up and then continue live. All callbacks run on the main queue.
final class TTSStream {
    let text: String
    private let config: ElevenLabsConfig
    private(set) var buffers: [AVAudioPCMBuffer] = []
    private var parser = TTSChunkParser()
    private(set) var failure: String?
    private(set) var finished = false
    var onUpdate: (() -> Void)?
    var words: [WordTiming] { parser.words }
    var duration: Double { parser.duration }
    static let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: TTSChunkParser.sampleRate, channels: 1, interleaved: false)!

    init(text: String, config: ElevenLabsConfig) {
        self.text = text
        self.config = config
    }

    /// A finished stream built from lines already in hand: lets tests exercise playback with no network and no credits.
    static func preloaded(text: String, config: ElevenLabsConfig, lines: [String]) -> TTSStream {
        let s = TTSStream(text: text, config: config)
        for l in lines { s.handle(l) }
        s.finished = true
        return s
    }

    func start() {
        Task { [weak self] in
            guard let self else { return }
            do {
                var comps = URLComponents(string: "https://api.elevenlabs.io/v1/text-to-speech/\(config.voiceID)/stream/with-timestamps")!
                comps.queryItems = [URLQueryItem(name: "output_format", value: "pcm_24000")]
                var req = URLRequest(url: comps.url!)
                req.httpMethod = "POST"
                req.timeoutInterval = 15
                req.setValue(config.apiKey, forHTTPHeaderField: "xi-api-key")
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                req.httpBody = try JSONSerialization.data(withJSONObject: ["text": text, "model_id": config.modelID])
                let (bytes, response) = try await URLSession.shared.bytes(for: req)
                guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                    var body = Data()
                    for try await b in bytes { body.append(b); if body.count > 300 { break } }
                    throw EngineError("HTTP \((response as? HTTPURLResponse)?.statusCode ?? -1) \(Self.reason(body))")
                }
                for try await line in bytes.lines { await MainActor.run { self.handle(line) } }
                await MainActor.run { self.finish() }
            } catch {
                await MainActor.run { self.fail("\(error)") }
            }
        }
    }

    /// The API's own message when it sent one (bad key, missing permission, quota), else the start of the body.
    static func reason(_ body: Data) -> String {
        if let obj = try? JSONSerialization.jsonObject(with: body) as? [String: Any] {
            if let d = obj["detail"] as? [String: Any], let m = d["message"] as? String { return m }
            if let m = obj["detail"] as? String { return m }
            if let m = obj["message"] as? String { return m }
        }
        return String(decoding: body.prefix(160), as: UTF8.self)
    }

    private func handle(_ line: String) {
        guard let pcm = parser.ingest(line: line) else { return }
        if !pcm.isEmpty, let buf = AVAudioPCMBuffer(pcmFormat: Self.format, frameCapacity: AVAudioFrameCount(pcm.count)) {
            buf.frameLength = AVAudioFrameCount(pcm.count)
            let dst = buf.floatChannelData![0]
            for i in 0..<pcm.count { dst[i] = Float(pcm[i]) / 32768 }
            buffers.append(buf)
        }
        onUpdate?()
    }

    private func finish() { finished = true; onUpdate?() }
    private func fail(_ message: String) { failure = message; finished = true; onUpdate?() }
}

/// How much of a phrase has actually been heard. Counts buffers the output reports as played back, and interpolates
/// inside the buffer being played using wall-clock time, capped at that buffer's length. An underrun (nothing queued)
/// therefore stops progress instead of letting words and the finish event run ahead of the sound.
public struct PlayedPosition {
    public let sampleRate: Double
    private var queue: [Int] = []
    private var headStart: Double?
    public private(set) var completed = 0
    public private(set) var completedBuffers = 0

    public init(sampleRate: Double) { self.sampleRate = sampleRate }

    public mutating func scheduled(frames: Int, at now: Double) {
        if queue.isEmpty { headStart = now }
        queue.append(frames)
    }

    public mutating func playedBack(at now: Double) {
        guard !queue.isEmpty else { return }
        completed += queue.removeFirst()
        completedBuffers += 1
        headStart = queue.isEmpty ? nil : now
    }

    /// After the output was rebuilt: the queued audio starts again from the first unplayed buffer.
    public mutating func restart(frames: [Int], at now: Double) {
        queue = frames
        headStart = frames.isEmpty ? nil : now
    }

    public func seconds(at now: Double) -> Double {
        let head = queue.first.map { min(Double($0) / sampleRate, max(0, now - (headStart ?? now))) } ?? 0
        return Double(completed) / sampleRate + head
    }
}

/// ElevenLabs voice that streams: audio starts on the first chunk (a few hundred milliseconds), word times arrive with
/// the audio, and drawing is released the moment sound starts. Every failure is audible and visible: if ElevenLabs or the
/// audio output fails, the system voice speaks instead and `onNotice` says why. Each phrase has its own player node, and
/// word and finish events follow the sound the output reports as played back (plus the device's latency), not timers.
public final class ElevenLabsSpeech: SpeechProvider {
    private let config: ElevenLabsConfig
    private let clock: MediaClock
    private let fallback: SpeechProvider
    private let engine = AVAudioEngine()
    private var streams: [String: TTSStream] = [:]
    private var active: [Playback] = []
    private var generation = 0
    private var configObserver: NSObjectProtocol?
    /// Called with a human-readable reason when the ElevenLabs voice or the audio output could not be used.
    public var onNotice: ((String) -> Void)?
    /// Seconds without a first chunk before giving up on ElevenLabs for this phrase.
    public var firstChunkTimeout = 6.0

    public init(config: ElevenLabsConfig, clock: MediaClock, fallback: SpeechProvider? = nil) {
        self.config = config
        self.clock = clock
        self.fallback = fallback ?? SystemSpeech(clock: clock)
        // Plugging in headphones or changing the output device stops the engine; bring it back and say so.
        configObserver = NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            self?.rebuildOutput()
        }
    }

    deinit { if let o = configObserver { NotificationCenter.default.removeObserver(o) } }

    /// Test seam: speak from a stream that is already loaded (silent audio), without touching the network.
    public func preload(text: String, lines: [String]) {
        streams[text] = TTSStream.preloaded(text: text, config: config, lines: lines)
    }

    public func prefetch(_ text: String) {
        guard streams[text] == nil else { return }
        let s = TTSStream(text: text, config: config)
        streams[text] = s
        s.start()
    }

    private final class Playback {
        let node = AVAudioPlayerNode()
        var stream: TTSStream?
        var position = PlayedPosition(sampleRate: TTSChunkParser.sampleRate)
        var started: Double?          // clock time at which the first sample is expected to be heard
        var scheduled = 0             // buffers handed to the node
        var wordsSent = 0
        var finishSent = false
        var gaveUp = false
        var dead = false
        var timer: Timer?
        var silentSince: Double?
        var warnedSilent = false
        /// Bumped when the output is rebuilt: completions of buffers scheduled before it must be ignored.
        var epoch = 0
        /// Free everything that could keep this phrase alive: the stream's callback (a retain cycle otherwise), the timer, the node.
        func release(_ engine: AVAudioEngine) {
            dead = true
            stream?.onUpdate = nil
            stream = nil
            timer?.invalidate()
            timer = nil
            node.stop()
            if node.engine != nil { engine.detach(node) }
        }
    }

    /// Start (or restart) the engine. Returns false, with a notice, if the audio output cannot run.
    private func ensureEngine() -> Bool {
        if engine.isRunning { return true }
        engine.prepare()
        do { try engine.start(); return true } catch {
            onNotice?("Audio output could not start (\(error.localizedDescription)).")
            return false
        }
    }

    /// The output changed under us (headphones, Bluetooth): reconnect, restart, and queue the unplayed audio again.
    private func rebuildOutput() {
        onNotice?("Audio device changed; reconnecting the output.")
        let live = active.filter { $0.started != nil && !$0.dead }
        for p in live { engine.connect(p.node, to: engine.mainMixerNode, format: TTSStream.format) }
        guard (try? engine.start()) != nil else { onNotice?("Audio output could not restart after the device change."); return }
        for p in live {
            guard let stream = p.stream else { continue }
            p.epoch += 1            // node.stop() fires the old completions; they must not pop the requeued entries
            p.node.stop()
            p.node.play()
            let pending = Array(stream.buffers[min(p.position.completedBuffers, stream.buffers.count)..<min(p.scheduled, stream.buffers.count)])
            p.position.restart(frames: pending.map { Int($0.frameLength) }, at: clock.now())
            for b in pending { schedule(b, on: p) }
        }
    }

    private func schedule(_ buffer: AVAudioPCMBuffer, on pb: Playback) {
        let epoch = pb.epoch
        pb.node.scheduleBuffer(buffer, at: nil, options: [], completionCallbackType: .dataPlayedBack) { [weak pb, weak self] _ in
            DispatchQueue.main.async {
                guard let pb, let self, !pb.dead, pb.epoch == epoch else { return }
                pb.position.playedBack(at: self.clock.now())
            }
        }
    }

    public func speak(_ text: String, events: SpeechEvents) {
        generation += 1
        let mine = generation
        if let old = streams[text], old.failure != nil { streams[text] = nil }   // a failed request is never reused
        prefetch(text)
        let stream = streams[text]!
        let pb = Playback()
        pb.stream = stream
        active.append(pb)

        func finishPlayback() {
            pb.release(engine)
            active.removeAll { $0 === pb }
        }

        func giveUp(_ why: String) {
            guard !pb.gaveUp, pb.started == nil, generation == mine else { return }
            pb.gaveUp = true
            finishPlayback()
            streams[text] = nil
            onNotice?("ElevenLabs voice unavailable: \(why). Using the system voice.")
            fallback.speak(text, events: events)
        }

        func tick() {
            guard generation == mine, !pb.gaveUp, !pb.dead, let t0 = pb.started else { return }
            let now = clock.now()
            let heard = pb.position.seconds(at: now)
            // Notice (once) if nothing has been rendered for a while although audio was queued.
            if heard <= 0.001, now - t0 > 2.0, !pb.warnedSilent {
                pb.warnedSilent = true
                onNotice?("Audio output is not playing; the voice may be silent.")
            }
            let words = stream.words
            while pb.wordsSent < words.count, words[pb.wordsSent].start <= heard {
                events.speechReachedWord(pb.wordsSent, at: now)
                pb.wordsSent += 1
            }
            if stream.finished, !pb.finishSent, heard >= stream.duration - 0.02 {
                pb.finishSent = true
                if let f = stream.failure { onNotice?("ElevenLabs stream ended early: \(f)") }
                events.speechFinished(at: now)
                finishPlayback()
                streams[text] = nil
            }
        }

        func pump() {
            guard generation == mine, !pb.gaveUp, !pb.dead else { return }
            if stream.buffers.count > pb.scheduled {
                if pb.started == nil {
                    // The graph must exist before the engine is prepared: preparing an engine with nothing attached
                    // raises an Objective-C exception that cannot be caught and ends the process.
                    engine.attach(pb.node)
                    engine.connect(pb.node, to: engine.mainMixerNode, format: TTSStream.format)
                    guard ensureEngine() else {
                        engine.detach(pb.node)
                        giveUp("the audio output is not available")
                        return
                    }
                    pb.node.play()
                }
                // The first buffer becomes audible only after the output device's latency (large on Bluetooth), so the
                // position must not start advancing at scheduling time. Heard position already includes latency afterwards.
                let audibleAt = clock.now() + (pb.started == nil ? engine.outputNode.presentationLatency + 0.03 : 0)
                for b in stream.buffers[pb.scheduled...] {
                    pb.position.scheduled(frames: Int(b.frameLength), at: audibleAt)
                    schedule(b, on: pb)
                }
                pb.scheduled = stream.buffers.count
                if pb.started == nil {
                    // Audible after the output device's own latency (large on Bluetooth).
                    let t0 = clock.now() + 0.03 + engine.outputNode.presentationLatency
                    pb.started = t0
                    events.speechStarted(at: t0)
                    pb.timer = Timer.scheduledTimer(withTimeInterval: 0.02, repeats: true) { _ in tick() }
                }
            } else if pb.started == nil, let f = stream.failure {
                giveUp(f)
            }
            tick()
        }
        stream.onUpdate = pump
        DispatchQueue.main.asyncAfter(deadline: .now() + firstChunkTimeout) { [weak self] in
            giveUp("no audio after \(Int(self?.firstChunkTimeout ?? 6)) s")
        }
        pump()
    }

    public func stop() {
        generation += 1
        for p in active { p.release(engine) }
        active.removeAll()
        for s in streams.values { s.onUpdate = nil }
        streams.removeAll()
        fallback.stop()
    }
}
