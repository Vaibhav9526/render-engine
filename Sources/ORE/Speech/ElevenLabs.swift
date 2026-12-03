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
