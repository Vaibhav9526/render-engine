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

/// ElevenLabs voice that streams: audio starts on the first chunk (a few hundred milliseconds), word times arrive with
/// the audio, and drawing is released the moment sound starts. Every failure is audible and visible: if ElevenLabs or the
/// audio output fails, the system voice speaks instead and `onNotice` says why. Each phrase has its own player node, so its
/// timeline starts at zero, and word and finish events follow the sound that has actually been rendered, not a timer.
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

    public func prefetch(_ text: String) {
        guard streams[text] == nil else { return }
        let s = TTSStream(text: text, config: config)
        streams[text] = s
        s.start()
    }

    private final class Playback {
        let node = AVAudioPlayerNode()
        var started: Double?          // clock time at which the first sample is expected to be heard
        var played = 0
        var wordsSent = 0
        var finishSent = false
        var gaveUp = false
        var timer: Timer?
        var scheduledAt: Double?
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

    private func rebuildOutput() {
        onNotice?("Audio device changed; reconnecting the output.")
        for p in active {
            engine.connect(p.node, to: engine.mainMixerNode, format: TTSStream.format)
        }
        if (try? engine.start()) != nil {
            for p in active where !p.gaveUp { p.node.play() }
        } else {
            onNotice?("Audio output could not restart after the device change.")
        }
    }

    public func speak(_ text: String, events: SpeechEvents) {
        generation += 1
        let mine = generation
        if let old = streams[text], old.failure != nil { streams[text] = nil }   // a failed request is never reused
        prefetch(text)
        let stream = streams[text]!
        let pb = Playback()
        active.append(pb)

        func teardown() {
            pb.timer?.invalidate()
            pb.timer = nil
            pb.node.stop()
            if pb.node.engine != nil { engine.detach(pb.node) }
            active.removeAll { $0 === pb }
        }

        func giveUp(_ why: String) {
            guard !pb.gaveUp, pb.started == nil, generation == mine else { return }
            pb.gaveUp = true
            teardown()
            streams[text] = nil
            onNotice?("ElevenLabs voice unavailable: \(why). Using the system voice.")
            fallback.speak(text, events: events)
        }

        /// Seconds of this phrase's audio the output has actually rendered.
        func playedSeconds() -> Double? {
            guard let last = pb.node.lastRenderTime, let t = pb.node.playerTime(forNodeTime: last), t.sampleTime >= 0 else { return nil }
            return Double(t.sampleTime) / t.sampleRate
        }

        func tick() {
            guard generation == mine, !pb.gaveUp, let t0 = pb.started else { return }
            var played = playedSeconds()
            if played == nil, let at = pb.scheduledAt, clock.now() - at > 2.0 {
                // The output is not rendering: say so once and keep the phrase moving on wall-clock time.
                if pb.scheduledAt != nil { onNotice?("Audio output is not playing; the voice may be silent."); pb.scheduledAt = nil }
                played = max(0, clock.now() - t0)
            }
            guard let now = played else { return }
            let words = stream.words
            while pb.wordsSent < words.count, words[pb.wordsSent].start <= now {
                events.speechReachedWord(pb.wordsSent, at: clock.now())
                pb.wordsSent += 1
            }
            if stream.finished, !pb.finishSent, now >= stream.duration - 0.02 {
                pb.finishSent = true
                if let f = stream.failure { onNotice?("ElevenLabs stream ended early: \(f)") }
                events.speechFinished(at: clock.now())
                teardown()
                streams[text] = nil
            }
        }

        func pump() {
            guard generation == mine, !pb.gaveUp else { return }
            if stream.buffers.count > pb.played {
                if pb.started == nil {
                    guard ensureEngine() else { giveUp("the audio output is not available"); return }
                    engine.attach(pb.node)
                    engine.connect(pb.node, to: engine.mainMixerNode, format: TTSStream.format)
                    pb.node.play()
                }
                for b in stream.buffers[pb.played...] { pb.node.scheduleBuffer(b, at: nil, options: [], completionHandler: nil) }
                pb.played = stream.buffers.count
                if pb.started == nil {
                    // Audible after the output device's own latency (large on Bluetooth).
                    let t0 = clock.now() + 0.03 + engine.outputNode.presentationLatency
                    pb.started = t0
                    pb.scheduledAt = clock.now()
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
        for p in active {
            p.timer?.invalidate()
            p.node.stop()
            if p.node.engine != nil { engine.detach(p.node) }
        }
        active.removeAll()
        streams.removeAll()
        fallback.stop()
    }
}
