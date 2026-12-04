import Foundation

extension ElevenLabsClient {
    public static func transcribe(_ wav: Data, config: ElevenLabsConfig) async throws -> String {
        guard let url = URL(string: "https://api.elevenlabs.io/v1/speech-to-text") else {
            throw VoiceError("The transcription URL is invalid.")
        }
        let boundary = "ore-\(UUID().uuidString)"
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue(config.apiKey, forHTTPHeaderField: "xi-api-key")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        var body = Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"model_id\"\r\n\r\nscribe_v2\r\n".utf8)
        // Plain words only: no "(laughs)" style tags, no word timestamps, no speaker labels.
        for (name, value) in [("tag_audio_events", "false"), ("timestamps_granularity", "none"), ("diarize", "false")] {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"question.wav\"\r\nContent-Type: audio/wav\r\n\r\n".utf8))
        body.append(wav)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        request.httpBody = body
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? -1
        guard status == 200 else { throw VoiceError("ElevenLabs transcription failed (HTTP \(status)).") }
        struct Transcript: Decodable { let text: String }
        return try JSONDecoder().decode(Transcript.self, from: data).text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
