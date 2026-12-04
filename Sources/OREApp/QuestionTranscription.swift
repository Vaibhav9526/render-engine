import Foundation
import OREVoice

/// How a held question is turned into text. The streaming path (live microphone + realtime transcriber) is tried first; the
/// recording is uploaded for batch transcription only when the stream gave nothing.
public enum QuestionTranscription {
    /// 0.25 s of 16 kHz 16-bit mono audio: anything shorter was never a question (the old recorder dropped it too).
    public static let minimumPCMBytes = 8_000

    public enum Decision: Equatable {
        /// Too little audio: cancel quietly.
        case tooShort
        /// The stream finished with this text.
        case text(String)
        /// The stream failed or heard nothing: upload the recording.
        case batch
    }

    public static func decide(streamed: String?, pcmBytes: Int) -> Decision {
        guard pcmBytes >= minimumPCMBytes else { return .tooShort }
        let text = streamed?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty ? .batch : .text(text)
    }
}

/// What was captured for a question: a finished WAV from the old recorder (used when the live microphone could not start),
/// or live PCM with the stream that has been listening to it.
enum QuestionInput {
    case recorded(Data)
    case streamed(pcm: Data, transcriber: RealtimeTranscriber)

    func transcribe(config: ElevenLabsConfig) async throws -> String {
        switch self {
        case .recorded(let wav):
            return try await ElevenLabsClient.transcribe(wav, config: config)
        case .streamed(let pcm, let transcriber):
            switch QuestionTranscription.decide(streamed: await transcriber.finish(), pcmBytes: pcm.count) {
            case .text(let text): return text
            case .tooShort: return ""
            case .batch: return try await ElevenLabsClient.transcribe(LiveMicrophone.wav(fromPCM: pcm), config: config)
            }
        }
    }
}
