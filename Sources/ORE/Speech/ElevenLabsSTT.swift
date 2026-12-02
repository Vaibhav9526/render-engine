import Foundation

/// ElevenLabs speech-to-text (Scribe).
public struct ElevenLabsTranscriber {
    public let config: ElevenLabsConfig
    public var modelID = "scribe_v1"

    public init(config: ElevenLabsConfig) { self.config = config }

    /// Multipart body for a single audio file plus text fields. Exposed for tests.
    static func multipartBody(boundary: String, fields: [String: String], fileField: String, filename: String,
                              mime: String, data: Data) -> Data {
        var body = Data()
        func add(_ s: String) { body.append(s.data(using: .utf8)!) }
        for (k, v) in fields.sorted(by: { $0.key < $1.key }) {
            add("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(k)\"\r\n\r\n\(v)\r\n")
        }
        add("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(fileField)\"; filename=\"\(filename)\"\r\nContent-Type: \(mime)\r\n\r\n")
        body.append(data)
        add("\r\n--\(boundary)--\r\n")
        return body
    }

    public func transcribe(wav: Data) async throws -> String {
        let boundary = "ore-\(UUID().uuidString)"
        var req = URLRequest(url: URL(string: "https://api.elevenlabs.io/v1/speech-to-text")!)
        req.httpMethod = "POST"
        req.setValue(config.apiKey, forHTTPHeaderField: "xi-api-key")
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.httpBody = Self.multipartBody(boundary: boundary, fields: ["model_id": modelID], fileField: "file",
                                          filename: "speech.wav", mime: "audio/wav", data: wav)
        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw EngineError("ElevenLabs STT HTTP \((response as? HTTPURLResponse)?.statusCode ?? -1): \(String(decoding: data.prefix(200), as: UTF8.self))")
        }
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any], let text = obj["text"] as? String else {
            throw EngineError("STT reply had no text")
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
