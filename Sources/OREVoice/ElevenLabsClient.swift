import Foundation

public struct ElevenLabsConfig {
    /// Remi: a bright, upbeat, playful American voice (ElevenLabs library). The first use adds it to the account.
    public static let defaultVoiceID = "bnTR7KqyVKMHBsS2Dt4z"
    public var apiKey: String
    public var voiceID: String
    public var modelID: String
    public init(apiKey: String, voiceID: String = ElevenLabsConfig.defaultVoiceID, modelID: String = "eleven_flash_v2_5") {
        self.apiKey = apiKey; self.voiceID = voiceID; self.modelID = modelID
    }
    public static func fromEnvironment(_ env: [String: String] = ProcessInfo.processInfo.environment) -> ElevenLabsConfig? {
        guard let key = env["ELEVENLABS_API_KEY"], !key.isEmpty else { return nil }
        return ElevenLabsConfig(apiKey: key, voiceID: env["ELEVENLABS_VOICE_ID"] ?? ElevenLabsConfig.defaultVoiceID,
                                modelID: env["ELEVENLABS_MODEL_ID"] ?? "eleven_flash_v2_5")
    }
}

public struct VoiceError: Error, CustomStringConvertible {
    public let description: String
    public init(_ d: String) { description = d }
}

public struct SynthesisResult {
    public var pcm: [Int16]
    public var line: SynthesizedLine
    /// Seconds from the request being sent to the first audio chunk arriving.
    public var firstAudioLatency: Double
    /// Seconds from the request being sent to the last chunk arriving.
    public var totalLatency: Double
}

public enum ElevenLabsClient {
    /// Opens (and keeps, for HTTP keep-alive) the TLS connection to the speech API, so the first sentence of an answer does not pay
    /// for the handshake. Sends no key and no text: the server answers with an error status, which is ignored. Call when the key goes down.
    public static func warmConnection() {
        var request = URLRequest(url: URL(string: "https://api.elevenlabs.io/")!)
        request.httpMethod = "HEAD"
        request.timeoutInterval = 5
        URLSession.shared.dataTask(with: request) { _, _, _ in }.resume()
    }

    /// Streams one sentence with word timestamps. Safe to call for many sentences at once.
    /// `onChunk` is called as audio arrives (on an arbitrary thread): the new PCM and all word start times known so far,
    /// so playback can begin on the first chunk instead of after the whole sentence.
    public typealias ChunkHandler = @Sendable (_ pcm: [Int16], _ wordOffsets: [Double]) -> Void

    public static func synthesize(_ text: String, config: ElevenLabsConfig, onChunk: ChunkHandler? = nil) async throws -> SynthesisResult {
        guard text.count <= 4000 else { throw VoiceError("Narration exceeds the single request limit") }
        // The first request for a library voice adds it to the account; concurrent first requests get a 409 until it is done.
        var attempt = 0
        while true {
            do { return try await synthesizeOnce(text, config: config, onChunk: onChunk) }
            catch let e as VoiceError where e.description.contains("already_running") && attempt < 4 {
                attempt += 1
                try await Task.sleep(nanoseconds: 1_500_000_000)
            } catch where onChunk == nil && attempt == 0 && !Task.isCancelled {
                // Only buffered callers can retry without repeating already audible speech.
                let message = (error as? VoiceError)?.description ?? ""
                guard error is URLError || message.hasPrefix("HTTP 429") || message.hasPrefix("HTTP 5")
                    || message.hasPrefix("Incomplete audio") else { throw error }
                attempt += 1
                try await Task.sleep(nanoseconds: 500_000_000)
            }
        }
    }

    static func synthesizeOnce(_ text: String, config: ElevenLabsConfig, onChunk: ChunkHandler?) async throws -> SynthesisResult {
        var comps = URLComponents(string: "https://api.elevenlabs.io/v1/text-to-speech/\(config.voiceID)/stream/with-timestamps")!
        comps.queryItems = [URLQueryItem(name: "output_format", value: "pcm_24000")]
        var req = URLRequest(url: comps.url!)
        req.httpMethod = "POST"
        req.timeoutInterval = 15
        req.setValue(config.apiKey, forHTTPHeaderField: "xi-api-key")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: ["text": text, "model_id": config.modelID])
        let sent = Date()
        let (bytes, response) = try await URLSession.shared.bytes(for: req)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            var body = Data()
            for try await b in bytes { body.append(b); if body.count > 300 { break } }
            throw VoiceError("HTTP \((response as? HTTPURLResponse)?.statusCode ?? -1): \(String(decoding: body.prefix(160), as: UTF8.self))")
        }
        var parser = TTSChunkParser()
        var pcm: [Int16] = []
        var first: Double?
        for try await line in bytes.lines {
            guard let chunk = parser.ingest(line: line) else { throw VoiceError("Incomplete audio stream") }
            if first == nil, !chunk.isEmpty { first = Date().timeIntervalSince(sent) }
            pcm += chunk
            if !chunk.isEmpty { onChunk?(chunk, parser.words.map { $0.start }) }
        }
        guard !pcm.isEmpty else { throw VoiceError("Incomplete audio response") }
        let total = Date().timeIntervalSince(sent)
        let offsets = parser.words.map { $0.start }
        let synthesized = SynthesizedLine(text: text, duration: parser.duration,
                                          wordOffsets: offsets.isEmpty ? Gapless.estimatedWordOffsets(text, duration: parser.duration) : offsets)
        return SynthesisResult(pcm: pcm, line: synthesized, firstAudioLatency: first ?? total, totalLatency: total)
    }
}
