import Foundation
import AVFoundation

/// Per-character timing returned by ElevenLabs' `/with-timestamps` endpoint.
public struct CharacterAlignment: Decodable {
    public let characters: [String]
    public let character_start_times_seconds: [Double]
    public let character_end_times_seconds: [Double]
}

public struct WordTiming: Equatable {
    public var start: Double
    public var end: Double

    public init(start: Double, end: Double) {
        self.start = start
        self.end = end
    }
}

public enum WordAlignment {
    /// Collapse character timings into one timing per whitespace-delimited word, the same split
    /// `Beat.words` uses, so word indices line up with the timeline's `atWord`.
    public static func words(from a: CharacterAlignment) -> [WordTiming] {
        var out: [WordTiming] = []
        var inWord = false
        let n = min(a.characters.count, a.character_start_times_seconds.count, a.character_end_times_seconds.count)
        for i in 0..<n {
            let isSpace = a.characters[i].allSatisfy { $0.isWhitespace }
            if isSpace {
                inWord = false
            } else if !inWord {
                out.append(WordTiming(start: a.character_start_times_seconds[i], end: a.character_end_times_seconds[i]))
                inWord = true
            } else {
                out[out.count - 1].end = a.character_end_times_seconds[i]
            }
        }
        return out
    }
}

struct TTSResponse: Decodable {
    let audio_base64: String
    let alignment: CharacterAlignment?
}

public struct ElevenLabsConfig {
    public var apiKey: String
    public var voiceID: String
    /// Flash is ElevenLabs' lowest-latency model.
    public var modelID: String
    public var outputFormat: String

    public init(apiKey: String, voiceID: String = "21m00Tcm4TlvDq8ikWAM", modelID: String = "eleven_flash_v2_5",
                outputFormat: String = "mp3_44100_128") {
        self.apiKey = apiKey
        self.voiceID = voiceID
        self.modelID = modelID
        self.outputFormat = outputFormat
    }

    public static func fromEnvironment(_ env: [String: String] = ProcessInfo.processInfo.environment) -> ElevenLabsConfig? {
        guard let key = env["ELEVENLABS_API_KEY"], !key.isEmpty else { return nil }
        return ElevenLabsConfig(apiKey: key,
                                voiceID: env["ELEVENLABS_VOICE_ID"] ?? "21m00Tcm4TlvDq8ikWAM",
                                modelID: env["ELEVENLABS_MODEL_ID"] ?? "eleven_flash_v2_5")
    }
}

struct SpeechClip {
    let audio: Data
    let words: [WordTiming]
}

/// ElevenLabs voice with word-exact timing. The audio start is scheduled on the player's device clock, so
/// `speechStarted` reports a known instant instead of a callback time.
public final class ElevenLabsSpeech: SpeechProvider {
    private let config: ElevenLabsConfig
    private let clock: MediaClock
    private let fallback: SilentSpeech
    private var player: AVAudioPlayer?
    private var generation = 0
    private var cache: [String: Task<SpeechClip, Error>] = [:]
    /// Extra delay between scheduling playback and the listener hearing it (output device latency).
    public var latency: Double = 0.0
    /// Lead time given to the audio device so the scheduled start is honoured.
    public var scheduleLead: Double = 0.06

    public init(config: ElevenLabsConfig, clock: MediaClock) {
        self.config = config
        self.clock = clock
        self.fallback = SilentSpeech(clock: clock)
    }

    public func prefetch(_ text: String) {
        if cache[text] == nil { cache[text] = Task { try await self.fetch(text) } }
    }

    public func speak(_ text: String, events: SpeechEvents) {
        generation += 1
        let mine = generation
        prefetch(text)
        let task = cache[text]!
        Task { @MainActor in
            do {
                let clip = try await task.value
                guard self.generation == mine else { return }
                try self.play(clip, events: events)
            } catch {
                FileHandle.standardError.write(Data("ElevenLabs failed (\(error)); falling back to silent timing\n".utf8))
                guard self.generation == mine else { return }
                self.fallback.speak(text, events: events)
            }
        }
    }

    public func stop() {
        generation += 1
        player?.stop()
        fallback.stop()
    }

    @MainActor
    private func play(_ clip: SpeechClip, events: SpeechEvents) throws {
        let p = try AVAudioPlayer(data: clip.audio)
        p.prepareToPlay()
        player = p
        let startDevice = p.deviceCurrentTime + scheduleLead
        let startClock = clock.now() + scheduleLead + latency
        p.play(atTime: startDevice)
        let mine = generation

        DispatchQueue.main.asyncAfter(deadline: .now() + scheduleLead) { [weak self] in
            guard let self, self.generation == mine else { return }
            events.speechStarted(at: startClock)
        }
        for (i, w) in clip.words.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + scheduleLead + w.start) { [weak self] in
                guard let self, self.generation == mine else { return }
                events.speechReachedWord(i, at: startClock + w.start)
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + scheduleLead + p.duration) { [weak self] in
            guard let self, self.generation == mine else { return }
            events.speechFinished(at: startClock + p.duration)
        }
    }

    private func fetch(_ text: String) async throws -> SpeechClip {
        var comps = URLComponents(string: "https://api.elevenlabs.io/v1/text-to-speech/\(config.voiceID)/with-timestamps")!
        comps.queryItems = [URLQueryItem(name: "output_format", value: config.outputFormat)]
        var req = URLRequest(url: comps.url!)
        req.httpMethod = "POST"
        req.setValue(config.apiKey, forHTTPHeaderField: "xi-api-key")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["text": text, "model_id": config.modelID])
        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw EngineError("ElevenLabs HTTP \((response as? HTTPURLResponse)?.statusCode ?? -1): \(body.prefix(200))")
        }
        let decoded = try JSONDecoder().decode(TTSResponse.self, from: data)
        guard let audio = Data(base64Encoded: decoded.audio_base64) else { throw EngineError("bad audio payload") }
        return SpeechClip(audio: audio, words: decoded.alignment.map(WordAlignment.words) ?? [])
    }
}
